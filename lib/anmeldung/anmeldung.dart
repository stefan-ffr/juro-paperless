import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../konfiguration/konfiguration.dart';
import 'pkce.dart';
import 'rueckweg.dart';

/// Kleiner Schlüsselspeicher, damit Tests ohne Plattform laufen.
abstract class GeheimSpeicher {
  Future<String?> lesen(String schluessel);
  Future<void> schreiben(String schluessel, String? wert);
}

class SicherSpeicher implements GeheimSpeicher {
  /// macOS: der Data-Protection-Keychain verlangt ein Entitlement mit
  /// Apple-Team-ID; die ad-hoc signierte App bekäme sonst -34018. Deshalb der
  /// Anmeldeschlüsselbund («login»), der ohne Team-ID geht.
  static const _s = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));

  @override
  Future<String?> lesen(String schluessel) => _s.read(key: schluessel);

  @override
  Future<void> schreiben(String schluessel, String? wert) => wert == null ? _s.delete(key: schluessel) : _s.write(key: schluessel, value: wert);
}

class AnmeldungFehler implements Exception {
  const AnmeldungFehler(this.meldung);
  final String meldung;

  @override
  String toString() => meldung;
}

/// Anmeldung an Paperless-ngx über authentik.
///
/// 1. OIDC mit PKCE im Browser (Loopback), Ergebnis: `id_token` und
///    Refresh-Token.
/// 2. Das `id_token` geht an die Headless-API von Paperless
///    (`/api/auth/headless/app/v1/auth/provider/token`); `meta.access_token`
///    ist der API-Token («Authorization: Token …»). Die Headless-Sitzung wird
///    sofort wieder beendet.
/// 3. Bei 401 holt [neuHolen] still über den Refresh-Token einen neuen Token.
///
/// Der API-Token und das Refresh-Token liegen nur im sicheren Speicher.
class Anmeldung extends ChangeNotifier {
  Anmeldung({
    required ServerKonf konf,
    http.Client? client,
    GeheimSpeicher? speicher,
    Rueckweg? rueckweg,
  })  : _konf = konf, // ignore: prefer_initializing_formals
        _client = client ?? http.Client(),
        _speicher = speicher ?? SicherSpeicher(),
        _rueckweg = rueckweg ?? LoopbackRueckweg();

  static const _kToken = 'paperless.api_token';
  static const _kRefresh = 'paperless.refresh_token';
  static const _kServer = 'paperless.server';

  ServerKonf _konf;
  final http.Client _client;
  final GeheimSpeicher _speicher;
  final Rueckweg _rueckweg;

  String? _token;
  String? _refresh;
  Future<String?>? _laufend;

  ServerKonf get konf => _konf;
  bool get angemeldet => _token != null;

  /// API-Token für «Authorization: Token …»; null = nicht angemeldet.
  String? get token => _token;

  /// Nach geänderter Konfiguration: gespeicherte Anmeldung gehört zum alten
  /// Server und wird verworfen.
  Future<void> konfSetzen(ServerKonf k) async {
    final wechsel = _konf.server.isNotEmpty && (k.server != _konf.server || k.issuer != _konf.issuer);
    if (wechsel) await abmelden();
    _konf = k;
    notifyListeners();
  }

  Future<bool> wiederherstellen() async {
    // Ein Token gehört zu genau einem Server; nach einem Wechsel verfällt es.
    if (await _speicher.lesen(_kServer) != _konf.server) {
      await abmelden();
      return false;
    }
    _token = await _speicher.lesen(_kToken);
    _refresh = await _speicher.lesen(_kRefresh);
    notifyListeners();
    return _token != null;
  }

  Future<void> anmelden() async {
    final ids = await _browserAnmeldung();
    await _austauschen(ids.idToken);
    _refresh = ids.refresh ?? _refresh;
    await _speicher.schreiben(_kRefresh, _refresh);
    notifyListeners();
  }

  Future<void> abmelden() async {
    _token = null;
    _refresh = null;
    await _speicher.schreiben(_kToken, null);
    await _speicher.schreiben(_kRefresh, null);
    await _speicher.schreiben(_kServer, null);
    notifyListeners();
  }

  /// Nach 401: neuen API-Token über das Refresh-Token holen. null = neu
  /// anmelden nötig. Gleichzeitige Aufrufe teilen sich einen Vorgang.
  Future<String?> neuHolen() => _laufend ??= _erneuern().whenComplete(() => _laufend = null);

  Future<String?> _erneuern() async {
    final r = _refresh;
    if (r == null) {
      await abmelden();
      return null;
    }
    final oidc = await _oidc();
    final antwort = await _client.post(oidc.token, body: {'grant_type': 'refresh_token', 'refresh_token': r, 'client_id': _konf.clientId}).timeout(const Duration(seconds: 20));
    if (antwort.statusCode == 400 || antwort.statusCode == 401) {
      await abmelden();
      return null;
    }
    if (antwort.statusCode != 200) throw AnmeldungFehler('Token-Erneuerung: HTTP ${antwort.statusCode}');
    final j = jsonDecode(antwort.body) as Map<String, dynamic>;
    final idToken = j['id_token'] as String?;
    if (idToken == null) {
      await abmelden();
      return null;
    }
    final neuesRefresh = j['refresh_token'] as String?;
    if (neuesRefresh != null) {
      _refresh = neuesRefresh;
      await _speicher.schreiben(_kRefresh, neuesRefresh);
    }
    await _austauschen(idToken);
    notifyListeners();
    return _token;
  }

