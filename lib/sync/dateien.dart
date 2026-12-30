import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'offene_datei.dart';

class DateiInfo {
  const DateiInfo(this.groesse, this.mtime);
  final int groesse;

  /// Millisekunden seit 1970.
  final int mtime;

  @override
  bool operator ==(Object other) => other is DateiInfo && other.groesse == groesse && other.mtime == mtime;

  @override
  int get hashCode => Object.hash(groesse, mtime);
}

/// Private Kopie einer geprüften Datei samt Prüfsummen, aus EINEM Lesevorgang.
/// Hochgeladen wird die Kopie, nicht das Original: Was gehasht wurde, ist
/// genau das, was hochgeladen wird, und ein Austausch des Originals (Symlink,
/// Änderung) nach der Prüfung bleibt wirkungslos.
class GepruefteKopie {
  // ignore: prefer_initializing_formals
  GepruefteKopie({required this.pfad, required this.groesse, required this.sha256, required this.md5, required Future<void> Function() weg}) : _weg = weg;

  final String pfad;
  final int groesse;
  final String sha256;
  final String md5;
  final Future<void> Function() _weg;

  /// Kopie und ihren privaten Ordner löschen.
  Future<void> verwerfen() => _weg();
}

/// Zugriff aufs Dateisystem; in Tests durch eine Attrappe ersetzt.
abstract class Dateien {
  /// Alle regulären Dateien (rekursiv) unter [ordner]; Verknüpfungen werden nie verfolgt.
  Future<List<String>> liste(String ordner);

  /// null = keine reguläre Datei innerhalb von [ordner] (weg, Symlink, ausserhalb).
  Future<DateiInfo?> info(String pfad, {required String ordner});

  /// Liest die Datei EINMAL in eine private Kopie und berechnet dabei SHA-256
  /// und MD5. null = keine reguläre Datei innerhalb von [ordner].
  Future<GepruefteKopie?> kopieren(String pfad, {required String ordner});

  /// Verschiebt, ohne etwas zu überschreiben und ohne Verknüpfungen zu
  /// verfolgen; liefert den Zielpfad. Das Ziel muss innerhalb von [ordner] liegen.
  ///
  /// [erwartet]: Grösse und Änderungszeit, die die Datei unmittelbar vor dem
  /// Umbenennen noch haben muss (sonst [FileSystemException], nichts bewegt).
  Future<String> verschieben(String von, String nach, {required String ordner, DateiInfo? erwartet});

  /// Legt die geprüfte Datei per Umbenennen in den privaten Unterordner
  /// [internOrdner] (gleiches Laufwerk, nur für den Benutzer) und prüft dort
  /// erneut Art und [erwartet]. Liefert den neuen Pfad. Erst dieser Pfad darf
  /// an den System-Papierkorb gehen: Ein Pfadaustausch im überwachten Ordner
  /// wirkt dann nicht mehr.
  Future<String> inPrivat(String von, {required String ordner, required DateiInfo erwartet});

  /// Gibt es für diese Datei KEINE Aktion danach (weder Papierkorb noch
  /// «Erledigt»)? null = erlaubt, sonst der Grund. Hochladen ist davon
  /// unberührt. Dieselbe Prüfung läuft in [verschieben] selbst.
  Future<String?> aktionVerbot(String datei, {required String ordner});
}

/// Die Sicherheitsregel verbietet die Aktion danach: die Datei bleibt liegen,
/// KEIN Rückfall auf «Erledigt».
class AktionVerboten implements Exception {
  const AktionVerboten(this.grund);
  final String grund;

  @override
  String toString() => grund;
}

/// Die Datei liegt nach dem Verschieben in [pfad] und weicht von der Erwartung
/// ab: Quarantäne, nicht zurückführen, nicht in den Papierkorb.
class QuarantaeneFehler implements Exception {
  const QuarantaeneFehler(this.pfad, this.grund);
  final String pfad;
  final String grund;

  @override
  String toString() => '$grund: $pfad';
}

/// Privater Unterordner für Dateien, die gerade in den Papierkorb wandern.
/// Beginnt mit einem Punkt und wird deshalb nie überwacht.
const internOrdner = '.juro-paperless-intern';

