import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:juro_paperless/sync/dateien.dart';
import 'package:juro_paperless/sync/offene_datei.dart';
import 'package:path/path.dart' as p;

const boese = ["a'; calc; '.pdf", r'$(id).pdf', '`x`.pdf', 'a" & calc & ".pdf', 'a b;rm -rf ~.pdf'];

void main() {
  group('Papierkorb-Befehle: der Pfad steht nie in einem Skripttext', () {
    for (final name in boese) {
      final pfad = '/tmp/$name';
      test('Linux: $name', () {
        final b = trashBefehl('linux', pfad);
        expect(b.programm, 'gio');
        expect(b.argumente, ['trash', '--', pfad]); // eigenes Argument, keine Shell
      });
      test('macOS: $name', () {
        final b = trashBefehl('macos', pfad);
        // Skriptzeilen (hinter -e) sind fest; nur das letzte Argument ist der Pfad.
        final skripte = [for (var i = 0; i < b.argumente.length - 1; i++) if (b.argumente[i] == '-e') b.argumente[i + 1]];
        expect(skripte.any((s) => s.contains(name) || s.contains('/tmp/')), isFalse);
        expect(b.argumente.last, pfad);
      });
      test('Windows: $name', () {
        final b = trashBefehl('windows', r'C:\Users\x\' + name);
        expect(b.argumente.any((a) => a.contains(name)), isFalse);
        expect(b.argumente.join(' '), contains(r'$env:JURO_TRASH_PATH'));
        expect(b.argumente.join(' '), contains(r'$ErrorActionPreference = "Stop"'));
        // Kein endgültiges Löschen auf Netzlaufwerken/Wechselmedien.
        expect(b.argumente.join(' '), contains("DriveType -ne 'Fixed'"));
        expect(b.argumente.join(' '), contains(r"StartsWith('\\')"));
        expect(b.umgebung[trashPfadVariable], r'C:\Users\x\' + name);
      });
    }
  });

  test('Papierkorb-Vorprüfung: UNC und externe/Netzwerk-Volumes sind verboten', () {
    expect(papierkorbVerbot('windows', r'\\server\freigabe\a.pdf'), isNotNull);
    expect(papierkorbVerbot('windows', r'C:\Users\x\a.pdf'), isNull);
    expect(papierkorbVerbot('macos', '/Volumes/NAS/a.pdf'), isNotNull);
    expect(papierkorbVerbot('macos', '/Users/x/a.pdf'), isNull);
    expect(papierkorbVerbot('linux', '/home/x/a.pdf'), isNull);
  });

  test('Linux: gio trash führt nichts aus (falls gio vorhanden)', () async {
    if (!Platform.isLinux || Process.runSync('which', ['gio']).exitCode != 0) return;
    final tmp = Directory.systemTemp.createTempSync('trash');
    addTearDown(() => tmp.deleteSync(recursive: true));
    // Ein Skript, das liefe, würde «ausgefuehrt-N» im Arbeitsordner anlegen.
    final spuren = [File('ausgefuehrt-1'), File('ausgefuehrt-2')];
    addTearDown(() {
      for (final s in spuren) {
        if (s.existsSync()) s.deleteSync();
      }
    });
    final datei = File(p.join(tmp.path, 'x; touch ausgefuehrt-1; .pdf'))..writeAsStringSync('x');
    final zweite = File(p.join(tmp.path, r'$(touch ausgefuehrt-2).pdf'))..writeAsStringSync('x');
    for (final f in [datei, zweite]) {
      try {
        await SystemPapierkorb().verschiebe(f.path);
      } on FileSystemException {
        // Kein Papierkorb auf diesem Dateisystem: die Datei bleibt liegen, auch gut.
      }
    }
    expect(spuren.any((s) => s.existsSync()), isFalse);
  });

  group('SystemDateien', () {
    late Directory tmp, ordner, aussen;
    final sd = SystemDateien();

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('sd');
      ordner = Directory(p.join(tmp.path, 'scans'))..createSync();
      aussen = Directory(p.join(tmp.path, 'aussen'))..createSync();
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('reguläre Datei: info und private Kopie mit passenden Prüfsummen', () async {
      final f = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('hello');
      final i = await sd.info(f.path, ordner: ordner.path);
      expect(i!.groesse, 5);
      final k = (await sd.kopieren(f.path, ordner: ordner.path))!;
      expect(k.groesse, 5);
      expect(k.sha256, '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824');
      expect(k.md5, '5d41402abc4b2a76b9719d911017c592');
      expect(k.pfad.startsWith(ordner.path), isFalse, reason: 'Kopie liegt im privaten Temp-Ordner');
      expect(File(k.pfad).readAsStringSync(), 'hello');
      await k.verwerfen();
      expect(File(k.pfad).existsSync(), isFalse);
      expect(Directory(p.dirname(k.pfad)).existsSync(), isFalse);
    });

    test('Symlink auf Datei ausserhalb: weder info noch Kopie, nicht in der Liste als Ziel nutzbar', () async {
      final geheim = File(p.join(aussen.path, 'geheim.txt'))..writeAsStringSync('geheim');
      final link = Link(p.join(ordner.path, 'x.pdf'))..createSync(geheim.path);
      expect(await sd.info(link.path, ordner: ordner.path), isNull);
      expect(await sd.kopieren(link.path, ordner: ordner.path), isNull);
      expect(await sd.liste(ordner.path), isEmpty);
    });

    test('Symlink auf Datei innerhalb des Ordners wird ebenfalls nicht verfolgt', () async {
      final echt = File(p.join(ordner.path, 'echt.pdf'))..writeAsStringSync('x');
      final link = Link(p.join(ordner.path, 'link.pdf'))..createSync(echt.path);
      expect(await sd.info(link.path, ordner: ordner.path), isNull);
    });

    test('Verlinkter Elternordner nach aussen: nichts wird gelesen', () async {
      File(p.join(aussen.path, 'b.pdf')).writeAsStringSync('fremd');
      Link(p.join(ordner.path, 'sub')).createSync(aussen.path);
      final pfad = p.join(ordner.path, 'sub', 'b.pdf');
      expect(await sd.info(pfad, ordner: ordner.path), isNull);
      expect(await sd.kopieren(pfad, ordner: ordner.path), isNull);
      expect(await sd.liste(ordner.path), isEmpty);
    });

    test('Handle: reguläre Datei wird geöffnet, echter Pfad stimmt', () {
      if (!Platform.isLinux && !Platform.isMacOS) return;
      final f = File(p.join(ordner.path, 'h.pdf'))..writeAsStringSync('inhalt');
      final o = oeffneGeprueft(f.path)!;
      addTearDown(o.schliessen);
      expect(o.echterPfad, f.resolveSymbolicLinksSync());
      expect(File(o.lesepfad).readAsStringSync(), 'inhalt');
    });

    test('Handle: Symlink, Verzeichnis und fehlende Datei werden abgelehnt', () {
      if (!Platform.isLinux && !Platform.isMacOS) return;
      final ziel = File(p.join(aussen.path, 'z.txt'))..writeAsStringSync('x');
      final link = Link(p.join(ordner.path, 'l.pdf'))..createSync(ziel.path);
      expect(oeffneGeprueft(link.path), isNull);
      expect(oeffneGeprueft(ordner.path), isNull);
      expect(oeffneGeprueft(p.join(ordner.path, 'gibtsnicht.pdf')), isNull);
    });

    test('Handle: Austausch des Pfads nach dem Öffnen ändert den Inhalt nicht (TOCTOU)', () {
      if (!Platform.isLinux && !Platform.isMacOS) return;
      final f = File(p.join(ordner.path, 'h.pdf'))..writeAsStringSync('original');
      final geheim = File(p.join(aussen.path, 'geheim.txt'))..writeAsStringSync('geheim');
      final o = oeffneGeprueft(f.path)!;
      addTearDown(o.schliessen);
      // Angreifer ersetzt die Datei durch einen Symlink auf etwas anderes.
      f.deleteSync();
      Link(f.path).createSync(geheim.path);
      expect(File(o.lesepfad).readAsStringSync(), 'original');
    });

    test('Handle: Elternordner nach aussen verlinkt, echter Pfad liegt ausserhalb', () async {
      if (!Platform.isLinux && !Platform.isMacOS) return;
      File(p.join(aussen.path, 'b.pdf')).writeAsStringSync('fremd');
      Link(p.join(ordner.path, 'sub')).createSync(aussen.path);
      final o = oeffneGeprueft(p.join(ordner.path, 'sub', 'b.pdf'));
      // Entweder abgelehnt oder der echte Pfad zeigt nach aussen.
      if (o != null) {
        addTearDown(o.schliessen);
        expect(p.isWithin(await ordner.resolveSymbolicLinks(), o.echterPfad), isFalse);
      }
    });

    test('Verschieben: Kollision bekommt Zähler, nichts wird überschrieben', () async {
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('neu');
      Directory(p.join(ordner.path, 'Erledigt')).createSync();
      File(p.join(ordner.path, 'Erledigt', 'a.pdf')).writeAsStringSync('alt');
      final ziel = await sd.verschieben(a.path, p.join(ordner.path, 'Erledigt', 'a.pdf'), ordner: ordner.path);
      expect(p.basename(ziel), 'a (2).pdf');
      expect(File(p.join(ordner.path, 'Erledigt', 'a.pdf')).readAsStringSync(), 'alt');
      expect(File(ziel).readAsStringSync(), 'neu');
      expect(a.existsSync(), isFalse);
    });

    test('Verschieben: «Erledigt» als Symlink nach aussen wird abgelehnt, Datei bleibt', () async {
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('x');
      Link(p.join(ordner.path, 'Erledigt')).createSync(aussen.path);
      await expectLater(sd.verschieben(a.path, p.join(ordner.path, 'Erledigt', 'a.pdf'), ordner: ordner.path), throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(a.existsSync(), isTrue);
      expect(aussen.listSync(), isEmpty);
    });

    test('Verschieben: ein Symlink als Quelle wird abgelehnt', () async {
      final ziel = File(p.join(aussen.path, 'z.pdf'))..writeAsStringSync('x');
      final link = Link(p.join(ordner.path, 'l.pdf'))..createSync(ziel.path);
      await expectLater(sd.verschieben(link.path, p.join(ordner.path, 'Erledigt', 'l.pdf'), ordner: ordner.path), throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(ziel.existsSync(), isTrue);
    });

    test('Verschieben: Quelle über verlinkten Elternordner nach aussen wird abgelehnt', () async {
      if (Platform.isWindows) return;
      final fremd = File(p.join(aussen.path, 'b.pdf'))..writeAsStringSync('fremd');
      Link(p.join(ordner.path, 'sub')).createSync(aussen.path);
      await expectLater(sd.verschieben(p.join(ordner.path, 'sub', 'b.pdf'), p.join(ordner.path, 'Erledigt', 'b.pdf'), ordner: ordner.path),
          throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(fremd.existsSync(), isTrue);
    });

    test('Verschieben: geänderte Datei (Grösse/Zeit) wird nicht angefasst', () async {
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('alt');
      final s0 = a.statSync();
      final erwartet = DateiInfo(s0.size, s0.modified.millisecondsSinceEpoch);
      a.writeAsStringSync('geändert und länger');
      await expectLater(sd.verschieben(a.path, p.join(ordner.path, 'Erledigt', 'a.pdf'), ordner: ordner.path, erwartet: erwartet),
          throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(a.existsSync(), isTrue);
    });

    test('inPrivat: Datei landet im privaten Unterordner, Original weg, Inhalt gleich', () async {
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('inhalt');
      final s0 = a.statSync();
      final neu = await sd.inPrivat(a.path, ordner: ordner.path, erwartet: DateiInfo(s0.size, s0.modified.millisecondsSinceEpoch));
      expect(p.basename(p.dirname(p.dirname(neu))), internOrdner);
      expect(File(neu).readAsStringSync(), 'inhalt');
      expect(a.existsSync(), isFalse);
      if (!Platform.isWindows) {
        expect(Directory(p.dirname(neu)).statSync().mode & 0x1ff, 0x1c0, reason: '0700');
      }
    });

    test('inPrivat: veränderte Datei oder Symlink bewegt nichts', () async {
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('inhalt');
      await expectLater(sd.inPrivat(a.path, ordner: ordner.path, erwartet: const DateiInfo(1, 1)), throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(a.existsSync(), isTrue);
      if (Platform.isWindows) return;
      final ziel = File(p.join(aussen.path, 'z.pdf'))..writeAsStringSync('x');
      final link = Link(p.join(ordner.path, 'l.pdf'))..createSync(ziel.path);
      await expectLater(sd.inPrivat(link.path, ordner: ordner.path, erwartet: const DateiInfo(1, 1)), throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(ziel.existsSync(), isTrue);
      expect(link.existsSync(), isTrue);
    });

    test('inPrivat: privater Ordner als Symlink nach aussen wird abgelehnt', () async {
      if (Platform.isWindows) return;
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('inhalt');
      final s0 = a.statSync();
      Link(p.join(ordner.path, internOrdner)).createSync(aussen.path);
      await expectLater(sd.inPrivat(a.path, ordner: ordner.path, erwartet: DateiInfo(s0.size, s0.modified.millisecondsSinceEpoch)),
          throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(a.existsSync(), isTrue);
      expect(aussen.listSync(), isEmpty);
    });

    test('inPrivat: für andere beschreibbarer Ordner (auch mit Sticky) = AktionVerboten, nichts bewegt', () async {
      if (Platform.isWindows) return;
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('inhalt');
      final s0 = a.statSync();
      await Process.run('chmod', ['777', ordner.path]);
      await expectLater(sd.inPrivat(a.path, ordner: ordner.path, erwartet: DateiInfo(s0.size, s0.modified.millisecondsSinceEpoch)),
          throwsA(isA<AktionVerboten>()));
      expect(a.existsSync(), isTrue);
    });

    test('inPrivat: Basisordner mit zu offenen Rechten wird auf 0700 gesetzt und geprüft', () async {
      if (Platform.isWindows) return;
      Directory(p.join(ordner.path, internOrdner)).createSync();
      await Process.run('chmod', ['755', p.join(ordner.path, internOrdner)]);
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('inhalt');
      final s0 = a.statSync();
      await sd.inPrivat(a.path, ordner: ordner.path, erwartet: DateiInfo(s0.size, s0.modified.millisecondsSinceEpoch));
      expect(Directory(p.join(ordner.path, internOrdner)).statSync().mode & 0x1ff, 0x1c0);
    });

    test('aktionVerbot: Kette Ordner bis Elternordner; offener Ordner oder Unterordner verboten', () async {
      if (Platform.isWindows) return;
      final sub = Directory(p.join(ordner.path, 'sub', 'tief'))..createSync(recursive: true);
      final f = File(p.join(sub.path, 'a.pdf'))..writeAsStringSync('x');
      for (final d in [ordner.path, p.join(ordner.path, 'sub'), p.join(ordner.path, 'sub', 'tief')]) {
        await Process.run('chmod', ['700', ordner.path, p.join(ordner.path, 'sub'), sub.path]);
        expect(await sd.aktionVerbot(f.path, ordner: ordner.path), isNull);
        for (final m in ['777', '1777', '770', '702']) {
          await Process.run('chmod', [m, d]);
          expect(await sd.aktionVerbot(f.path, ordner: ordner.path), isNotNull, reason: '$d $m');
        }
      }
    });

    test('verschieben: offener Unterordner = AktionVerboten, nichts bewegt; auch bestehendes Ziel', () async {
      if (Platform.isWindows) return;
      final sub = Directory(p.join(ordner.path, 'sub'))..createSync();
      final f = File(p.join(sub.path, 'a.pdf'))..writeAsStringSync('x');
      await Process.run('chmod', ['777', sub.path]);
      await expectLater(sd.verschieben(f.path, p.join(ordner.path, 'Erledigt', 'sub', 'a.pdf'), ordner: ordner.path), throwsA(isA<AktionVerboten>()));
      expect(f.existsSync(), isTrue);
      await Process.run('chmod', ['700', sub.path]);
      final ziel = Directory(p.join(ordner.path, 'Erledigt'))..createSync();
      await Process.run('chmod', ['775', ziel.path]);
      await expectLater(sd.verschieben(f.path, p.join(ziel.path, 'a.pdf'), ordner: ordner.path), throwsA(isA<AktionVerboten>()));
      expect(f.existsSync(), isTrue);
      await Process.run('chmod', ['700', ziel.path]);
      await sd.verschieben(f.path, p.join(ziel.path, 'a.pdf'), ordner: ordner.path);
      expect(f.existsSync(), isFalse);
    });

    test('Basisordner: Verknüpfung statt Verzeichnis wird abgelehnt, nichts verändert', () async {
      if (Platform.isWindows) return;
      Link(p.join(ordner.path, internOrdner)).createSync(aussen.path);
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('x');
      final s0 = a.statSync();
      await expectLater(sd.inPrivat(a.path, ordner: ordner.path, erwartet: DateiInfo(s0.size, s0.modified.millisecondsSinceEpoch)), throwsA(anyOf(isA<FileSystemException>(), isA<AktionVerboten>())));
      expect(a.existsSync(), isTrue);
    });

    test('verschieben: fehlende Zielordner entstehen mit 0700, auch bei umask 002', () async {
      if (Platform.isWindows) return;
      final a = File(p.join(ordner.path, 'a.pdf'))..writeAsStringSync('x');
      final ziel = await sd.verschieben(a.path, p.join(ordner.path, 'Erledigt', 'u1', 'u2', 'a.pdf'), ordner: ordner.path);
      for (final d in [p.join(ordner.path, 'Erledigt'), p.join(ordner.path, 'Erledigt', 'u1'), p.dirname(ziel)]) {
        expect(Directory(d).statSync().mode & 0x1ff, 0x1c0, reason: d);
      }
      expect(File(ziel).existsSync(), isTrue);
    });
  });
}
