import 'package:flutter_test/flutter_test.dart';
import 'package:juro_paperless/sync/modelle.dart';
import 'package:juro_paperless/sync/regeln.dart';

void main() {
  const o = '/daten/scans';

  test('Ignoriert: unfertige Downloads, Sperrdateien, versteckte Dateien, Ordner Erledigt', () {
    for (final n in ['a.pdf.teil', 'a.pdf.part', 'B.PDF.PART', 'x.crdownload', 'y.tmp', r'~$Brief.docx', '.DS_Store', '.hidden.pdf']) {
      expect(istIgnoriert('$o/$n', o), isTrue, reason: n);
    }
    expect(istIgnoriert('$o/Erledigt/a.pdf', o), isTrue);
    expect(istIgnoriert('$o/2026/Erledigt/a.pdf', o), isTrue);
    expect(istIgnoriert('$o/.stversions/a.pdf', o), isTrue);
    expect(istIgnoriert('/anderswo/a.pdf', o), isTrue);
  });

  test('Nicht ignoriert: normale Dateien, auch in Unterordnern und mit ähnlichen Namen', () {
    for (final n in ['a.pdf', 'Rechnung 2026.pdf', 'sub/b.jpg', 'Erledigte Sachen/c.pdf', 'part.pdf', 'teil.pdf', 'a~b.pdf']) {
      expect(istIgnoriert('$o/$n', o), isFalse, reason: n);
    }
  });

  test('Stabilität: erst die zweite gleiche Beobachtung zählt', () {
    final s = StabilitaetsPruefer();
    expect(s.beobachte('/a', 10, 100), isFalse);
    expect(s.beobachte('/a', 10, 100), isTrue);
    // Datei wächst: von vorn.
    expect(s.beobachte('/b', 10, 100), isFalse);
    expect(s.beobachte('/b', 20, 100), isFalse);
    expect(s.beobachte('/b', 20, 200), isFalse);
    expect(s.beobachte('/b', 20, 200), isTrue);
    s.vergessen('/b');
    expect(s.beobachte('/b', 20, 200), isFalse);
    expect(s.offen, containsAll(['/a', '/b']));
  });

  test('Backoff: 30 s, 60 s, 120 s … höchstens 1 h', () {
    expect([for (var i = 1; i <= 9; i++) backoffFuer(i).inSeconds], [30, 60, 120, 240, 480, 960, 1920, 3600, 3600]);
    expect(backoffFuer(0).inSeconds, 30);
    expect(backoffFuer(500).inSeconds, 3600);
  });
}
