import 'package:flutter/foundation.dart';

import '../api/api.dart';

/// Zustand der Dokumentliste: Filter, Seite, Ergebnis.
class DokumenteModell extends ChangeNotifier {
  DokumenteModell({required this.api, this.proSeite = 25, this.beiVerboten}) : _sitzung = api.anmeldung.sitzung;

  final PaperlessApi api;
  final int proSeite;

  /// Der Server verweigert die Liste (403): Menüpunkt ausblenden.
  final VoidCallback? beiVerboten;

  /// Sitzung, zu der die Liste gehört; Antworten einer anderen werden verworfen.
  final int _sitzung;
  bool _verworfen = false;

  @override
  void dispose() {
    _verworfen = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_verworfen) super.notifyListeners();
  }

  bool get _veraltet => _verworfen || _sitzung != api.anmeldung.sitzung;

  DokumentFilter filter = const DokumentFilter();
  int seite = 1;
  int gesamt = 0;
  List<Dokument> dokumente = const [];
  bool laedt = false;
  String? fehler;
  bool tabelle = false;

  /// Zählt Anfragen: Eine veraltete Antwort (schneller getippt) wird verworfen.
  int _lauf = 0;

  int get seitenZahl => gesamt == 0 ? 1 : (gesamt + proSeite - 1) ~/ proSeite;

  Future<void> laden() async {
    final lauf = ++_lauf;
    laedt = true;
    fehler = null;
    notifyListeners();
    try {
      final r = await api.dokumente(filter, seite: seite, proSeite: proSeite);
      if (lauf != _lauf || _veraltet) return;
      gesamt = r.gesamt;
      dokumente = r.dokumente;
    } on ApiFehler catch (e) {
      if (lauf != _lauf || _veraltet) return;
      // Hinter der letzten Seite meldet der Server 404.
      if (e.nichtGefunden && seite > 1) {
        seite = 1;
        return laden();
      }
      if (e.verboten) beiVerboten?.call();
      fehler = e.meldung;
    } catch (e) {
      if (lauf != _lauf || _veraltet) return;
      fehler = fehlerText(e);
    }
    laedt = false;
    notifyListeners();
  }

  Future<void> filterSetzen(DokumentFilter f) {
    filter = f;
    seite = 1;
    return laden();
  }

  Future<void> seiteSetzen(int s) {
    seite = s.clamp(1, seitenZahl);
    return laden();
  }

  void ansichtWechseln() {
    tabelle = !tabelle;
    notifyListeners();
  }
}
