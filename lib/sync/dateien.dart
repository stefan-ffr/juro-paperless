import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

class DateiInfo {
  const DateiInfo(this.groesse, this.mtime);
  final int groesse;

  /// Millisekunden seit 1970.
  final int mtime;

  @override
  bool operator ==(Object o) => o is DateiInfo && o.groesse == groesse && o.mtime == mtime;

  @override
  int get hashCode => Object.hash(groesse, mtime);
}

/// Zugriff aufs Dateisystem; in Tests durch eine Attrappe ersetzt.
abstract class Dateien {
  /// Alle Dateien (rekursiv) unter [ordner].
  Future<List<String>> liste(String ordner);

  /// null = Datei gibt es nicht (mehr).
  Future<DateiInfo?> info(String pfad);

  Future<String> sha256Hex(String pfad);
  Future<String> md5Hex(String pfad);

  /// Verschiebt, ohne etwas zu überschreiben; liefert den Zielpfad.
  Future<String> verschieben(String von, String nach);
}

class SystemDateien implements Dateien {
  @override
  Future<List<String>> liste(String ordner) async {
    final d = Directory(ordner);
    if (!await d.exists()) throw FileSystemException('Ordner nicht erreichbar', ordner);
    final aus = <String>[];
    // Verknüpfungen nicht folgen: keine Schleifen, kein Ausbruch aus dem Ordner.
    await for (final e in d.list(recursive: true, followLinks: false)) {
      if (e is File) aus.add(e.path);
    }
    return aus;
  }

  @override
  Future<DateiInfo?> info(String pfad) async {
    try {
      final s = await File(pfad).stat();
      if (s.type != FileSystemEntityType.file) return null;
      return DateiInfo(s.size, s.modified.millisecondsSinceEpoch);
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<String> sha256Hex(String pfad) async => (await sha256.bind(File(pfad).openRead()).first).toString();

  @override
  Future<String> md5Hex(String pfad) async => (await md5.bind(File(pfad).openRead()).first).toString();

  @override
  Future<String> verschieben(String von, String nach) async {
    var ziel = nach;
    var n = 2;
    while (await FileSystemEntity.type(ziel) != FileSystemEntityType.notFound) {
      ziel = p.join(p.dirname(nach), '${p.basenameWithoutExtension(nach)} ($n)${p.extension(nach)}');
      n++;
    }
    await Directory(p.dirname(ziel)).create(recursive: true);
    await File(von).rename(ziel);
    return ziel;
  }
}

/// Verschiebt Dateien in den Papierkorb des Systems. Nie endgültig löschen.
abstract class Papierkorb {
  /// Wirft bei Fehlern; die Datei bleibt dann unberührt liegen.
  Future<void> verschiebe(String pfad);
}

class SystemPapierkorb implements Papierkorb {
  @override
  Future<void> verschiebe(String pfad) async {
    final ProcessResult r;
    if (Platform.isLinux) {
      r = await Process.run('gio', ['trash', '--', pfad]);
    } else if (Platform.isMacOS) {
      r = await Process.run('osascript', ['-e', 'on run argv', '-e', 'tell application "Finder" to delete (POSIX file (item 1 of argv) as alias)', '-e', 'end run', pfad]);
    } else if (Platform.isWindows) {
      r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($args[0], "OnlyErrorDialogs", "SendToRecycleBin")',
        pfad,
      ]);
    } else {
      throw UnsupportedError('Kein Papierkorb auf dieser Plattform');
    }
    if (r.exitCode != 0) throw FileSystemException('Papierkorb: ${'${r.stderr}'.trim()}', pfad);
  }
}
