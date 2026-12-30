import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../api/api.dart';
import 'dateien.dart';
import 'modelle.dart';
import 'regeln.dart';
import 'speicher.dart';

class SyncMeldung {
  SyncMeldung(this.text, {this.fehler = false, DateTime? zeit}) : zeit = zeit ?? DateTime.now();
  final String text;
  final bool fehler;
  final DateTime zeit;
}

/// Ordner-Synchronisation: erkennt neue Dateien, lädt sie nach Paperless und
/// führt danach die eingestellte Aktion aus.
///
/// Ablauf je Datei: beobachtet (Grösse und mtime zweimal gleich) → bereit →
/// Prüfsumme, Duplikatprüfung, Upload → hochgeladen → Aufgabe SUCCESS mit
/// `related_document` → Aktion danach → fertig. Fehler: Wiederholung mit
/// Backoff (30 s … 1 h); endgültige Ablehnungen durch den Server werden zu
/// «fehler» und warten auf «Erneut versuchen».
///
/// Die Engine gehört zu genau einer Sitzung/einem [konto]: Wechselt die
/// Sitzung, hält sie an und lädt nichts mehr hoch.
class OrdnerSync extends ChangeNotifier {
  OrdnerSync({
    required this.api,
    required this.speicher,
    required this.konto,
    Dateien? dateien,
    Papierkorb? papierkorb,
    DateTime Function()? jetzt,
    this.scanIntervall = const Duration(minutes: 5),
    this.stabilIntervall = const Duration(seconds: 5),
    this.arbeitsIntervall = const Duration(seconds: 5),
    this.netzPollen = const Duration(seconds: 30),
    this.aufgabePause = const Duration(seconds: 5),
    this.beiMeldung,
  })  : dateien = dateien ?? SystemDateien(),
        papierkorb = papierkorb ?? SystemPapierkorb(),
        _jetzt = jetzt ?? DateTime.now,
        _sitzung = api.anmeldung.sitzung;

  final PaperlessApi api;
  final SyncSpeicher speicher;

  /// «Server|Benutzer-ID»; Ordner und Warteschlange sind daran gebunden.
  final String konto;
  final Dateien dateien;
  final Papierkorb papierkorb;
  final DateTime Function() _jetzt;
  final Duration scanIntervall;
  final Duration stabilIntervall;
  final Duration arbeitsIntervall;
  final Duration netzPollen;
  final Duration aufgabePause;
  final void Function(SyncMeldung)? beiMeldung;

  final int _sitzung;
  final _stabil = StabilitaetsPruefer();
  final List<SyncMeldung> meldungen = [];
  final Map<int, StreamSubscription<WatchEvent>> _watcher = {};
  final Set<int> _ordnerMitFehler = {};
  Timer? _scanTimer;
  Timer? _stabilTimer;
  Timer? _arbeitTimer;
  Future<void>? _verarbeitung;
  Future<void>? _scan;
  bool _gestoppt = false;

  /// Läuft die Engine noch für die Sitzung, mit der sie gestartet wurde?
  bool get _gueltig => !_gestoppt && _sitzung == api.anmeldung.sitzung;

  int get _ms => _jetzt().millisecondsSinceEpoch;

  List<OrdnerKonf> get ordner => speicher.ordner(konto);

  /// Beobachtete, noch nicht stabile Dateien.
  int get beobachtet => _stabil.offen.length;

  Map<EintragStatus, int> get zahlen => speicher.zaehlen(konto);

  /// Kurzer Status für Tray und Kopfzeile.
  String get statusText {
    final z = zahlen;
    final wartend = (z[EintragStatus.bereit] ?? 0) + (z[EintragStatus.hochgeladen] ?? 0) + beobachtet;
    final fehler = z[EintragStatus.fehler] ?? 0;
    final teile = <String>[if (wartend > 0) '$wartend in Arbeit', if (fehler > 0) '$fehler mit Fehler'];
    return teile.isEmpty ? 'Alles übertragen' : teile.join(', ');
  }

  // --- Start/Stopp ------------------------------------------------------

  Future<void> starten() async {
    if (_gestoppt) return;
    // Zuerst die Takte: Auch wenn ein Dateisystem-Watcher hängt (Netzlaufwerk),
    // läuft die Synchronisation über den vollen Scan weiter.
    _scanTimer = Timer.periodic(scanIntervall, (_) => scannen());
    _stabilTimer = Timer.periodic(stabilIntervall, (_) => _stabilNachpruefen());
    _arbeitTimer = Timer.periodic(arbeitsIntervall, (_) => verarbeiten());
    unawaited(scannen());
    await ordnerWatcherNeu();
  }

