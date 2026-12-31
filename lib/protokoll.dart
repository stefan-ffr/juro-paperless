import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

/// Logdatei der App, ohne Tokens. Fehler beim Schreiben werden verschluckt:
/// Das Protokoll darf die App nie stören.
class Protokoll {
  static File? _datei;
  static const _maxBytes = 1024 * 1024;

  /// macOS `~/Library/Logs/Juro Paperless/app.log`, Windows
  /// `%LOCALAPPDATA%\Juro Paperless\Logs\app.log`, Linux `~/.local/state/juro-paperless/app.log`.
  static String ordner() {
    final e = Platform.environment;
    if (Platform.isMacOS) return '${e['HOME']}/Library/Logs/Juro Paperless';
    if (Platform.isWindows) return '${e['LOCALAPPDATA'] ?? e['APPDATA']}\\Juro Paperless\\Logs';
    return '${e['XDG_STATE_HOME'] ?? '${e['HOME']}/.local/state'}/juro-paperless';
  }

  static String get pfad => '${ordner()}${Platform.pathSeparator}app.log';

  /// Tokens, JWTs und Zugangsdaten unkenntlich machen.
  @visibleForTesting
  static String bereinigen(String text) => text
      .replaceAll(RegExp(r'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*'), '«JWT»')
      .replaceAllMapped(RegExp(r'(Token|Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}', caseSensitive: false), (m) => '${m[1]} «geheim»')
      .replaceAllMapped(RegExp(r'((?:access|refresh|id|api)_token|code|code_verifier|password|passwort|secret)(["\x27]?\s*[:=]\s*["\x27]?)[^\s"\x27&,}]+', caseSensitive: false), (m) => '${m[1]}${m[2]}«geheim»');

  static void schreiben(String stufe, String text) {
    final zeile = '${DateTime.now().toIso8601String()} $stufe ${bereinigen(text)}';
    debugPrint(zeile);
    try {
      var d = _datei;
      if (d == null) {
        final o = Directory(ordner())..createSync(recursive: true);
        d = _datei = File('${o.path}${Platform.pathSeparator}app.log');
      }
      if (d.existsSync() && d.lengthSync() > _maxBytes) {
        final alt = File('${d.path}.1');
        if (alt.existsSync()) alt.deleteSync();
        d.renameSync(alt.path);
      }
      d.writeAsStringSync('$zeile\n', mode: FileMode.append);
    } catch (_) {}
  }

  static void info(String text) => schreiben('INFO', text);
  /// Ausnahmen können Inhalt tragen (Antworttexte, JSON-Ausschnitte, Tokens):
  /// geloggt wird nur der Typ, bei bekannten Arten Fehlercode oder Zeitlimit.
  @visibleForTesting
  static String beschreibe(Object e) => switch (e) {
        PlatformException(:final code) => 'PlatformException($code)',
        FileSystemException(:final osError) => 'FileSystemException(${osError?.errorCode ?? '-'})',
        SocketException(:final osError) => 'SocketException(${osError?.errorCode ?? '-'})',
        TimeoutException(:final duration) => 'TimeoutException(${duration?.inSeconds ?? '-'} s)',
        _ => '${e.runtimeType}',
      };

  static void fehler(String text, [Object? e, StackTrace? st]) => schreiben('FEHLER', e == null ? text : '$text: ${beschreibe(e)}${st == null ? '' : '\n$st'}');

  /// Ordner mit dem Log im Dateimanager öffnen.
  static Future<void> oeffnen() async {
    try {
      Directory(ordner()).createSync(recursive: true);
      final p = ordner();
      if (Platform.isMacOS) {
        await Process.run('open', [p]);
      } else if (Platform.isWindows) {
        await Process.run('explorer', [p]);
      } else {
        await Process.run('xdg-open', [p]);
      }
    } catch (e) {
      schreiben('FEHLER', 'Log öffnen: $e');
    }
  }

  /// Führt [f] mit Zeitlimit aus; Fehler und Zeitüberschreitung kommen ins Protokoll und werden weitergereicht.
  static Future<T> schritt<T>(String name, Future<T> Function() f, {Duration limit = const Duration(seconds: 15)}) async {
    info('Start: $name');
    try {
      final r = await f().timeout(limit);
      info('Fertig: $name');
      return r;
    } catch (e, st) {
      fehler(name, e, st);
      rethrow;
    }
  }
}