class _Merker implements Sink<Digest> {
  Digest? wert;
  @override
  void add(Digest d) => wert = d;
  @override
  void close() {}
}

class SystemDateien implements Dateien {
  @override
  Future<List<String>> liste(String ordner) async {
    final d = Directory(ordner);
    if (!await d.exists()) throw FileSystemException('Ordner nicht erreichbar', ordner);
    final aus = <String>[];
    await for (final e in d.list(recursive: true, followLinks: false)) {
      if (e is File) aus.add(e.path);
    }
    return aus;
  }

  /// Reguläre Datei (kein Symlink), und der aufgelöste Pfad liegt im
  /// aufgelösten Ordner (auch bei verlinkten Elternordnern).
  Future<bool> _regulaerInnerhalb(String pfad, String ordner) async {
    try {
      if (await FileSystemEntity.type(pfad, followLinks: false) != FileSystemEntityType.file) return false;
      final echtDatei = await File(pfad).resolveSymbolicLinks();
      final echtOrdner = await Directory(ordner).resolveSymbolicLinks();
      return p.isWithin(echtOrdner, echtDatei);
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<DateiInfo?> info(String pfad, {required String ordner}) async {
    if (!await _regulaerInnerhalb(pfad, ordner)) return null;
    try {
      final s = await File(pfad).stat();
      if (s.type != FileSystemEntityType.file) return null;
      return DateiInfo(s.size, s.modified.millisecondsSinceEpoch);
    } on FileSystemException {
      return null;
    }
  }

  /// Vergleich von Pfaden; Windows ignoriert Gross-/Kleinschreibung.
  static bool _innerhalb(String ordner, String datei) =>
      Platform.isWindows ? p.isWithin(ordner.toLowerCase(), datei.toLowerCase()) : p.isWithin(ordner, datei);

  @override
  Future<GepruefteKopie?> kopieren(String pfad, {required String ordner}) async {
    // Vorprüfung auf dem Pfad (reguläre Datei, kein Symlink, im Ordner) ...
    if (!await _regulaerInnerhalb(pfad, ordner)) return null;
    final echtOrdner = await Directory(ordner).resolveSymbolicLinks();
    // ... und die massgebliche Prüfung gegen das geöffnete Handle: Danach wird
    // nur noch aus diesem Handle gelesen, ein Austausch des Pfads wirkt nicht mehr.
    final offen = oeffneGeprueft(pfad);
    if (offen == null) return null;
    Directory? tmp;
    Future<void> weg() async {
      try {
        await tmp?.delete(recursive: true);
      } on FileSystemException {
        // beim nächsten Start räumt das Betriebssystem den Temp-Ordner auf
      }
    }

    try {
      if (!_innerhalb(echtOrdner, offen.echterPfad)) return null;
      // mkdtemp: Ordner nur für den Benutzer (0700 unter Linux/macOS, Profil unter Windows).
      tmp = await Directory.systemTemp.createTemp('juro-paperless-');
      final ziel = File(p.join(tmp.path, 'upload${p.extension(pfad)}'));
      final aus = ziel.openWrite();
      final sha = _Merker(), md = _Merker();
      final shaIn = sha256.startChunkedConversion(sha), mdIn = md5.startChunkedConversion(md);
      var n = 0;
      try {
        // Ein einziger Lesevorgang für Prüfsummen und Kopie.
        await for (final teil in File(offen.lesepfad).openRead()) {
          shaIn.add(teil);
          mdIn.add(teil);
          aus.add(teil);
          n += teil.length;
        }
      } finally {
        await aus.close();
      }
      shaIn.close();
      mdIn.close();
      return GepruefteKopie(pfad: ziel.path, groesse: n, sha256: sha.wert.toString(), md5: md.wert.toString(), weg: weg);
    } catch (_) {
      await weg();
      rethrow;
    } finally {
      offen.schliessen();
    }
  }

  /// Löst [von] auf, verlangt eine reguläre Datei innerhalb des aufgelösten
  /// Ordners mit den erwarteten Eigenschaften und liefert den aufgelösten Pfad.
  ///
  /// Restrisiko: Zwischen dieser Prüfung und dem Umbenennen bleibt ein
  /// winziges Fenster, in dem ein Angreifer mit Schreibrecht im Ordner den
  /// Pfad austauschen könnte. Handle-basiertes Umbenennen (renameat mit
  /// O_NOFOLLOW-Verzeichnisdeskriptoren, Windows-Handle-Rename) wird bewusst
  /// nicht gebaut; stattdessen wird unmittelbar vorher geprüft, umbenannt
  /// wird nur der aufgelöste Pfad (nie ein Symlink), und vor dem Papierkorb
  /// wird die Datei erneut im privaten Unterordner geprüft.
  Future<String> _quelle(String von, String echtOrdner, DateiInfo? erwartet) async {
    if (await FileSystemEntity.type(von, followLinks: false) != FileSystemEntityType.file) {
      throw FileSystemException('Keine reguläre Datei', von);
    }
    final echtVon = await File(von).resolveSymbolicLinks();
    if (!_innerhalb(echtOrdner, echtVon)) {
      throw FileSystemException('Datei liegt ausserhalb des überwachten Ordners', von);
    }
    final s = await File(echtVon).stat();
    if (s.type != FileSystemEntityType.file) throw FileSystemException('Keine reguläre Datei', von);
    if (erwartet != null && DateiInfo(s.size, s.modified.millisecondsSinceEpoch) != erwartet) {
      throw FileSystemException('Die Datei hat sich geändert', von);
    }
    return echtVon;
  }

  @override
  Future<String> verschieben(String von, String nach, {required String ordner, DateiInfo? erwartet}) async {
    final echtOrdner = await Directory(ordner).resolveSymbolicLinks();
    final zielOrdner = p.dirname(nach);
    // Vor dem Anlegen: der bestehende Teil des Ziels muss die Regel erfüllen.
    var vorhanden = zielOrdner;
    while (!await Directory(vorhanden).exists() && p.dirname(vorhanden) != vorhanden) {
      vorhanden = p.dirname(vorhanden);
    }
    final echtVorhanden = await Directory(vorhanden).resolveSymbolicLinks();
    final zProblem = await _kettenProblem(echtOrdner, echtVorhanden);
    if (zProblem != null) throw AktionVerboten(zProblem);
    // Fehlende Zielordner einzeln mit `mkdir -m 700` (ohne -p: scheitert, wenn
    // der Eintrag schon existiert) unter dem aufgelösten bestehenden Teil anlegen
    // (umask 002 darf keine unsicheren Ordner erzeugen).
    var erwartetZiel = echtVorhanden;
    if (zielOrdner != vorhanden) {
      for (final t in p.split(p.relative(zielOrdner, from: vorhanden))) {
        erwartetZiel = p.join(erwartetZiel, t);
        if (await FileSystemEntity.type(erwartetZiel, followLinks: false) != FileSystemEntityType.notFound) {
          throw AktionVerboten('Zielordner existiert unerwartet');
        }
        if (Platform.isWindows) {
          await Directory(erwartetZiel).create();
        } else {
          final c = await Process.run('mkdir', ['-m', '700', '--', erwartetZiel]);
          if (c.exitCode != 0) throw AktionVerboten('Zielordner konnte nicht angelegt werden');
          if (await FileSystemEntity.type(erwartetZiel, followLinks: false) != FileSystemEntityType.directory) {
            throw AktionVerboten('Zielordner ist kein echtes Verzeichnis');
          }
          try {
            await _pruefeEigentuemer(erwartetZiel);
          } on FileSystemException catch (e) {
            throw AktionVerboten(e.message);
          }
        }
      }
    }
    final echtZiel = await Directory(zielOrdner).resolveSymbolicLinks();
    if (Platform.isWindows ? echtZiel.toLowerCase() != erwartetZiel.toLowerCase() : echtZiel != erwartetZiel) throw AktionVerboten('Das Ziel entspricht nicht dem erwarteten Pfad');
    if (echtZiel != echtOrdner && !_innerhalb(echtOrdner, echtZiel)) {
      throw FileSystemException('Ziel liegt ausserhalb des überwachten Ordners', nach);
    }
    // Ganze Kette bis zum Ziel erneut prüfen, bevor umbenannt wird.
    final z2 = await _kettenProblem(echtOrdner, echtZiel);
    if (z2 != null) throw AktionVerboten(z2);
    final echtVon = await _quelle(von, echtOrdner, erwartet);
    final qProblem = await _kettenProblem(echtOrdner, p.dirname(echtVon));
    if (qProblem != null) throw AktionVerboten(qProblem);
    var ziel = p.join(echtZiel, p.basename(nach));
    var n = 2;
    while (await FileSystemEntity.type(ziel, followLinks: false) != FileSystemEntityType.notFound) {
      ziel = p.join(echtZiel, '${p.basenameWithoutExtension(nach)} ($n)${p.extension(nach)}');
      n++;
    }
    await File(echtVon).rename(ziel);
    return ziel;
  }

  Future<void> _pruefeEigentuemer(String pfad) async {
    final ich = await Process.run('id', ['-u']);
    final b = Platform.isMacOS ? ['-f', '%u', pfad] : ['-c', '%u', pfad];
    final besitzer = await Process.run('stat', b);
    if (ich.exitCode != 0 || besitzer.exitCode != 0 || '${ich.stdout}'.trim() != '${besitzer.stdout}'.trim()) {
      throw FileSystemException('Besitzer ist nicht der aktuelle Benutzer', pfad);
    }
  }

  /// Basisordner [internOrdner]: echtes Verzeichnis, Besitzer = Benutzer,
  /// 0700 (für Gruppe und andere weder les- noch beschreibbar).
  Future<Directory> _basis(String echtOrdner) async {
    final basis = Directory(p.join(echtOrdner, internOrdner));
    if (await FileSystemEntity.type(basis.path, followLinks: false) == FileSystemEntityType.notFound) await basis.create();
    if (await FileSystemEntity.type(basis.path, followLinks: false) != FileSystemEntityType.directory) {
      throw FileSystemException('Privater Basisordner ist kein echtes Verzeichnis', basis.path);
    }
    if (!Platform.isWindows) {
      // Erst Besitzer prüfen (ohne chmod an fremden Ordnern), dann Modus setzen.
      await _pruefeEigentuemer(basis.path);
      final c = await Process.run('chmod', ['700', basis.path]);
      if (c.exitCode != 0) throw FileSystemException('chmod fehlgeschlagen', basis.path);
      if (basis.statSync().mode & 0x1ff != 0x1c0) throw FileSystemException('Basisordner hat nicht den Modus 0700', basis.path);
    }
    return basis;
  }

  /// Prüft jedes Verzeichnis von [von] (aufgelöster überwachter Ordner) bis
  /// [bis] (aufgelöst, innerhalb): echtes Verzeichnis (lstat, keine
  /// Verknüpfung), Besitzer = Benutzer oder root, für Gruppe/andere nicht
  /// beschreibbar (auch nicht mit Sticky-Bit). Windows: ACL-Prüfung nicht
  /// umgesetzt (SICHERHEIT.md). Liefert den Grund oder null.
  Future<String?> _kettenProblem(String von, String bis) async {
    if (Platform.isWindows) return null;
    try {
      final teile = <String>[von];
      if (bis != von) {
        if (!p.isWithin(von, bis)) return 'Der Ordner liegt ausserhalb des überwachten Ordners';
        var akt = von;
        for (final t in p.split(p.relative(bis, from: von))) {
          akt = p.join(akt, t);
          teile.add(akt);
        }
      }
      for (final d in teile) {
        if (FileSystemEntity.typeSync(d, followLinks: false) != FileSystemEntityType.directory) {
          return 'Ein Ordner im Pfad ist eine Verknüpfung oder fehlt';
        }
        if (FileStat.statSync(d).mode & 0x12 != 0) return 'Ein Ordner im Pfad ist für andere Benutzer beschreibbar';
      }
      final ich = (await Process.run('id', ['-u'])).stdout.toString().trim();
      final r = await Process.run('stat', [Platform.isMacOS ? '-f' : '-c', '%u', ...teile]);
      if (r.exitCode != 0) return 'Der Ordner konnte nicht geprüft werden';
      final ids = r.stdout.toString().trim().split('\n');
      if (ids.length != teile.length) return 'Der Ordner konnte nicht geprüft werden';
      if (ids.any((i) => i.trim() != ich && i.trim() != '0')) return 'Ein Ordner im Pfad gehört einem anderen Benutzer';
      return null;
    } on Exception {
      return 'Der Ordner konnte nicht geprüft werden';
    }
  }

  @override
  Future<String?> aktionVerbot(String datei, {required String ordner}) async {
    try {
      final echtOrdner = await Directory(ordner).resolveSymbolicLinks();
      final echtDatei = await File(datei).resolveSymbolicLinks();
      return await _kettenProblem(echtOrdner, p.dirname(echtDatei));
    } on FileSystemException {
      return 'Der Ordner konnte nicht geprüft werden';
    }
  }

  /// Frischer, zufällig benannter Ordner (mkdtemp) unter [internOrdner],
  /// verifiziert: echtes Verzeichnis, Besitzer = aktueller Benutzer, Modus 0700
  /// (Windows: ACL nur für den Benutzer). Sonst Abbruch.
  Future<Directory> _privaterOrdner(String echtOrdner) async {
    final basis = await _basis(echtOrdner);
    final dir = await basis.createTemp('v');
    try {
      if (await FileSystemEntity.type(dir.path, followLinks: false) != FileSystemEntityType.directory) {
        throw FileSystemException('Kein echtes Verzeichnis', dir.path);
      }
      if (Platform.isWindows) {
        final user = Platform.environment['USERNAME'];
        if (user == null || user.isEmpty) throw FileSystemException('Benutzername unbekannt', dir.path);
        final r = await Process.run('icacls', [dir.path, '/inheritance:r', '/grant:r', '$user:(OI)(CI)F']);
        if (r.exitCode != 0) throw FileSystemException('ACL konnte nicht gesetzt werden', dir.path);
      } else {
        final c = await Process.run('chmod', ['700', dir.path]);
        if (c.exitCode != 0) throw FileSystemException('chmod fehlgeschlagen', dir.path);
        if (dir.statSync().mode & 0x1ff != 0x1c0) throw FileSystemException('Modus ist nicht 0700', dir.path);
        await _pruefeEigentuemer(dir.path);
      }
    } catch (_) {
      try {
        await dir.delete();
      } on FileSystemException {
        // leer, bleibt höchstens als leerer Ordner liegen
      }
      rethrow;
    }
    return dir;
  }

  @override
  Future<String> inPrivat(String von, {required String ordner, required DateiInfo erwartet}) async {
    final echtOrdner = await Directory(ordner).resolveSymbolicLinks();
    final verbot = await aktionVerbot(von, ordner: ordner);
    if (verbot != null) throw AktionVerboten(verbot);
    final dir = await _privaterOrdner(echtOrdner);
    final String neu;
    try {
      neu = await verschieben(von, p.join(dir.path, p.basename(von)), ordner: ordner, erwartet: erwartet);
    } catch (_) {
      try {
        await dir.delete();
      } on FileSystemException {
        // nicht leer: Datei bleibt als Quarantäne
      }
      rethrow;
    }
    // Erneute Prüfung am neuen Ort; bei Abweichung bleibt die Datei dort
    // (Quarantäne) und geht NICHT in den Papierkorb.
    final s = await File(neu).stat();
    if (await FileSystemEntity.type(neu, followLinks: false) != FileSystemEntityType.file ||
        DateiInfo(s.size, s.modified.millisecondsSinceEpoch) != erwartet) {
      throw QuarantaeneFehler(neu, 'Die Datei hat sich nach dem Verschieben verändert');
    }
    return neu;
  }
}

/// Verschiebt Dateien in den Papierkorb des Systems. Nie endgültig löschen.
abstract class Papierkorb {
  /// Wirft bei Fehlern; die Datei bleibt dann unberührt liegen.
  Future<void> verschiebe(String pfad);
}

/// Aufruf eines Hilfsprogramms. Der Dateipfad kommt NIE in einen Skript-Text:
/// unter Linux und macOS als eigenes Argument (keine Shell), unter Windows
/// nur über eine Umgebungsvariable.
class TrashBefehl {
  const TrashBefehl(this.programm, this.argumente, [this.umgebung = const {}]);
  final String programm;
  final List<String> argumente;
  final Map<String, String> umgebung;
}

/// Umgebungsvariable, in der der Pfad an PowerShell geht.
const trashPfadVariable = 'JURO_TRASH_PATH';

TrashBefehl trashBefehl(String system, String pfad) {
  switch (system) {
    case 'linux':
      return TrashBefehl('gio', ['trash', '--', pfad]);
    case 'macos':
      // Fester Skripttext; der Pfad ist das einzige Argument von «run argv».
      return TrashBefehl('osascript', [
        '-e', 'on run argv',
        '-e', 'tell application "Finder" to delete (POSIX file (item 1 of argv) as alias)',
        '-e', 'end run',
        pfad,
      ]);
    case 'windows':
      return const TrashBefehl('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        // Netzlaufwerke, UNC-Pfade und Wechselmedien haben keinen Papierkorb:
        // Windows löschte dort endgültig. Deshalb nur feste lokale Laufwerke
        // (Exit-Code 3 = nicht verfügbar).
        r'$ErrorActionPreference = "Stop"; $p = $env:JURO_TRASH_PATH; '
            r"if ($p.StartsWith('\\')) { exit 3 }; "
            r"if ([System.IO.DriveInfo]::new($p.Substring(0, 1)).DriveType -ne 'Fixed') { exit 3 }; "
            r'Add-Type -AssemblyName Microsoft.VisualBasic; '
            r'[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, "OnlyErrorDialogs", "SendToRecycleBin")',
      ]).mitUmgebung({trashPfadVariable: pfad});
  }
  throw UnsupportedError('Kein Papierkorb auf dieser Plattform');
}

extension on TrashBefehl {
  TrashBefehl mitUmgebung(Map<String, String> u) => TrashBefehl(programm, argumente, u);
}

/// Der Papierkorb ist hier nicht verfügbar (Netzlaufwerk, Wechselmedium, …).
/// Die Datei bleibt dann unberührt; die Synchronisation weicht auf «Erledigt» aus.
class PapierkorbNichtVerfuegbar implements Exception {
  const PapierkorbNichtVerfuegbar(this.grund);
  final String grund;

