import 'dart:async';

import 'package:flutter/foundation.dart';

import 'anmeldung/anmeldung.dart';
import 'anmeldung/rueckweg.dart';
import 'api/api.dart';
import 'desktop/desktop_dienst.dart';
import 'sync/ordner_sync.dart';
import 'konfiguration/konfiguration.dart';
import 'protokoll.dart';

enum Phase { laden, einrichten, anmelden, bereit, startfehler }

/// Gesamtzustand der App: Konfiguration, Anmeldung, angemeldete Person.
class AppZustand extends ChangeNotifier {
  AppZustand({required this.anmeldung, required this.api, KonfSpeicher? konfSpeicher, this.desktop, this.syncBauer})
      : _konfSpeicher = konfSpeicher ?? KonfSpeicher() {
    anmeldung.addListener(_anmeldungGeaendert);
  }

  /// true, solange die App selbst abmeldet oder die Konfiguration wechselt.
  bool _still = false;

  /// Abmeldung von aussen (Token abgelaufen, Refresh gescheitert, Server
  /// lehnt ab): sichtbar zur Anmeldung zurück.
  void _anmeldungGeaendert() {
    if (_still || phase != Phase.bereit || anmeldung.angemeldet) return;
    _kontoVergessen();
    fehler = 'Die Anmeldung ist abgelaufen. Bitte melden Sie sich erneut an.';
    phase = Phase.anmelden;
    notifyListeners();
  }

  @override
  void dispose() {
    _syncStoppen();
    anmeldung.removeListener(_anmeldungGeaendert);
    super.dispose();
  }

  final Anmeldung anmeldung;
  final PaperlessApi api;
  final DesktopDienst? desktop;

  /// Baut die Ordner-Synchronisation für das angemeldete Konto (nur Desktop).
  final OrdnerSync Function(String konto)? syncBauer;

  /// Läuft nur, solange die Sitzung gilt; gehört zu genau einem Konto.
  OrdnerSync? sync;

  /// Seite, die das Gerüst öffnen soll (z. B. aus dem Tray).
  final oeffneSeite = ValueNotifier<String?>(null);
  final KonfSpeicher _konfSpeicher;

  Phase phase = Phase.laden;
  Profil? profil;
  Stammdaten stammdaten = const Stammdaten();
  String? fehler;
  bool beschaeftigt = false;

  /// Vorgabe aus dem Asset, bis der Nutzer sie bestätigt (Erststart-Dialog).
  ServerKonf konf = const ServerKonf(server: '', issuer: '');

  /// Bereiche, bei denen der Server 403 meldete: Menüpunkt wird ausgeblendet.
  final Set<String> verboten = {};

  /// Alles, was zum bisherigen Konto gehört, verwerfen.
  void _kontoVergessen() {
    _syncStoppen();
    profil = null;
    stammdaten = const Stammdaten();
    verboten.clear();
  }

  void _syncStoppen() {
    final alt = sync;
    sync = null;
    if (alt != null) {
      alt.removeListener(_syncGeaendert);
      alt.dispose();
    }
    desktop?.statusSetzen(null);
  }

  void _syncGeaendert() {
    desktop?.statusSetzen(sync?.statusText);
    notifyListeners();
  }

  void _syncStarten(Profil p) {
    final bauer = syncBauer;
    if (bauer == null || sync != null) return;
    // Konto = Server + Benutzer: Warteschlange und Ordner sind daran gebunden.
    final s = sync = bauer('${anmeldung.konf.server}|${p.id}');
    s.addListener(_syncGeaendert);
    unawaited(s.starten());
    _syncGeaendert();
  }

  /// Hinweis, wenn der Schlüsselbund nicht nutzbar ist.
  String? get speicherWarnung => anmeldung.speicherWarnung;

  /// Text des Startfehlers (Phase [Phase.startfehler]).
  String? startFehler;

  /// Jeder Startschritt hat ein Zeitlimit; bei Fehlern erscheint ein Fehlerbildschirm
  /// mit «Erneut versuchen» statt eines endlosen Spinners.
  Future<void> starten() async {
    phase = Phase.laden;
    startFehler = null;
    notifyListeners();
    try {
      await _starten();
    } catch (e) {
      Protokoll.fehler('Start fehlgeschlagen', e);
      startFehler = e is TimeoutException ? 'Der Start hat zu lange gedauert (${e.message ?? 'Zeitlimit'}).' : fehlerText(e);
      phase = Phase.startfehler;
      notifyListeners();
    }
  }

