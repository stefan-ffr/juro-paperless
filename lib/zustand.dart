import 'package:flutter/foundation.dart';

import 'anmeldung/anmeldung.dart';
import 'anmeldung/rueckweg.dart';
import 'api/api.dart';
import 'desktop/desktop_dienst.dart';
import 'konfiguration/konfiguration.dart';

enum Phase { laden, einrichten, anmelden, bereit }

/// Gesamtzustand der App: Konfiguration, Anmeldung, angemeldete Person.
class AppZustand extends ChangeNotifier {
  AppZustand({required this.anmeldung, required this.api, KonfSpeicher? konfSpeicher, this.desktop})
      : _konfSpeicher = konfSpeicher ?? KonfSpeicher();

  final Anmeldung anmeldung;
  final PaperlessApi api;
  final DesktopDienst? desktop;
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

  Future<void> starten() async {
    final (k, bestaetigt) = await _konfSpeicher.laden();
    konf = k;
    await anmeldung.konfSetzen(k);
    if (!bestaetigt || !k.vollstaendig) {
      phase = Phase.einrichten;
      notifyListeners();
      return;
    }
    if (await anmeldung.wiederherstellen()) {
      await _profilLaden();
    } else {
      phase = Phase.anmelden;
      notifyListeners();
    }
  }

  Future<void> _profilLaden() async {
    try {
      profil = await api.profil();
      fehler = null;
      await stammdatenLaden();
      phase = Phase.bereit;
    } on NichtAngemeldet {
      phase = Phase.anmelden;
    } catch (e) {
      // Offline beim Start: Anmeldung bleibt, die Oberfläche zeigt den Fehler.
      fehler = fehlerText(e);
      phase = Phase.bereit;
    }
    notifyListeners();
  }

  /// Tags, Korrespondenten, Typen; Fehler (Netz) lassen die alten Werte stehen.
  Future<void> stammdatenLaden() async {
    try {
      stammdaten = await api.stammdaten();
      notifyListeners();
    } on NichtAngemeldet {
      rethrow;
    } catch (_) {}
  }

  /// Konfiguration übernehmen (Erststart oder Einstellungen).
  Future<void> konfBestaetigen(ServerKonf k) async {
    await _konfSpeicher.speichern(k);
    konf = k;
    await anmeldung.konfSetzen(k);
    profil = null;
    verboten.clear();
    phase = anmeldung.angemeldet ? Phase.bereit : Phase.anmelden;
    notifyListeners();
    if (anmeldung.angemeldet) await _profilLaden();
  }

  Future<void> anmelden() async {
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
    await anmeldung.abmelden();
    profil = null;
    verboten.clear();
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
