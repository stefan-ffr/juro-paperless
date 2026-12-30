import 'dart:async';
import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

/// Holt die Antwort von authentik nach der Anmeldung im Browser.
///
/// [baueUrl] bekommt die Redirect-URI und liefert die Autorisierungs-URL.
/// Ergebnis ist die vollständige Rückruf-URL (mit `code` und `state`).
abstract class Rueckweg {
  Future<Uri> anmelden(Uri Function(String redirectUri) baueUrl);
}

/// RFC 8252: kurzlebiger Server auf 127.0.0.1 mit freiem Port, der
/// Standard-Browser öffnet die Anmeldung. Auf der authentik-Seite muss die
/// Redirect-Regel `^http://127\.0\.0\.1:[0-9]{2,5}/anmeldung$` lauten.
class LoopbackRueckweg implements Rueckweg {
  LoopbackRueckweg({this.zeitlimit = const Duration(minutes: 5), Future<bool> Function(Uri)? oeffnen})
      : _oeffnen = oeffnen ?? ((u) => launchUrl(u, mode: LaunchMode.externalApplication));

  final Duration zeitlimit;
  final Future<bool> Function(Uri) _oeffnen;

  @override
  Future<Uri> anmelden(Uri Function(String redirectUri) baueUrl) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final redirect = 'http://127.0.0.1:${server.port}/anmeldung';
      if (!await _oeffnen(baueUrl(redirect))) {
        throw const AnmeldungAbgebrochen('Browser liess sich nicht öffnen');
      }
      await for (final anfrage in server.timeout(zeitlimit)) {
        if (anfrage.uri.path != '/anmeldung') {
          anfrage.response.statusCode = HttpStatus.notFound;
          await anfrage.response.close();
          continue;
        }
        anfrage.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..headers.set('Cache-Control', 'no-store')
          ..write(_fertigSeite);
        await anfrage.response.close();
        return Uri.parse(redirect).replace(query: anfrage.uri.query);
      }
      throw const AnmeldungAbgebrochen('keine Antwort');
    } on TimeoutException {
      throw const AnmeldungAbgebrochen('Zeit abgelaufen');
    } finally {
      await server.close(force: true);
    }
  }

  static const _fertigSeite = '<!doctype html><meta charset="utf-8"><title>Juro Paperless</title>'
      '<style>body{font:16px system-ui,sans-serif;display:grid;place-items:center;height:90vh;'
      'color:#0f172a;background:#f8fafc}</style>'
      '<p>Angemeldet. Sie können dieses Fenster schliessen und zur App zurückkehren.</p>';
}

class AnmeldungAbgebrochen implements Exception {
  const AnmeldungAbgebrochen(this.grund);
  final String grund;

  @override
  String toString() => 'Anmeldung abgebrochen: $grund';
}