  Future<void> _starten() async {
    final (k, bestaetigt) = await Protokoll.schritt('Konfiguration laden', _konfSpeicher.laden, limit: const Duration(seconds: 10));
    konf = k;
    await Protokoll.schritt('Konfiguration setzen', () => anmeldung.konfSetzen(k), limit: const Duration(seconds: 15));
    if (!bestaetigt || !k.vollstaendig) {
      phase = Phase.einrichten;
      notifyListeners();
      return;
    }
    if (await Protokoll.schritt('Anmeldung wiederherstellen (Schlüsselspeicher)', anmeldung.wiederherstellen, limit: const Duration(seconds: 15))) {
      await _profilLaden();
    } else {
      phase = Phase.anmelden;
      notifyListeners();
    }
  }

  Future<void> _profilLaden() async {
    final sitzung = anmeldung.sitzung;
    try {
      final p = await Protokoll.schritt('Profil laden', api.profil, limit: const Duration(seconds: 20));
      if (sitzung != anmeldung.sitzung) return;
      profil = p;
      fehler = null;
      await stammdatenLaden();
      if (sitzung != anmeldung.sitzung) return;
      _syncStarten(p);
      phase = Phase.bereit;
    } on NichtAngemeldet {
      if (sitzung != anmeldung.sitzung) return;
      _kontoVergessen();
      phase = Phase.anmelden;
    } catch (e) {
      if (sitzung != anmeldung.sitzung) return;
      // Offline beim Start: Anmeldung bleibt, die Oberfläche zeigt den Fehler.
      fehler = fehlerText(e);
      phase = Phase.bereit;
    }
    notifyListeners();
  }

  /// Tags, Korrespondenten, Typen; Fehler (Netz) lassen die alten Werte stehen.
  Future<void> stammdatenLaden() async {
    final sitzung = anmeldung.sitzung;
    try {
      final sd = await api.stammdaten();
      // Antwort einer früheren Sitzung (abgemeldet, Konto gewechselt): weg damit.
      if (sitzung != anmeldung.sitzung) return;
      stammdaten = sd;
      notifyListeners();
    } on NichtAngemeldet {
      rethrow;
    } catch (_) {}
  }

  /// Konfiguration übernehmen (Erststart oder Einstellungen).
  Future<void> konfBestaetigen(ServerKonf k) async {
    await _konfSpeicher.speichern(k);
    konf = k;
    _still = true;
    try {
      await anmeldung.konfSetzen(k);
    } finally {
      _still = false;
    }
    _kontoVergessen();
    phase = anmeldung.angemeldet ? Phase.bereit : Phase.anmelden;
    notifyListeners();
    if (anmeldung.angemeldet) await _profilLaden();
  }

  Future<void> anmelden() async {
    _kontoVergessen();
    beschaeftigt = true;
    fehler = null;
    notifyListeners();
    try {
      await anmeldung.anmelden();
      await _profilLaden();
    } on AnmeldungAbgebrochen catch (e) {
      fehler = e.grund;
    } catch (e) {
      fehler = e is AnmeldungFehler ? e.meldung : fehlerText(e);
    } finally {
      beschaeftigt = false;
      notifyListeners();
    }
  }

  void phaseEinrichten() {
    phase = Phase.einrichten;
    notifyListeners();
  }

  Future<void> abmelden() async {
    _still = true;
    String? unvollstaendig;
    try {
      await anmeldung.abmelden();
    } on AnmeldungFehler catch (e) {
      // Zustand im Speicher ist bereits weg; nur das Löschen auf der Platte/im Schlüsselbund ging schief.
      unvollstaendig = e.meldung;
    } finally {
      _still = false;
    }
    fehler = unvollstaendig;
    _kontoVergessen();
    phase = Phase.anmelden;
    notifyListeners();
  }

  /// Darf das Konto das? Superuser alles, sonst nach `/api/ui_settings/` und
  /// nach bisherigen 403-Antworten.
  bool darf(String aktion, String modell) => (profil?.darf(aktion, modell) ?? false) && !verboten.contains(modell);

  void alsVerbotenMerken(String bereich) {
    if (verboten.add(bereich)) notifyListeners();
  }
}
