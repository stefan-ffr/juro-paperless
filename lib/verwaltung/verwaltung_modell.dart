import 'package:flutter/foundation.dart';

import '../api/api.dart';

/// Eine verwaltbare Ressource von Paperless. Ob und was angezeigt wird, hängt
/// von den Rechten des Kontos ab (Admins haben dort kein Staff-Flag).
class Ressource {
  const Ressource(this.id, this.titel, this.pfad, this.modell, this.nameFeld, {this.anlegen = true, this.umbenennen = true, this.schalter});

  final String id;
  final String titel;

  /// API-Pfad, z. B. `tags/`.
  final String pfad;

  /// Django-Modellname für die Rechte (`view_<modell>` …).
  final String modell;
  final String nameFeld;
  final bool anlegen;
  final bool umbenennen;

  /// Boolesches Feld, das sich schalten lässt (Workflows: `enabled`).
  final String? schalter;
}

/// Neue Benutzer werden bewusst nicht angelegt: Anmeldung läuft über authentik,
/// es soll keine zusätzlichen Passwörter geben. Workflows werden gelistet,
/// geschaltet und gelöscht, ihr Aufbau bleibt der Weboberfläche vorbehalten.
const List<Ressource> ressourcen = [
  Ressource('tags', 'Tags', 'tags/', 'tag', 'name'),
  Ressource('korrespondenten', 'Korrespondenten', 'correspondents/', 'correspondent', 'name'),
  Ressource('typen', 'Dokumenttypen', 'document_types/', 'documenttype', 'name'),
  Ressource('benutzer', 'Benutzer', 'users/', 'user', 'username', anlegen: false, umbenennen: false),
  Ressource('gruppen', 'Gruppen', 'groups/', 'group', 'name'),
  Ressource('workflows', 'Workflows', 'workflows/', 'workflow', 'name', anlegen: false, umbenennen: false, schalter: 'enabled'),
];

/// Liste und Änderungen einer Ressource. Antworten einer anderen Sitzung
/// (Abmelden, Kontowechsel) werden verworfen.
class VerwaltungsModell extends ChangeNotifier {
  VerwaltungsModell({required this.api, required this.ressource, this.beiVerboten}) : _sitzung = api.anmeldung.sitzung;

  final PaperlessApi api;
  final Ressource ressource;
  final void Function(String modell)? beiVerboten;
  final int _sitzung;
  bool _verworfen = false;

  List<Map<String, dynamic>> eintraege = const [];
  bool laedt = false;
  String? fehler;

  bool get _veraltet => _verworfen || _sitzung != api.anmeldung.sitzung;

  @override
  void dispose() {
    _verworfen = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_verworfen) super.notifyListeners();
  }

  String anzeige(Map<String, dynamic> e) {
    final name = '${e[ressource.nameFeld] ?? ''}';
    if (ressource.id != 'benutzer') return name;
    final voll = '${e['first_name'] ?? ''} ${e['last_name'] ?? ''}'.trim();
    return voll.isEmpty ? name : '$name ($voll)';
  }

  Future<void> laden() async {
    laedt = true;
    fehler = null;
    notifyListeners();
    try {
      final r = await api.alle(ressource.pfad);
      if (_veraltet) return;
      eintraege = r;
    } on ApiFehler catch (e) {
      if (_veraltet) return;
      if (e.verboten) {
        beiVerboten?.call(ressource.modell);
      } else {
        fehler = e.meldung;
      }
    } catch (e) {
      if (_veraltet) return;
      fehler = '$e';
    }
    laedt = false;
    notifyListeners();
  }

  /// Führt eine Änderung aus und lädt neu; liefert eine Fehlermeldung oder null.
  Future<String?> _aendern(Future<void> Function() tun) async {
    try {
      await tun();
    } on ApiFehler catch (e) {
      if (e.verboten) beiVerboten?.call(ressource.modell);
      return e.meldung;
    } catch (e) {
      return '$e';
    }
    if (_veraltet) return null;
    await laden();
    return null;
  }

  Future<String?> anlegen(String name) => _aendern(() => api.post(ressource.pfad, {ressource.nameFeld: name}));
  Future<String?> umbenennen(int id, String name) => _aendern(() => api.patch('${ressource.pfad}$id/', {ressource.nameFeld: name}));
  Future<String?> loeschen(int id) => _aendern(() => api.loeschen('${ressource.pfad}$id/'));
  Future<String?> schalten(int id, bool an) => _aendern(() => api.patch('${ressource.pfad}$id/', {ressource.schalter!: an}));
}
