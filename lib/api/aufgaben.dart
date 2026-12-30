import 'api.dart';

/// Wartet, bis Paperless einen Upload verarbeitet hat.
///
/// Fragt `/api/tasks/?task_id=` im Abstand [pause] ab, bis die Aufgabe
/// erfolgreich war oder scheiterte. Netzfehler und 5xx zählen als ein
/// vergebener Versuch, ohne abzubrechen; nach [versuche] Abfragen gibt es
/// ein [TimeoutException]-ähnliches [ApiFehler] (Status 408).
Future<Aufgabe> aufgabeAbwarten(
  PaperlessApi api,
  String id, {
  Duration pause = const Duration(seconds: 2),
  int versuche = 150,
  bool Function()? abbrechen,
}) async {
  for (var n = 0; n < versuche; n++) {
    if (abbrechen?.call() ?? false) throw const ApiFehler(401, 'Abgebrochen: Konto gewechselt oder abgemeldet.');
    try {
      final a = await api.aufgabe(id);
      if (a != null && a.fertig) return a;
    } catch (e) {
      if (!voruebergehend(e)) rethrow;
    }
    await Future<void>.delayed(pause);
  }
  throw const ApiFehler(408, 'Paperless hat das Dokument noch nicht fertig verarbeitet.');
}