  Future<void> stoppen() async {
    _gestoppt = true;
    _scanTimer?.cancel();
    _stabilTimer?.cancel();
    _arbeitTimer?.cancel();
    final alte = _watcher.values.toList();
    _watcher.clear();
    for (final w in alte) {
      await w.cancel();
    }
  }

  @override
  void dispose() {
    unawaited(stoppen());
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_gestoppt) super.notifyListeners();
  }

  void _melde(String text, {bool fehler = false}) {
    final m = SyncMeldung(text, fehler: fehler, zeit: _jetzt());
    meldungen.insert(0, m);
    if (meldungen.length > 200) meldungen.removeLast();
    beiMeldung?.call(m);
  }

  // --- Ordner ---------------------------------------------------------

  Future<int> ordnerSpeichern(OrdnerKonf o) async {
    final id = speicher.ordnerSpeichern(konto, o);
    await ordnerWatcherNeu();
    notifyListeners();
    unawaited(scannen());
    return id;
  }

  Future<void> ordnerEntfernen(int id) async {
    speicher.ordnerLoeschen(konto, id);
    await ordnerWatcherNeu();
    notifyListeners();
  }

  /// Dateisystem-Ereignisse je aktivem Ordner (Netzlaufwerke: Abfrage im Takt).
  Future<void> ordnerWatcherNeu() async {
    final alte = _watcher.values.toList();
    _watcher.clear();
    for (final w in alte) {
      await w.cancel();
    }
    for (final o in ordner.where((o) => o.aktiv)) {
      try {
        final w = o.netzlaufwerk ? PollingDirectoryWatcher(o.pfad, pollingDelay: netzPollen) : DirectoryWatcher(o.pfad);
        _watcher[o.id] = w.events.listen(
          (e) {
            if (e.type == ChangeType.REMOVE) {
              _stabil.vergessen(e.path);
              return;
            }
            unawaited(_beobachte(o, e.path));
          },
          onError: (_) {},
        );
      } catch (_) {
        // Ordner (noch) nicht erreichbar: der volle Scan holt es nach.
      }
    }
  }

  // --- Erkennung ------------------------------------------------------

  /// Voller Durchlauf über alle aktiven Ordner.
  ///
  /// Läuft schon ein Durchlauf, wartet der Aufruf darauf und macht dann einen
  /// eigenen; so sieht jeder Aufrufer einen vollständigen Durchlauf nach seinem
  /// Aufruf.
  Future<void> scannen() async {
    while (_scan != null) {
      await _scan;
    }
    if (!_gueltig) return;
    final f = _scan = _scannenIntern();
    try {
      await f;
    } finally {
      _scan = null;
    }
  }

  Future<void> _scannenIntern() async {
    {
      for (final o in ordner.where((o) => o.aktiv)) {
        if (!_gueltig) return;
        try {
          final dateiListe = await dateien.liste(o.pfad);
          _ordnerMitFehler.remove(o.id);
          for (final pfad in dateiListe) {
            if (!_gueltig) return;
            await _beobachte(o, pfad);
          }
        } catch (e) {
          // Netzlaufwerk oder Ordner nicht da: einmal melden, dann still weiter.
          if (_ordnerMitFehler.add(o.id)) _melde('Ordner nicht erreichbar: ${o.pfad}', fehler: true);
        }
      }
    }
    notifyListeners();
    unawaited(verarbeiten());
  }

  Future<void> _stabilNachpruefen() async {
    if (_stabil.leer || !_gueltig) return;
    final os = {for (final o in ordner) o.pfad: o};
    for (final pfad in _stabil.offen.toList()) {
      final o = os.values.where((o) => p.isWithin(o.pfad, pfad)).firstOrNull;
      if (o == null) {
        _stabil.vergessen(pfad);
        continue;
      }
      await _beobachte(o, pfad);
    }
    notifyListeners();
    unawaited(verarbeiten());
  }

  /// Eine Beobachtung einer Datei; bei zweimal gleich kommt sie in die Schlange.
  Future<void> _beobachte(OrdnerKonf o, String pfad) async {
    if (!_gueltig || istIgnoriert(pfad, o.pfad)) return;
    final info = await dateien.info(pfad, ordner: o.pfad);
    if (info == null) {
      _stabil.vergessen(pfad);
      return;
    }
    if (speicher.bekannt(konto, pfad, info.groesse, info.mtime)) {
      _stabil.vergessen(pfad);
      return;
    }
    // Leere Dateien sind meist noch im Entstehen.
    if (info.groesse == 0) return;
    if (_stabil.beobachte(pfad, info.groesse, info.mtime)) {
      _stabil.vergessen(pfad);
      if (!_gueltig) return;
      speicher.neu(konto, o.id, pfad, info.groesse, info.mtime, _ms);
      notifyListeners();
    }
  }

  // --- Verarbeitung -----------------------------------------------------

  /// Arbeitet fällige Einträge nacheinander ab.
  Future<void> verarbeiten() async {
    while (_verarbeitung != null) {
      await _verarbeitung;
    }
    if (!_gueltig) return;
    final f = _verarbeitung = _verarbeitenIntern();
    try {
      await f;
    } finally {
      _verarbeitung = null;
    }
  }

  Future<void> _verarbeitenIntern() async {
    for (final e in speicher.faellige(konto, _ms)) {
      if (!_gueltig) break;
      await _schritt(e);
      notifyListeners();
    }
  }

  Future<void> _schritt(SyncEintrag e) async {
    final o = ordner.where((x) => x.id == e.ordnerId).firstOrNull;
    if (o == null || !o.aktiv) return; // Ordner abgeschaltet: Eintrag wartet.
    try {
      // Datei unverändert und noch da?
      final info = await dateien.info(e.pfad, ordner: o.pfad);
      if (info == null) {
        if (e.status == EintragStatus.hochgeladen && e.aufgabe != null) {
          // Datei weg, aber Upload läuft: Ergebnis trotzdem abwarten, keine Aktion.
          return await _aufgabePruefen(e, o, dateiDa: false);
        }
        e.status = EintragStatus.fehler;
        e.meldung = 'Die Datei ist nicht mehr vorhanden.';
        speicher.speichern(e);
        return;
      }
      if (info.groesse != e.groesse || info.mtime != e.mtime) {
        // Datei wurde geändert: Eintrag verwerfen, der Scan nimmt sie neu auf.
        speicher.loeschen(e.id);
        return;
      }
      if (e.status == EintragStatus.bereit) {
        await _hochladen(e, o);
      } else {
        await _aufgabePruefen(e, o, dateiDa: true);
      }
    } catch (err) {
      await _fehlschlag(e, err);
    }
  }

  Future<void> _hochladen(SyncEintrag e, OrdnerKonf o) async {
    // Die Datei wird einmal gelesen: Kopie, SHA-256 und MD5 stammen aus demselben
    // Lesevorgang, und hochgeladen wird die Kopie.
    final kopie = await dateien.kopieren(e.pfad, ordner: o.pfad);
    if (kopie == null) {
      e.status = EintragStatus.fehler;
      e.meldung = 'Die Datei ist keine reguläre Datei im Ordner (Verknüpfung oder verschwunden).';
      speicher.speichern(e);
      return;
    }
    try {
      if (!_gueltig) return;
      if (kopie.groesse != e.groesse) {
        // Wurde nach der Beobachtung noch geschrieben: neu beobachten.
        speicher.loeschen(e.id);
        return;
      }
      e.sha256 = kopie.sha256;
      speicher.speichern(e);
      // Schon in Paperless? Erst lokal (frühere Übernahme), dann beim Server;
      // ältere Paperless-Versionen führen eine MD5-Prüfsumme.
      var vorhanden = speicher.dokumentZuPruefsumme(konto, kopie.sha256) ?? await api.dokumentMitPruefsumme(kopie.sha256);
      if (vorhanden == null && _gueltig) vorhanden = await api.dokumentMitPruefsumme(kopie.md5);
      if (!_gueltig) return;
      if (vorhanden != null) {
        e.status = EintragStatus.duplikat;
        e.dokument = vorhanden;
        e.meldung = 'Schon in Paperless vorhanden (Dokument $vorhanden).';
        speicher.speichern(e);
        // Der Inhalt ist nachweislich in Paperless: die Aktion danach ist sicher.
        await _aktion(e, o);
        _melde('${p.basename(e.pfad)}: schon in Paperless vorhanden.');
        return;
      }
      final id = await api.hochladen(kopie.pfad, dateiname: p.basename(e.pfad), tags: o.tags, korrespondent: o.korrespondent);
      if (!_gueltig) return;
      e.aufgabe = id;
      e.status = EintragStatus.hochgeladen;
      e.versuche = 0;
      e.naechster = _ms + aufgabePause.inMilliseconds;
      e.meldung = null;
      speicher.speichern(e);
    } finally {
      await kopie.verwerfen();
    }
  }

  Future<void> _aufgabePruefen(SyncEintrag e, OrdnerKonf o, {required bool dateiDa}) async {
    final a = await api.aufgabe(e.aufgabe!);
    if (!_gueltig) return;
    if (a == null || !a.fertig) {
      e.naechster = _ms + aufgabePause.inMilliseconds;
      speicher.speichern(e);
      return;
    }
    if (a.status == AufgabenStatus.erfolg) {
      if (a.dokumentId == null) {
        // Erfolg ohne Dokument-ID: nicht handeln, später nochmals nachsehen.
        await _fehlschlag(e, const ApiFehler(502, 'Paperless meldet Erfolg ohne Dokument.'), zaehlen: true);
        return;
      }
      e.dokument = a.dokumentId;
      e.status = EintragStatus.fertig;
      e.meldung = null;
      speicher.speichern(e);
      if (dateiDa) await _aktion(e, o);
      _melde('${p.basename(e.pfad)} nach Paperless übertragen.');
      return;
    }
    final text = a.meldung ?? '';
    if (text.toLowerCase().contains('duplicate')) {
      e.status = EintragStatus.duplikat;
      e.meldung = 'Schon in Paperless vorhanden.';
      speicher.speichern(e);
      _melde('${p.basename(e.pfad)}: schon in Paperless vorhanden.');
      return;
    }
    // Verarbeitung in Paperless gescheitert: neu hochladen mit Backoff.
    e.aufgabe = null;
    e.status = EintragStatus.bereit;
    await _fehlschlag(e, ApiFehler(500, text.isEmpty ? 'Paperless konnte das Dokument nicht verarbeiten.' : text), zaehlen: true);
  }

  /// Aktion danach. Nur nach bestätigtem Erfolg, nur wenn die Datei noch
  /// unverändert ist, und nie endgültig löschen.
  Future<void> _aktion(SyncEintrag e, OrdnerKonf o) async {
    if (o.aktion == AktionDanach.liegenLassen) return;
    final info = await dateien.info(e.pfad, ordner: o.pfad);
    if (info == null || info.groesse != e.groesse || info.mtime != e.mtime) return;
    try {
      switch (o.aktion) {
        case AktionDanach.erledigt:
          final rel = p.relative(e.pfad, from: o.pfad);
          await dateien.verschieben(e.pfad, p.join(o.pfad, erledigtOrdner, rel), ordner: o.pfad);
        case AktionDanach.papierkorb:
          await papierkorb.verschiebe(e.pfad);
        case AktionDanach.liegenLassen:
          break;
      }
    } catch (err) {
      e.meldung = 'Übertragen, aber die Datei konnte nicht ${o.aktion == AktionDanach.erledigt ? 'verschoben' : 'in den Papierkorb gelegt'} werden.';
      speicher.speichern(e);
      _melde('${p.basename(e.pfad)}: ${e.meldung}', fehler: true);
    }
  }

  /// Fehler: vorübergehend = Backoff, sonst endgültig. [zaehlen] zählt auch
  /// nicht-vorübergehende Fehler als Versuch mit Backoff.
  Future<void> _fehlschlag(SyncEintrag e, Object err, {bool zaehlen = false}) async {
    if (err is SitzungGewechselt || err is NichtAngemeldet) {
      // Kein Fehler der Datei; die Engine wird mit der Sitzung beendet.
      return;
    }
    final retry = zaehlen || voruebergehend(err) || err is FileSystemException;
    if (retry) {
      e.versuche++;
      e.naechster = _ms + backoffFuer(e.versuche).inMilliseconds;
      e.meldung = fehlerText(err);
      // Nach sehr vielen Versuchen aufgeben, damit nichts ewig kreist.
      if (e.versuche >= 50) e.status = EintragStatus.fehler;
    } else {
      e.status = EintragStatus.fehler;
      e.meldung = fehlerText(err);
      _melde('${p.basename(e.pfad)}: ${e.meldung}', fehler: true);
    }
    speicher.speichern(e);
  }

  /// «Erneut versuchen» für alle gescheiterten Einträge.
  void fehlerErneut() {
    speicher.fehlerZuruecksetzen(konto, _ms);
    notifyListeners();
    unawaited(verarbeiten());
  }
}
