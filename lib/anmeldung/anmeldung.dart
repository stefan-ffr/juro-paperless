import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../konfiguration/konfiguration.dart';
import '../protokoll.dart';
import 'pkce.dart';
import 'rueckweg.dart';

/// Kleiner Schlüsselspeicher, damit Tests ohne Plattform laufen.
abstract class GeheimSpeicher {
  Future<String?> lesen(String schluessel);
  Future<void> schreiben(String schluessel, String? wert);
}

/// Zugriff auf den Schlüsselbund des Systems; in Tests ersetzbar.
abstract class Schluesselbund {
  Future<String?> lesen(String k);
  Future<void> schreiben(String k, String w);
  Future<void> loeschen(String k);
}

class SystemSchluesselbund implements Schluesselbund {
  /// macOS: der Data-Protection-Keychain verlangt ein Entitlement mit
  /// Apple-Team-ID; die ad-hoc signierte App bekäme sonst -34018. Deshalb der
  /// Anmeldeschlüsselbund («login»), der ohne Team-ID und ohne
  /// keychain-access-groups geht.
  static const _s = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));

  @override
  Future<String?> lesen(String k) => _s.read(key: k);
  @override
  Future<void> schreiben(String k, String w) => _s.write(key: k, value: w);
  @override
  Future<void> loeschen(String k) => _s.delete(key: k);
}

/// Schlüsselspeicher des Systems. Es gibt NIE einen Klartext-Rückfall auf die
/// Platte: Auf macOS bleiben die Tokens im Arbeitsspeicher, wenn der
/// Schlüsselbund hängt oder scheitert (neue Anmeldung nach dem Neustart, mit
/// Hinweis). Scheitert dort das Löschen, hält eine Sperrmarke (Datei ohne
/// Geheimnis) alte Werte vom Lesen ab, bis das Löschen gelingt.
class SicherSpeicher implements GeheimSpeicher {
  SicherSpeicher({Schluesselbund? bund, Directory? ordner, bool? macos, this.limit = const Duration(seconds: 8)})
      : _bund = bund ?? SystemSchluesselbund(),
        _macos = macos ?? Platform.isMacOS,
        _ordner = ordner ?? Directory('${Platform.environment['HOME']}/Library/Application Support/net.juroct.paperless');

  final Schluesselbund _bund;
  final bool _macos;
  final Directory _ordner;
  final Duration limit;

  static const _alle = ['paperless.api_token', 'paperless.refresh_token', 'paperless.server', 'paperless.issuer'];
  final Map<String, String> _mem = {};
  bool _nurSpeicher = false;
  bool _vorbereitet = false;

  /// Hinweistext, wenn der Schlüsselbund nicht nutzbar ist.
  String? warnung;

  File get _marke => File('${_ordner.path}/abgemeldet');
  File get _alt => File('${_ordner.path}/geheim.json');

  void _bundDefekt(Object e) {
    _nurSpeicher = true;
    warnung = 'Der Schlüsselbund ist nicht nutzbar. Sie bleiben nur bis zum Beenden der App angemeldet und müssen sich danach neu anmelden.';
    Protokoll.fehler('Schlüsselbund nicht nutzbar, Tokens nur im Arbeitsspeicher', e);
  }

  /// Einmalig beim ersten Zugriff (macOS): Sperrmarke abarbeiten bzw. eine
  /// Rückfalldatei früherer Versionen in den Schlüsselbund übernehmen und löschen.
  Future<void> _vorbereiten() async {
    if (_vorbereitet) return;
    _vorbereitet = true;
    if (!_macos) return;
    try {
      if (_marke.existsSync()) {
        for (final k in _alle) {
          await _bund.loeschen(k).timeout(limit);
        }
        _marke.deleteSync();
        Protokoll.info('Sperrmarke: alte Werte aus dem Schlüsselbund gelöscht');
      } else if (_alt.existsSync()) {
        try {
          final m = (jsonDecode(_alt.readAsStringSync()) as Map).cast<String, dynamic>();
          for (final e in m.entries) {
            if (_alle.contains(e.key) && e.value is String) await _bund.schreiben(e.key, e.value as String).timeout(limit);
          }
          Protokoll.info('Rückfalldatei in den Schlüsselbund übernommen');
        } catch (e) {
          Protokoll.fehler('Rückfalldatei verworfen', e); // nur der Typ wird geloggt
        }
      }
    } catch (e) {
      _bundDefekt(e);
    }
    _altSicherLoeschen();
  }

