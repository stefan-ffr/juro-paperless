import 'package:sqlite3/sqlite3.dart';

import 'modelle.dart';

/// Warteschlange und Ordnerliste in SQLite; übersteht einen Neustart.
///
/// Alles gehört zu einem [konto] («Server|Benutzer-ID»): Ordner und
/// Einträge eines anderen Kontos sind unsichtbar und werden nie unter dem
/// aktuellen Konto hochgeladen.
class SyncSpeicher {
  SyncSpeicher(this._db) {
    _migrieren();
  }

  factory SyncSpeicher.datei(String pfad) => SyncSpeicher(sqlite3.open(pfad));
  factory SyncSpeicher.imSpeicher() => SyncSpeicher(sqlite3.openInMemory());

  final Database _db;

  void _migrieren() {
    final v = _db.select('PRAGMA user_version').first.values.first as int;
    if (v < 1) {
      _db.execute('''
        CREATE TABLE ordner (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          konto TEXT NOT NULL,
          pfad TEXT NOT NULL,
          tags TEXT NOT NULL DEFAULT '[]',
          korrespondent INTEGER,
          aktion TEXT NOT NULL DEFAULT 'liegenLassen',
          netz INTEGER NOT NULL DEFAULT 0,
          aktiv INTEGER NOT NULL DEFAULT 1,
          UNIQUE (konto, pfad)
        );
        CREATE TABLE eintrag (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          konto TEXT NOT NULL,
          ordner_id INTEGER NOT NULL,
          pfad TEXT NOT NULL,
          groesse INTEGER NOT NULL,
          mtime INTEGER NOT NULL,
          sha256 TEXT,
          status TEXT NOT NULL,
          aufgabe TEXT,
          dokument INTEGER,
          versuche INTEGER NOT NULL DEFAULT 0,
          naechster INTEGER NOT NULL DEFAULT 0,
          meldung TEXT,
          erstellt INTEGER NOT NULL,
          UNIQUE (konto, pfad, groesse, mtime)
        );
        CREATE INDEX eintrag_offen ON eintrag (konto, status, naechster);
        PRAGMA user_version = 1;
      ''');
    }
  }

  void schliessen() => _db.close();

  // --- Ordner ---------------------------------------------------------

  OrdnerKonf _ordner(Row r) => OrdnerKonf(
        id: r['id'] as int,
        pfad: r['pfad'] as String,
        tags: OrdnerKonf.tagsAus(r['tags'] as String),
        korrespondent: r['korrespondent'] as int?,
        aktion: AktionDanach.values.firstWhere((a) => a.name == r['aktion'], orElse: () => AktionDanach.liegenLassen),
        netzlaufwerk: (r['netz'] as int) == 1,
        aktiv: (r['aktiv'] as int) == 1,
      );

  List<OrdnerKonf> ordner(String konto) => [for (final r in _db.select('SELECT * FROM ordner WHERE konto = ? ORDER BY pfad', [konto])) _ordner(r)];

  /// Legt an (id 0) oder aktualisiert; liefert die id.
  int ordnerSpeichern(String konto, OrdnerKonf o) {
    if (o.id == 0) {
      _db.execute('INSERT INTO ordner (konto, pfad, tags, korrespondent, aktion, netz, aktiv) VALUES (?,?,?,?,?,?,?)',
          [konto, o.pfad, o.tagsJson, o.korrespondent, o.aktion.name, o.netzlaufwerk ? 1 : 0, o.aktiv ? 1 : 0]);
      return _db.lastInsertRowId;
    }
    _db.execute('UPDATE ordner SET pfad=?, tags=?, korrespondent=?, aktion=?, netz=?, aktiv=? WHERE id=? AND konto=?',
        [o.pfad, o.tagsJson, o.korrespondent, o.aktion.name, o.netzlaufwerk ? 1 : 0, o.aktiv ? 1 : 0, o.id, konto]);
    return o.id;
  }

  void ordnerLoeschen(String konto, int id) {
    _db.execute('DELETE FROM eintrag WHERE konto=? AND ordner_id=? AND status IN (?,?)', [konto, id, EintragStatus.bereit.name, EintragStatus.hochgeladen.name]);
    _db.execute('DELETE FROM ordner WHERE konto=? AND id=?', [konto, id]);
  }

  // --- Einträge -------------------------------------------------------

