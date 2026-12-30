import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

class ApiFehler implements Exception {
  const ApiFehler(this.status, this.meldung, {this.daten});

  final int status;
  final String meldung;
  final Object? daten;

  bool get verboten => status == 403;
  bool get nichtGefunden => status == 404;

  @override
  String toString() => meldung;
}

class NichtAngemeldet extends ApiFehler {
  const NichtAngemeldet() : super(401, 'Bitte neu anmelden.');
}

/// Das Konto wurde während der Anfrage gewechselt oder abgemeldet; nichts wird
/// wiederholt und niemand abgemeldet.
class SitzungGewechselt extends ApiFehler {
  const SitzungGewechselt() : super(401, 'Abgebrochen: Konto gewechselt oder abgemeldet.');
}

/// Kurzer Text für Menschen (Sie-Form) zu einem beliebigen Fehler.
String fehlerText(Object e) {
  if (e is ApiFehler) return e.meldung;
  if (e is TimeoutException) return 'Der Server antwortet nicht. Bitte später erneut versuchen.';
  if (e is SocketException || e is http.ClientException || e is HandshakeException) {
    return 'Keine Verbindung zum Server. Bitte Netzwerk prüfen.';
  }
  return e.toString();
}

/// Lohnt ein stiller neuer Versuch (Netz, Zeitlimit, 5xx)?
bool voruebergehend(Object e) {
  if (e is ApiFehler) return e.status >= 500 || e.status == 429 || e.status == 408;
  return e is TimeoutException || e is SocketException || e is http.ClientException || e is HandshakeException;
}
