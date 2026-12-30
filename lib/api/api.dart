import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../anmeldung/anmeldung.dart';
import 'fehler.dart';
import 'modelle.dart';

export 'fehler.dart';
export 'modelle.dart';

/// Client für die REST-API von Paperless-ngx.
///
/// Sendet «Authorization: Token …». Bei 401 holt [Anmeldung.neuHolen] still
/// einen neuen Token und wiederholt die Anfrage genau einmal.
class PaperlessApi {
  PaperlessApi({required this.anmeldung, http.Client? client}) : _client = client ?? http.Client();

  /// Paperless-ngx wählt das Antwortformat über den Versionskopf.
  static const apiVersion = '9';

  final Anmeldung anmeldung;
  final http.Client _client;

  Uri url(String pfad, [Map<String, dynamic>? query]) {
    final s = anmeldung.konf.serverUri;
    if (s == null) throw const ApiFehler(0, 'Die Serveradresse ist nicht eingestellt.');
    final p = pfad.startsWith('/') ? pfad : '/api/$pfad';
    return s.replace(path: p, queryParameters: query == null || query.isEmpty ? null : {for (final e in query.entries) e.key: '${e.value}'});
  }

  Map<String, String> _koepfe(String? token, {bool json = false}) => {
        'Accept': 'application/json; version=$apiVersion',
        if (token != null) 'Authorization': 'Token $token',
        if (json) 'Content-Type': 'application/json',
      };

  /// Sendet [bauen]; bei 401 einmal mit neuem Token.
  Future<http.StreamedResponse> senden(http.BaseRequest Function(String token) bauen) async {
    var t = anmeldung.token;
    if (t == null) throw const NichtAngemeldet();
    var r = await _client.send(bauen(t)).timeout(const Duration(seconds: 60));
    if (r.statusCode == 401) {
      await r.stream.drain<void>();
      t = await anmeldung.neuHolen();
      if (t == null) throw const NichtAngemeldet();
      r = await _client.send(bauen(t)).timeout(const Duration(seconds: 60));
      if (r.statusCode == 401) {
        await r.stream.drain<void>();
        await anmeldung.abmelden();
        throw const NichtAngemeldet();
      }
    }
    return r;
  }

  Future<http.Response> _anfrage(String methode, String pfad, {Map<String, dynamic>? query, Object? body}) async {
    final r = await senden((t) {
      final a = http.Request(methode, url(pfad, query));
      a.headers.addAll(_koepfe(t, json: body != null));
      if (body != null) a.body = jsonEncode(body);
      return a;
    });
    final antwort = await http.Response.fromStream(r);
    if (antwort.statusCode >= 400) throw ApiFehler(antwort.statusCode, _meldung(antwort), daten: _json(antwort));
    return antwort;
  }

