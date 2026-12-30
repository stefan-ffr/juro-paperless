import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:juro_paperless/sync/dateien.dart';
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
        expect(b.umgebung[trashPfadVariable], r'C:\Users\x\' + name);
      });
    }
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
      await expectLater(sd.verschieben(a.path, p.join(ordner.path, 'Erledigt', 'a.pdf'), ordner: ordner.path), throwsA(isA<FileSystemException>()));
      expect(a.existsSync(), isTrue);
      expect(aussen.listSync(), isEmpty);
    });

    test('Verschieben: ein Symlink als Quelle wird abgelehnt', () async {
      final ziel = File(p.join(aussen.path, 'z.pdf'))..writeAsStringSync('x');
      final link = Link(p.join(ordner.path, 'l.pdf'))..createSync(ziel.path);
      await expectLater(sd.verschieben(link.path, p.join(ordner.path, 'Erledigt', 'l.pdf'), ordner: ordner.path), throwsA(isA<FileSystemException>()));
      expect(ziel.existsSync(), isTrue);
    });
  });
}