  @override
  String toString() => 'Papierkorb nicht verfügbar: $grund';
}

/// Grobe Vorprüfung; null = erlaubt. Windows prüft zusätzlich im Skript den
/// Laufwerkstyp. Linux: `gio trash` scheitert auf Dateisystemen ohne
/// Papierkorb, ohne zu löschen (kein `--force`).
String? papierkorbVerbot(String system, String pfad) {
  if (system == 'windows' && pfad.startsWith(r'\\')) return 'Netzwerkpfad (UNC)';
  if (system == 'macos' && (pfad.startsWith('/Volumes/') || pfad.startsWith('/Network/') || pfad.startsWith('/net/'))) {
    return 'externes oder Netzwerk-Volume';
  }
  return null;
}

class SystemPapierkorb implements Papierkorb {
  @override
  Future<void> verschiebe(String pfad) async {
    final verbot = papierkorbVerbot(Platform.operatingSystem, pfad);
    if (verbot != null) throw PapierkorbNichtVerfuegbar(verbot);
    final b = trashBefehl(Platform.operatingSystem, pfad);
    final r = await Process.run(b.programm, b.argumente, environment: b.umgebung, runInShell: false);
    if (r.exitCode == 3 && Platform.isWindows) throw const PapierkorbNichtVerfuegbar('kein lokales, festes Laufwerk');
    if (r.exitCode != 0) throw FileSystemException('Papierkorb: ${'${r.stderr}'.trim()}', pfad);
  }
}
