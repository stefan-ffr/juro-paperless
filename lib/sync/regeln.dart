import 'package:path/path.dart' as p;

/// Name des Unterordners für übernommene Dateien.
const erledigtOrdner = 'Erledigt';

/// Wird die Datei übersprungen? Ignoriert werden unfertige Downloads
/// (`.teil`, `.part`, `.crdownload`, `.tmp`), Office-Sperrdateien (`~$…`),
/// versteckte Dateien (Punkt am Anfang) und alles im Ordner «Erledigt».
bool istIgnoriert(String pfad, String ordner) {
  final rel = p.split(p.relative(pfad, from: ordner));
  if (rel.isEmpty || rel.first == '..') return true;
  // Ordner «Erledigt» (auch verschachtelt) und versteckte Ordner.
  for (final teil in rel.sublist(0, rel.length - 1)) {
    if (teil == erledigtOrdner || teil.startsWith('.')) return true;
  }
  final name = rel.last;
  if (name.startsWith('.') || name.startsWith('~\$')) return true;
  final klein = name.toLowerCase();
  for (final endung in const ['.teil', '.part', '.crdownload', '.tmp', '.partial']) {
    if (klein.endsWith(endung)) return true;
  }
  return false;
}

/// Beobachtet Dateien, bis sich Grösse und Änderungszeit nicht mehr ändern.
///
/// Eine Datei gilt als fertig, wenn zwei aufeinanderfolgende Beobachtungen
/// dieselbe Grösse und mtime liefern (Kopiervorgänge schreiben noch).
class StabilitaetsPruefer {
  final Map<String, (int, int)> _letzte = {};

  /// Neue Beobachtung; true = stabil (zweimal gleich).
  bool beobachte(String pfad, int groesse, int mtime) {
    final alt = _letzte[pfad];
    _letzte[pfad] = (groesse, mtime);
    return alt != null && alt.$1 == groesse && alt.$2 == mtime;
  }

  /// Datei hat die Prüfung bestanden oder ist weg: vergessen.
  void vergessen(String pfad) => _letzte.remove(pfad);

  /// Pfade, die noch beobachtet werden.
  Iterable<String> get offen => _letzte.keys;

  bool get leer => _letzte.isEmpty;
}