  SyncEintrag _eintrag(Row r) => SyncEintrag(
        id: r['id'] as int,
        konto: r['konto'] as String,
        ordnerId: r['ordner_id'] as int,
        pfad: r['pfad'] as String,
        groesse: r['groesse'] as int,
        mtime: r['mtime'] as int,
        status: EintragStatus.values.firstWhere((s) => s.name == r['status']),
        sha256: r['sha256'] as String?,
        aufgabe: r['aufgabe'] as String?,
        dokument: r['dokument'] as int?,
        versuche: r['versuche'] as int,
        naechster: r['naechster'] as int,
        meldung: r['meldung'] as String?,
      );

  /// Gibt es schon einen Eintrag für genau diese Datei (Pfad, Grösse, mtime)?
  bool bekannt(String konto, String pfad, int groesse, int mtime) =>
      _db.select('SELECT 1 FROM eintrag WHERE konto=? AND pfad=? AND groesse=? AND mtime=?', [konto, pfad, groesse, mtime]).isNotEmpty;

  /// Neuer Eintrag im Status «bereit»; null, wenn die Datei schon bekannt ist.
  SyncEintrag? neu(String konto, int ordnerId, String pfad, int groesse, int mtime, int jetzt) {
    if (bekannt(konto, pfad, groesse, mtime)) return null;
    _db.execute('INSERT INTO eintrag (konto, ordner_id, pfad, groesse, mtime, status, erstellt) VALUES (?,?,?,?,?,?,?)',
        [konto, ordnerId, pfad, groesse, mtime, EintragStatus.bereit.name, jetzt]);
    return eintrag(_db.lastInsertRowId);
  }

  SyncEintrag? eintrag(int id) {
    final r = _db.select('SELECT * FROM eintrag WHERE id=?', [id]);
    return r.isEmpty ? null : _eintrag(r.first);
  }

  /// Offene Einträge, deren Zeit gekommen ist, älteste zuerst.
  List<SyncEintrag> faellige(String konto, int jetzt) => [
        for (final r in _db.select('SELECT * FROM eintrag WHERE konto=? AND status IN (?,?) AND naechster <= ? ORDER BY id',
            [konto, EintragStatus.bereit.name, EintragStatus.hochgeladen.name, jetzt]))
          _eintrag(r),
      ];

  List<SyncEintrag> alle(String konto, {int limit = 500}) => [
        for (final r in _db.select('SELECT * FROM eintrag WHERE konto=? ORDER BY id DESC LIMIT ?', [konto, limit])) _eintrag(r),
      ];

  /// Hat dieses Konto schon eine Datei mit dieser Prüfsumme erfolgreich übernommen?
  int? dokumentZuPruefsumme(String konto, String sha) {
    final r = _db.select('SELECT dokument FROM eintrag WHERE konto=? AND sha256=? AND dokument IS NOT NULL LIMIT 1', [konto, sha]);
    return r.isEmpty ? null : r.first['dokument'] as int?;
  }

  void speichern(SyncEintrag e) {
    _db.execute('UPDATE eintrag SET sha256=?, status=?, aufgabe=?, dokument=?, versuche=?, naechster=?, meldung=? WHERE id=? AND konto=?',
        [e.sha256, e.status.name, e.aufgabe, e.dokument, e.versuche, e.naechster, e.meldung, e.id, e.konto]);
  }

  void loeschen(int id) => _db.execute('DELETE FROM eintrag WHERE id=?', [id]);

  /// Scheiterte Einträge wieder in die Schlange (Knopf «Erneut versuchen»).
  int fehlerZuruecksetzen(String konto, int jetzt) {
    _db.execute('UPDATE eintrag SET status=?, versuche=0, naechster=?, meldung=NULL, aufgabe=NULL WHERE konto=? AND status=?',
        [EintragStatus.bereit.name, jetzt, konto, EintragStatus.fehler.name]);
    return _db.updatedRows;
  }

  /// Zählt je Status.
  Map<EintragStatus, int> zaehlen(String konto) {
    final m = <EintragStatus, int>{};
    for (final r in _db.select('SELECT status, COUNT(*) AS n FROM eintrag WHERE konto=? GROUP BY status', [konto])) {
      m[EintragStatus.values.firstWhere((s) => s.name == r['status'])] = r['n'] as int;
    }
    return m;
  }

  /// Alte erledigte Einträge aufräumen (Platz sparen); offene und gescheiterte bleiben.
  void aufraeumen(String konto, int vorMs) => _db.execute('DELETE FROM eintrag WHERE konto=? AND status IN (?,?) AND erstellt < ?',
      [konto, EintragStatus.fertig.name, EintragStatus.duplikat.name, vorMs]);
}