  void _altSicherLoeschen() {
    try {
      if (!_alt.existsSync()) return;
      final n = _alt.lengthSync();
      _alt.writeAsBytesSync(List.filled(n, 0), flush: true);
      _alt.deleteSync();
      Protokoll.info('Alte Rückfalldatei gelöscht');
    } catch (e) {
      Protokoll.fehler('Alte Rückfalldatei nicht löschbar', e);
    }
  }

  void _markeSetzen() {
    try {
      _ordner.createSync(recursive: true);
      _marke.writeAsStringSync('Abgemeldet: alte Schlüsselbund-Werte nicht verwenden, Löschen wiederholen.\n');
    } catch (e) {
      Protokoll.fehler('Sperrmarke nicht schreibbar', e);
    }
  }

  @override
  Future<String?> lesen(String schluessel) async {
    await _vorbereiten();
    if (_macos && (_nurSpeicher || _marke.existsSync())) return _mem[schluessel];
    try {
      return await _bund.lesen(schluessel).timeout(limit);
    } catch (e) {
      if (!_macos) rethrow;
      _bundDefekt(e);
      return _mem[schluessel];
    }
  }

  @override
  Future<void> schreiben(String schluessel, String? wert) async {
    await _vorbereiten();
    if (wert == null) {
      _mem.remove(schluessel);
      if (_macos && _nurSpeicher) {
        // Schlüsselbund unerreichbar: später löschen, bis dahin nichts Altes lesen.
        _markeSetzen();
        return;
      }
      try {
        await _bund.loeschen(schluessel).timeout(limit);
      } catch (e) {
        if (!_macos) rethrow;
        _bundDefekt(e);
        _markeSetzen();
      }
      return;
    }
    _mem[schluessel] = wert;
    if (!_macos) return _bund.schreiben(schluessel, wert).timeout(limit);
    if (_nurSpeicher) return;
    try {
      if (_marke.existsSync()) {
        // Erst alte Werte entfernen, damit die Sperrmarke danach wegfallen darf.
        for (final k in _alle) {
          await _bund.loeschen(k).timeout(limit);
        }
        _marke.deleteSync();
      }
      await _bund.schreiben(schluessel, wert).timeout(limit);
    } catch (e) {
      _bundDefekt(e);
    }
  }
}

class AnmeldungFehler implements Exception {
  const AnmeldungFehler(this.meldung, {this.code});
  final String meldung;

  /// Fehlercode von Paperless (allauth), z. B. `invalid_token`.
  final String? code;