  Future<({Uri authorize, Uri token})> _oidc() async {
    final basis = _konf.issuerUri;
    if (basis == null) throw const AnmeldungFehler('Der Issuer ist nicht eingestellt.');
    final pfad = basis.path.endsWith('/') ? basis.path : '${basis.path}/';
    final u = basis.replace(path: '$pfad.well-known/openid-configuration');
    final a = await _client.get(u).timeout(const Duration(seconds: 20));
    if (a.statusCode != 200) throw AnmeldungFehler('OIDC-Konfiguration nicht lesbar (HTTP ${a.statusCode}).');
    final j = jsonDecode(utf8.decode(a.bodyBytes)) as Map<String, dynamic>;
    final az = Uri.tryParse('${j['authorization_endpoint']}');
    final tk = Uri.tryParse('${j['token_endpoint']}');
    if (az == null || tk == null || az.scheme != 'https' || tk.scheme != 'https') {
      throw const AnmeldungFehler('OIDC-Konfiguration unvollständig.');
    }
    return (authorize: az, token: tk);
  }

  Future<({String idToken, String? refresh})> _browserAnmeldung() async {
    final oidc = await _oidc();
    final p = Pkce.neu();
    late String redirect;
    final rueck = await _rueckweg.anmelden((r) {
      redirect = r;
      return oidc.authorize.replace(queryParameters: {
        ...oidc.authorize.queryParameters,
        'response_type': 'code',
        'client_id': _konf.clientId,
        'redirect_uri': r,
        'scope': _konf.scopes,
        'state': p.state,
        'code_challenge': p.challenge,
        'code_challenge_method': 'S256',
      });
    });
    final q = rueck.queryParameters;
    if (q['state'] != p.state) throw const AnmeldungAbgebrochen('state passt nicht');
    if (q['error'] != null) throw AnmeldungAbgebrochen(q['error_description'] ?? q['error']!);
    final code = q['code'];
    if (code == null) throw const AnmeldungAbgebrochen('kein Code');
    final antwort = await _client.post(oidc.token, body: {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': redirect,
      'client_id': _konf.clientId,
      'code_verifier': p.verifier,
    }).timeout(const Duration(seconds: 20));
    if (antwort.statusCode != 200) throw AnmeldungAbgebrochen('Token: HTTP ${antwort.statusCode}');
    final j = jsonDecode(antwort.body) as Map<String, dynamic>;
    final id = j['id_token'] as String?;
    if (id == null) throw const AnmeldungAbgebrochen('kein id_token (Scope openid fehlt?)');
    return (idToken: id, refresh: j['refresh_token'] as String?);
  }

  Uri _headless(String pfad) {
    final s = _konf.serverUri;
    if (s == null) throw const AnmeldungFehler('Die Serveradresse ist nicht eingestellt.');
    return s.replace(path: '/api/auth/headless/app/v1/$pfad');
  }

  /// id_token gegen den API-Token tauschen, danach die Headless-Sitzung
  /// beenden.
  Future<void> _austauschen(String idToken) async {
    final antwort = await _client
        .post(
          _headless('auth/provider/token'),
          headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: jsonEncode({
            'provider': 'authentik',
            'process': 'login',
            'token': {'client_id': _konf.clientId, 'id_token': idToken},
          }),
        )
        .timeout(const Duration(seconds: 30));
    Map<String, dynamic> j = const {};
    try {
      j = jsonDecode(utf8.decode(antwort.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {}
    final meta = j['meta'] is Map ? j['meta'] as Map : const {};
    final access = meta['access_token'] as String?;
    if (antwort.statusCode != 200 || access == null || access.isEmpty) {
      throw AnmeldungFehler(_tauschFehler(antwort.statusCode, j));
    }
    _token = access;
    await _speicher.schreiben(_kToken, access);
    await _speicher.schreiben(_kServer, _konf.server);
    final sitzung = meta['session_token'] as String?;
    if (sitzung != null) {
      // Die Sitzung wird nicht gebraucht; Fehler sind egal.
      unawaited(_client.delete(_headless('auth/session'), headers: {'X-Session-Token': sitzung, 'Accept': 'application/json'}).then((_) {}, onError: (_) {}));
    }
  }

  static String _tauschFehler(int status, Map<String, dynamic> j) {
    if (status == 404) return 'Der Server kennt die App-Anmeldung nicht (Headless-API fehlt).';
    final fehler = j['errors'];
    if (fehler is List && fehler.isNotEmpty && fehler.first is Map) {
      final f = fehler.first as Map;
      final m = f['message'] ?? f['code'];
      if (m != null) return 'Paperless lehnt die Anmeldung ab: $m';
    }
    if (status == 401 || status == 403) return 'Paperless lehnt die Anmeldung ab (HTTP $status). Hat das Konto Zugriff?';
    return 'Anmeldung an Paperless fehlgeschlagen (HTTP $status).';
  }
}