  static Object? _json(http.Response a) {
    if (a.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(a.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  static String _meldung(http.Response a) {
    final j = _json(a);
    if (j is Map) {
      final d = j['detail'];
      if (d is String && d.isNotEmpty) return d;
      // Feldfehler: {"title": ["…"]}
      final teile = <String>[];
      for (final e in j.entries) {
        final v = e.value;
        teile.add('${e.key}: ${v is List ? v.join(' ') : v}');
      }
      if (teile.isNotEmpty) return teile.join('; ');
    }
    return switch (a.statusCode) {
      403 => 'Dafür fehlt dem Konto das Recht.',
      404 => 'Nicht gefunden.',
      _ => 'Der Server meldet einen Fehler (HTTP ${a.statusCode}).',
    };
  }

  Future<dynamic> get(String pfad, {Map<String, dynamic>? query}) async => _json(await _anfrage('GET', pfad, query: query));
  Future<dynamic> post(String pfad, Object body) async => _json(await _anfrage('POST', pfad, body: body));
  Future<dynamic> patch(String pfad, Object body) async => _json(await _anfrage('PATCH', pfad, body: body));
  Future<void> loeschen(String pfad) async => _anfrage('DELETE', pfad);

  /// Seiten einer Liste (`results`, `next`) bis zu [max] Einträgen.
  Future<List<Map<String, dynamic>>> alle(String pfad, {Map<String, dynamic>? query, int max = 5000}) async {
    final aus = <Map<String, dynamic>>[];
    var seite = 1;
    while (aus.length < max) {
      final j = await get(pfad, query: {...?query, 'page': seite, 'page_size': 100}) as Map<String, dynamic>;
      aus.addAll((j['results'] as List).cast<Map<String, dynamic>>());
      if (j['next'] == null) break;
      seite++;
    }
    return aus;
  }

  /// Angemeldete Person samt Rechten (`/api/ui_settings/`).
  Future<Profil> profil() async => Profil.ausJson(await get('ui_settings/') as Map<String, dynamic>);

  /// Eine Seite der Dokumentliste.
  Future<DokumentSeite> dokumente(DokumentFilter f, {int seite = 1, int proSeite = 25}) async {
    final j = await get('documents/', query: {...f.zuQuery(), 'page': seite, 'page_size': proSeite, 'truncate_content': 'true'}) as Map<String, dynamic>;
    return DokumentSeite((j['count'] as num).toInt(), [for (final d in (j['results'] as List)) Dokument.ausJson(d as Map<String, dynamic>)]);
  }

  Future<Dokument> dokument(int id) async => Dokument.ausJson(await get('documents/$id/') as Map<String, dynamic>);

  /// Tags, Korrespondenten und Typen laden; fehlt ein Recht (403), bleibt die
  /// jeweilige Liste leer.
  Future<Stammdaten> stammdaten() async {
    Future<Map<int, Eintrag>> lade(String pfad) async {
      try {
        return {for (final e in await alle(pfad, max: 5000)) (e['id'] as num).toInt(): Eintrag.ausJson(e)};
      } on ApiFehler catch (e) {
        if (e.verboten) return {};
        rethrow;
      }
    }

    final r = await Future.wait([lade('tags/'), lade('correspondents/'), lade('document_types/')]);
    return Stammdaten(tags: r[0], korrespondenten: r[1], typen: r[2]);
  }

  /// Kopfzeilen für Bilder und PDFs (die Server verlangen den Token).
  Map<String, String> bildKoepfe() => {'Authorization': 'Token ${anmeldung.token}'};

  Uri vorlageUrl(int id) => url('documents/$id/thumb/');
  Uri downloadUrl(int id, {bool original = false}) => url('documents/$id/download/', original ? {'original': 'true'} : null);

  /// Vorschau-PDF im Speicher laden. Bewusst nicht per URL an den Viewer
  /// (pdfrx würde sie auf der Platte zwischenspeichern und nach dem Abmelden
  /// liegen lassen).
  Future<Uint8List> vorschau(int id) async {
    final r = await senden((t) => http.Request('GET', url('documents/$id/preview/'))..headers.addAll(_koepfe(t)));
    final a = await http.Response.fromStream(r);
    if (a.statusCode >= 400) throw ApiFehler(a.statusCode, _meldung(a));
    return a.bodyBytes;
  }

  /// Datei laden; liefert Bytes und den vom Server genannten Dateinamen.
  Future<({List<int> bytes, String? name})> herunterladen(int id, {bool original = false}) async {
    final r = await senden((t) => http.Request('GET', downloadUrl(id, original: original))..headers.addAll(_koepfe(t)));
    final a = await http.Response.fromStream(r);
    if (a.statusCode >= 400) throw ApiFehler(a.statusCode, _meldung(a));
    return (bytes: a.bodyBytes, name: dateinameAusKopf(a.headers['content-disposition']));
  }

  static String? dateinameAusKopf(String? kopf) {
    if (kopf == null) return null;
    final utf = RegExp(r"filename\*=UTF-8''([^;]+)", caseSensitive: false).firstMatch(kopf);
    if (utf != null) return Uri.decodeComponent(utf.group(1)!);
    final m = RegExp(r'filename="?([^";]+)"?', caseSensitive: false).firstMatch(kopf);
    return m?.group(1);
  }

  /// Server-Version aus dem Antwortkopf `x-version` (nur Anzeige).
  Future<String?> serverVersion() async {
    final r = await senden((t) => http.Request('GET', url('documents/', {'page_size': 1}))..headers.addAll(_koepfe(t)));
    await r.stream.drain<void>();
    return r.headers['x-version'];
  }
}

/// Wer ist angemeldet, und was darf das Konto?
class Profil {
  const Profil({required this.id, required this.name, required this.superuser, required this.rechte});

  factory Profil.ausJson(Map<String, dynamic> j) {
    final u = (j['user'] as Map?)?.cast<String, dynamic>() ?? const {};
    final vorname = '${u['first_name'] ?? ''}'.trim();
    final nachname = '${u['last_name'] ?? ''}'.trim();
    final voll = '$vorname $nachname'.trim();
    return Profil(
      id: (u['id'] as num?)?.toInt() ?? 0,
      name: voll.isNotEmpty ? voll : '${u['username'] ?? ''}',
      superuser: u['is_superuser'] == true,
      // Je nach Version «view_document» oder «documents.view_document».
      rechte: {for (final p in (j['permissions'] as List? ?? const [])) '$p'.split('.').last},
    );
  }

  final int id;
  final String name;
  final bool superuser;

  /// Django-Rechte der Form `view_document`, `add_tag` …
  final Set<String> rechte;

  bool darf(String aktion, String modell) => superuser || rechte.contains('${aktion}_$modell');
}