  /// Paperless lehnt das id_token ab, weil es zu alt ist (`auth_time` vor
  /// einem Passwortwechsel): nur eine frische Anmeldung hilft.
  bool get tokenUnbrauchbar => code == 'invalid_token';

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
    DateTime Function()? jetzt,
  })  : _konf = konf, // ignore: prefer_initializing_formals
        _client = client ?? http.Client(),
        _speicher = speicher ?? SicherSpeicher(),
        _rueckweg = rueckweg ?? LoopbackRueckweg(),
        _jetzt = jetzt ?? DateTime.now;

  static const _kToken = 'paperless.api_token';
  static const _kRefresh = 'paperless.refresh_token';
  static const _kServer = 'paperless.server';
  static const _kIssuer = 'paperless.issuer';

  ServerKonf _konf;
  final http.Client _client;
  final GeheimSpeicher _speicher;
  final Rueckweg _rueckweg;
  final DateTime Function() _jetzt;

  String? _token;
  String? _refresh;
  Future<String?>? _laufend;

  /// Nach «invalid_token»: die nächste Browser-Anmeldung erzwingt eine neue
  /// Eingabe (`prompt=login`), sonst liefert authentik die alte Sitzung mit
  /// derselben alten `auth_time` zurück.
  bool _erzwingeLogin = false;

  /// Zählt Abmeldungen und Konfigurationswechsel. Ein laufender Vorgang
  /// (Anmelden, Erneuern) hält die Zahl zu Beginn fest und verwirft sein
  /// Ergebnis, wenn sie sich inzwischen geändert hat: Sonst könnte ein
  /// langsamer Vorgang nach «Abmelden» oder einem Serverwechsel einen Token
  /// des alten Servers wieder setzen und speichern.
  int _generation = 0;

  /// Nummer der aktuellen Sitzung. Ändert sich bei Abmelden, Serverwechsel und
  /// jeder neuen Anmeldung (das Konto kann ein anderes sein), nicht bei der
  /// stillen Token-Erneuerung. Zustände, die zu einem Konto gehören
  /// (Listen, Stammdaten, Uploads), halten sie fest und verwerfen Ergebnisse
  /// einer älteren Sitzung.
  int get sitzung => _generation;

  ServerKonf get konf => _konf;
  bool get angemeldet => _token != null;

  /// API-Token für «Authorization: Token …»; null = nicht angemeldet.
  String? get token => _token;

  void _gueltig(int gen) {
    if (gen != _generation) throw const AnmeldungAbgebrochen('Abgebrochen (abgemeldet oder Server gewechselt)');
  }

  /// Nach geänderter Konfiguration: gespeicherte Anmeldung gehört zum alten
  /// Server und wird verworfen.
  Future<void> konfSetzen(ServerKonf k) async {
    final wechsel = _konf.server.isNotEmpty && (k.server != _konf.server || k.issuer != _konf.issuer);
    // Alles Zustandsbezogene synchron, vor dem ersten await: Laufende anmelden()/
    // wiederherstellen() sehen sofort die neue Generation und legen nichts
    // beim falschen Server ab. Das alte Token und seine Konfiguration werden
    // gemerkt, damit der Widerruf an den ALTEN Issuer geht.
    final altKonf = _konf;
    final altRefresh = wechsel ? _refresh : null;
    _generation++;
    if (wechsel) {
      _token = null;
      _refresh = null;
    }
    _konf = k;
    notifyListeners();
    if (!wechsel) return;
    // Widerruf VOR dem ersten await auf den Speicher starten und in jedem Fall
    // abwarten: Scheitert das Löschen, geht er trotzdem an den alten Issuer.
    final widerruf = altRefresh == null ? null : _widerrufen(altKonf, altRefresh);
    try {
      await _speicherLeeren();
    } on AnmeldungFehler {
      // Alte Werte gehören zum alten Server/Issuer und werden bei Abweichung nie verwendet.
    } finally {
      if (widerruf != null) await widerruf;
    }
  }

  /// Alle gespeicherten Werte löschen, jedes Löschen einzeln abgesichert. Der
  /// erste Fehler wird gemerkt und nach der Schleife geworfen: Es darf nicht
  /// nach Erfolg aussehen, wenn etwas im Speicher zurückbleibt.
  Future<void> _speicherLeeren() async {
    Object? erster;
    for (final k in [_kToken, _kRefresh, _kServer, _kIssuer]) {
      try {
        await _speicher.schreiben(k, null);
      } catch (e) {
        Protokoll.fehler('Löschen im Speicher gescheitert', e);
        erster ??= e;
      }
    }
    if (erster != null) {
      throw const AnmeldungFehler('Abmeldung unvollständig: Gespeicherte Anmeldedaten konnten nicht gelöscht werden.', code: 'abmeldung_unvollstaendig');
    }
  }

  Future<bool> wiederherstellen() async {
    final gen = _generation;
    // Ein Token gehört zu genau einem Server; nach einem Wechsel verfällt es.
    final server = await _speicher.lesen(_kServer);
    final issuer = await _speicher.lesen(_kIssuer);
    final t = await _speicher.lesen(_kToken);
    final r = await _speicher.lesen(_kRefresh);
    if (gen != _generation) return false;
    // Token gehört zu Server UND Issuer; fehlt der Issuer (ältere Version), gilt es als abweichend.
    if (server != _konf.server || issuer != _konf.issuer) {
      try {
        await _speicherLeeren();
      } on AnmeldungFehler {
        // Werte bleiben unbenutzt; das Löschen wird beim nächsten Start wiederholt.
      }
      return false;
    }
    _token = t;
    _refresh = r;
    notifyListeners();
    return _token != null;
  }

  Future<void> anmelden() async {
    final gen = _generation;
    final konf = _konf;
    var ids = await _browserAnmeldung(konf, gen, neu: _erzwingeLogin);
    ({String token}) access;
    try {
      access = await _austauschen(konf, gen, ids.idToken);
    } on AnmeldungFehler catch (e) {
      if (!e.tokenUnbrauchbar || _erzwingeLogin) rethrow;
      // Einmal mit erzwungener Neuanmeldung wiederholen.
      ids = await _browserAnmeldung(konf, gen, neu: true);
      access = await _austauschen(konf, gen, ids.idToken);
    }
    _gueltig(gen);
    _erzwingeLogin = false;
    _generation++;
    _token = access.token;
    _refresh = ids.refresh ?? _refresh;
    await _speichern(konf, gen + 1);
    notifyListeners();
  }

  /// Hinweis, falls der Schlüsselbund nicht nutzbar ist (Tokens nur im Arbeitsspeicher).
  String? get speicherWarnung => switch (_speicher) {
        final SicherSpeicher s => s.warnung,
        _ => null,
      };

  /// Refresh-Token beim Anbieter widerrufen (`revocation_endpoint`, bei authentik
  /// `/application/o/revoke/`); beste Anstrengung, nie blockierend.
  Future<void> _widerrufen(ServerKonf konf, String refresh) async {
    try {
      Uri? ziel;
      final basis = konf.issuerUri;
      if (basis == null) return;
      try {
        final pfad = basis.path.endsWith('/') ? basis.path : '${basis.path}/';
        final a = await _client.get(basis.replace(path: '$pfad.well-known/openid-configuration')).timeout(const Duration(seconds: 5));
        if (a.statusCode == 200) ziel = Uri.tryParse('${(jsonDecode(utf8.decode(a.bodyBytes)) as Map)['revocation_endpoint']}');
      } catch (_) {}
      ziel ??= basis.replace(path: '/application/o/revoke/');
      if (ziel.scheme != 'https') return;
      final r = await _client.post(ziel, body: {'token': refresh, 'token_type_hint': 'refresh_token', 'client_id': konf.clientId}).timeout(const Duration(seconds: 5));
      Protokoll.info('Refresh-Token widerrufen (HTTP ${r.statusCode})');
    } catch (e) {
      Protokoll.info('Widerruf des Refresh-Tokens nicht möglich: ${e.runtimeType}');
    }
  }

  Future<void> abmelden({bool widerrufAbwarten = false}) async {
    _generation++;
    final altesRefresh = _refresh;
    final altKonf = _konf;
    final widerruf = altesRefresh == null ? null : _widerrufen(altKonf, altesRefresh);
    if (widerruf != null && !widerrufAbwarten) unawaited(widerruf);
    _token = null;
    _refresh = null;
    try {
      await _speicherLeeren();
    } finally {
      if (widerruf != null && widerrufAbwarten) await widerruf;
      notifyListeners();
    }
  }

  /// Abmelden aus internen Pfaden (401, ungültiges Refresh-Token): Ein
  /// unvollständiges Löschen im Speicher ändert nichts am Ergebnis «nicht
  /// angemeldet»; es steht im Protokoll.
  Future<void> abmeldenAusFehler() async {
    try {
      await abmelden();
    } on AnmeldungFehler catch (e) {
      if (e.code != 'abmeldung_unvollstaendig') rethrow;
    }
  }

  /// Token, Refresh-Token und Server ablegen, solange die Generation stimmt.
  Future<void> _speichern(ServerKonf konf, int gen) async {
    _gueltig(gen);
    await _speicher.schreiben(_kToken, _token);
    _gueltig(gen);
    await _speicher.schreiben(_kRefresh, _refresh);
    _gueltig(gen);
    await _speicher.schreiben(_kServer, konf.server);
    _gueltig(gen);
    await _speicher.schreiben(_kIssuer, konf.issuer);
    // Hat sich währenddessen etwas geändert, räumt abmelden() auf.
    if (gen != _generation) {
      try {
        await _speicherLeeren();
      } on AnmeldungFehler {
        // abmelden() meldet den Fehler selbst
      }
      _gueltig(gen);
    }
  }

  /// Nach 401: neuen API-Token über das Refresh-Token holen. null = neu
  /// anmelden nötig. Gleichzeitige Aufrufe teilen sich einen Vorgang.
  Future<String?> neuHolen() => _laufend ??= _erneuern().whenComplete(() => _laufend = null);

  Future<String?> _erneuern() async {
    final gen = _generation;
    final konf = _konf;
    final r = _refresh;
    if (r == null) {
      await abmeldenAusFehler();
      return null;
    }
    final oidc = await _oidc(konf);
    _gueltig(gen);
    final antwort = await _client.post(oidc.token, body: {'grant_type': 'refresh_token', 'refresh_token': r, 'client_id': konf.clientId}).timeout(const Duration(seconds: 20));
    _gueltig(gen);
    if (antwort.statusCode == 400 || antwort.statusCode == 401) {
      await abmeldenAusFehler();
      return null;
    }
    if (antwort.statusCode != 200) throw AnmeldungFehler('Token-Erneuerung: HTTP ${antwort.statusCode}');
    final j = jsonDecode(antwort.body) as Map<String, dynamic>;
    final idToken = j['id_token'] as String?;
    if (idToken == null) {
      await abmeldenAusFehler();
      return null;
    }
    final ({String token}) access;
    try {
      access = await _austauschen(konf, gen, idToken);
    } on AnmeldungFehler catch (e) {
      if (e.tokenUnbrauchbar) {
        // Passwort geändert o. Ä.: sichtbar neu anmelden, mit erzwungener Eingabe.
        _erzwingeLogin = true;
        await abmeldenAusFehler();
        return null;
      }
      rethrow;
    }
    _gueltig(gen);
    _token = access.token;
    final neuesRefresh = j['refresh_token'] as String?;
    if (neuesRefresh != null) _refresh = neuesRefresh;
    await _speichern(konf, gen);
    notifyListeners();
    return _token;
  }

  Future<({Uri authorize, Uri token})> _oidc(ServerKonf konf) async {
    final basis = konf.issuerUri;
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

  Future<({String idToken, String? refresh})> _browserAnmeldung(ServerKonf konf, int gen, {bool neu = false}) async {
    final oidc = await _oidc(konf);
    _gueltig(gen);
    final p = Pkce.neu();
    late String redirect;
    final rueck = await _rueckweg.anmelden((r) {
      redirect = r;
      return oidc.authorize.replace(queryParameters: {
        ...oidc.authorize.queryParameters,
        'response_type': 'code',
        'client_id': konf.clientId,
        'redirect_uri': r,
        'scope': konf.scopes,
        'state': p.state,
        'code_challenge': p.challenge,
        'code_challenge_method': 'S256',
        if (neu) 'prompt': 'login',
        if (neu) 'max_age': '0',
      });
    });
    _gueltig(gen);
    final q = rueck.queryParameters;
    if (q['state'] != p.state) throw const AnmeldungAbgebrochen('state passt nicht');
    if (q['error'] != null) throw AnmeldungAbgebrochen(q['error_description'] ?? q['error']!);
    final code = q['code'];
    if (code == null) throw const AnmeldungAbgebrochen('kein Code');
    final antwort = await _client.post(oidc.token, body: {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': redirect,
      'client_id': konf.clientId,
      'code_verifier': p.verifier,
    }).timeout(const Duration(seconds: 20));
    _gueltig(gen);
    if (antwort.statusCode != 200) throw AnmeldungAbgebrochen('Token: HTTP ${antwort.statusCode}');
    final j = jsonDecode(antwort.body) as Map<String, dynamic>;
    final id = j['id_token'] as String?;
    if (id == null) throw const AnmeldungAbgebrochen('kein id_token (Scope openid fehlt?)');
    return (idToken: id, refresh: j['refresh_token'] as String?);
  }

  Uri _headless(ServerKonf konf, String pfad) {
    final s = konf.serverUri;
    if (s == null) throw const AnmeldungFehler('Die Serveradresse ist nicht eingestellt.');
    return s.replace(path: '/api/auth/headless/app/v1/$pfad');
  }

  /// id_token gegen den API-Token tauschen und die Headless-Sitzung beenden.
  /// Setzt selbst nichts; der Aufrufer übernimmt den Token, falls [gen] noch
  /// gilt.
  Future<({String token})> _austauschen(ServerKonf konf, int gen, String idToken) async {
    // Offensichtlich unbrauchbare id_token gar nicht erst senden (falsche
    // Zielgruppe, abgelaufen, unsignierte/HMAC-Algorithmen). Geprüft wird die
    // Signatur nur vom Server; das hier schützt vor Verwechslungen und spart
    // den Weg.
    final problem = idTokenProblem(idToken, konf, _jetzt());
    if (problem != null) throw AnmeldungFehler('Die Anmeldung wurde nicht an Paperless gesendet: $problem', code: 'id_token_ungueltig');
    final antwort = await _client
        .post(
          _headless(konf, 'auth/provider/token'),
          headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: jsonEncode({
            'provider': 'authentik',
            'process': 'login',
            'token': {'client_id': konf.clientId, 'id_token': idToken},
          }),
        )
        .timeout(const Duration(seconds: 30));
    _gueltig(gen);
    Map<String, dynamic> j = const {};
    try {
      j = jsonDecode(utf8.decode(antwort.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {}
    final meta = j['meta'] is Map ? j['meta'] as Map : const {};
    final access = meta['access_token'] as String?;
    if (antwort.statusCode != 200 || access == null || access.isEmpty) {
      // Ein id_token mit HS256 oder alg «none» bringt Paperless zu einem 500
      // statt 400: wie eine Ablehnung behandeln, nicht als vorübergehenden Fehler.
      if (antwort.statusCode >= 500) {
        throw AnmeldungFehler('Paperless hat die Anmeldung abgelehnt (Serverantwort ${antwort.statusCode}).', code: 'abgelehnt');
      }
      throw AnmeldungFehler(_tauschFehler(antwort.statusCode, j), code: _tauschCode(j));
    }
    final sitzung = meta['session_token'] as String?;
    if (sitzung != null) {
      // Die Sitzung wird nicht gebraucht; Fehler sind egal.
      unawaited(_client.delete(_headless(konf, 'auth/session'), headers: {'X-Session-Token': sitzung, 'Accept': 'application/json'}).then((_) {}, onError: (_) {}));
    }
    return (token: access);
  }

  /// Offensichtliche Mängel eines id_token; null = sieht brauchbar aus.
  static String? idTokenProblem(String idToken, ServerKonf konf, DateTime jetzt) {
    final teile = idToken.split('.');
    if (teile.length != 3) return 'Das Token hat ein ungültiges Format.';
    Map<String, dynamic> kopf;
    try {
      kopf = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(teile[0])))) as Map<String, dynamic>;
    } catch (_) {
      return 'Der Token-Kopf ist nicht lesbar.';
    }
    final alg = '${kopf['alg']}'.toUpperCase();
    if (alg == 'NONE' || alg.startsWith('HS') || alg.isEmpty) return 'Der Signaturalgorithmus «$alg» ist nicht zulässig.';
    final n = jwtNutzlast(idToken);
    final aud = n['aud'];
    final audListe = aud is List ? aud.map((e) => '$e').toList() : [if (aud != null) '$aud'];
    if (!audListe.contains(konf.clientId)) return 'Das Token ist nicht für diese App ausgestellt (aud).';
    final exp = n['exp'];
    if (exp is! num) return 'Dem Token fehlt die Ablaufzeit.';
    if (DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true).isBefore(jetzt.toUtc().subtract(const Duration(seconds: 30)))) {
      return 'Das Token ist abgelaufen.';
    }
    return null;
  }

  static String? _tauschCode(Map<String, dynamic> j) {
    final fehler = j['errors'];
    if (fehler is List && fehler.isNotEmpty && fehler.first is Map) return (fehler.first as Map)['code'] as String?;
    return null;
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
