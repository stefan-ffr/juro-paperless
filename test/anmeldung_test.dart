import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/anmeldung/pkce.dart';
import 'package:juro_paperless/anmeldung/rueckweg.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';

class Speicher implements GeheimSpeicher {
  final Map<String, String> d = {};
  @override
  Future<String?> lesen(String k) async => d[k];
  @override
  Future<void> schreiben(String k, String? w) async => w == null ? d.remove(k) : d[k] = w;
}

/// Gibt die Anmelde-URL zurück, als hätte der Browser sie bestätigt.
class FalscherRueckweg implements Rueckweg {
  Uri? url;
  String? stateUeberschreiben;

  @override
  Future<Uri> anmelden(Uri Function(String) baueUrl) async {
    url = baueUrl('http://127.0.0.1:5555/anmeldung');
    final q = url!.queryParameters;
    return Uri.parse('http://127.0.0.1:5555/anmeldung?code=abc&state=${stateUeberschreiben ?? q['state']}');
  }
}

const konf = ServerKonf(server: 'https://paperless.test', issuer: 'https://sso.test/application/o/paperless-app/');

http.Response json(Object o, [int status = 200]) => http.Response(jsonEncode(o), status, headers: {'content-type': 'application/json'});

void main() {
  late Speicher speicher;
  late List<http.Request> anfragen;

  MockClient server({int austausch = 200, int refresh = 200}) => MockClient((r) async {
        anfragen.add(r);
        final p = r.url.path;
        if (p.endsWith('/.well-known/openid-configuration')) {
          return json({'authorization_endpoint': 'https://sso.test/authorize/', 'token_endpoint': 'https://sso.test/token/'});
        }
        if (p == '/token/') {
          if (r.bodyFields['grant_type'] == 'refresh_token') {
            return refresh == 200 ? json({'id_token': 'id2', 'refresh_token': 'r2'}) : http.Response('{}', refresh);
          }
          return json({'id_token': 'id1', 'refresh_token': 'r1'});
        }
        if (p == '/api/auth/headless/app/v1/auth/provider/token') {
          return austausch == 200
              ? json({
                  'status': 200,
                  'meta': {'access_token': 'api-${(jsonDecode(r.body) as Map)['token']['id_token']}', 'session_token': 'sess'}
                })
              : json({'status': austausch, 'errors': [{'message': 'Kein Zugriff', 'code': 'x'}]}, austausch);
        }
        if (p == '/api/auth/headless/app/v1/auth/session') return json({'status': 401});
        return http.Response('', 404);
      });

  setUp(() {
    speicher = Speicher();
    anfragen = [];
  });

  test('PKCE: Challenge ist S256 des Verifiers', () {
    final p = Pkce.neu();
    expect(p.challenge, Pkce.challengeFuer(p.verifier));
    expect(p.verifier.length, 64);
  });

  test('Anmeldung tauscht id_token gegen den API-Token und beendet die Sitzung', () async {
    final rw = FalscherRueckweg();
    final a = Anmeldung(konf: konf, client: server(), speicher: speicher, rueckweg: rw);
    await a.anmelden();
    expect(a.token, 'api-id1');
    expect(speicher.d['paperless.api_token'], 'api-id1');
    expect(speicher.d['paperless.refresh_token'], 'r1');
    expect(rw.url!.queryParameters['code_challenge_method'], 'S256');
    expect(rw.url!.queryParameters['client_id'], 'paperless-app');
    final tausch = anfragen.firstWhere((r) => r.url.path.endsWith('/provider/token'));
    expect(jsonDecode(tausch.body), {
      'provider': 'authentik',
      'process': 'login',
      'token': {'client_id': 'paperless-app', 'id_token': 'id1'},
    });
    await Future<void>.delayed(Duration.zero);
    final del = anfragen.where((r) => r.method == 'DELETE');
    expect(del.single.headers['X-Session-Token'], 'sess');
  });

  test('falscher state bricht ab', () async {
    final rw = FalscherRueckweg()..stateUeberschreiben = 'boese';
    final a = Anmeldung(konf: konf, client: server(), speicher: speicher, rueckweg: rw);
    expect(a.anmelden(), throwsA(isA<AnmeldungAbgebrochen>()));
  });

  test('Fehler beim Tausch liefert verständliche Meldung', () async {
    final a = Anmeldung(konf: konf, client: server(austausch: 403), speicher: speicher, rueckweg: FalscherRueckweg());
    await expectLater(a.anmelden(), throwsA(isA<AnmeldungFehler>().having((e) => e.meldung, 'meldung', contains('Kein Zugriff'))));
    expect(a.token, isNull);
  });

  test('neuHolen: Refresh-Token ergibt neuen API-Token, gleichzeitige Aufrufe teilen sich einen', () async {
    final a = Anmeldung(konf: konf, client: server(), speicher: speicher, rueckweg: FalscherRueckweg());
    await a.anmelden();
    anfragen.clear();
    final r = await Future.wait([a.neuHolen(), a.neuHolen()]);
    expect(r, ['api-id2', 'api-id2']);
    expect(anfragen.where((x) => x.url.path == '/token/').length, 1);
    expect(speicher.d['paperless.refresh_token'], 'r2');
  });

  test('neuHolen: abgelaufenes Refresh-Token meldet ab', () async {
    final a = Anmeldung(konf: konf, client: server(refresh: 400), speicher: speicher, rueckweg: FalscherRueckweg());
    await a.anmelden();
    expect(await a.neuHolen(), isNull);
    expect(a.angemeldet, isFalse);
    expect(speicher.d, isEmpty);
  });

  test('wiederherstellen liest den Token aus dem Speicher', () async {
    speicher.d['paperless.api_token'] = 'alt';
    speicher.d['paperless.server'] = 'https://paperless.test';
    final a = Anmeldung(konf: konf, client: server(), speicher: speicher);
    expect(await a.wiederherstellen(), isTrue);
    expect(a.token, 'alt');
  });

  test('Serverwechsel verwirft die Anmeldung', () async {
    speicher.d['paperless.api_token'] = 'alt';
    speicher.d['paperless.server'] = 'https://paperless.test';
    final a = Anmeldung(konf: konf, client: server(), speicher: speicher);
    await a.wiederherstellen();
    await a.konfSetzen(konf.kopie(server: 'https://anders.test'));
    expect(a.angemeldet, isFalse);
  });

  /// Server, dessen Tausch gegen den API-Token erst auf [freigeben] antwortet.
  MockClient langsam(Completer<void> freigeben) => MockClient((r) async {
        final p = r.url.path;
        if (p.endsWith('/.well-known/openid-configuration')) {
          return json({'authorization_endpoint': 'https://sso.test/authorize/', 'token_endpoint': 'https://sso.test/token/'});
        }
        if (p == '/token/') return json({'id_token': 'id1', 'refresh_token': 'r1'});
        if (p.endsWith('/provider/token')) {
          await freigeben.future;
          return json({'status': 200, 'meta': {'access_token': 'api-alt'}});
        }
        return http.Response('{}', 200);
      });

  test('Abmelden während des Tauschs: der späte Token wird verworfen und nicht gespeichert', () async {
    final tor = Completer<void>();
    final a = Anmeldung(konf: konf, client: langsam(tor), speicher: speicher, rueckweg: FalscherRueckweg());
    final lauf = a.anmelden();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await a.abmelden();
    tor.complete();
    await expectLater(lauf, throwsA(isA<AnmeldungAbgebrochen>()));
    expect(a.token, isNull);
    expect(speicher.d, isEmpty);
  });

  test('Serverwechsel während des Tauschs: der Token des alten Servers wird verworfen', () async {
    final tor = Completer<void>();
    final a = Anmeldung(konf: konf, client: langsam(tor), speicher: speicher, rueckweg: FalscherRueckweg());
    final lauf = a.anmelden();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await a.konfSetzen(konf.kopie(server: 'https://neu.test'));
    tor.complete();
    await expectLater(lauf, throwsA(isA<AnmeldungAbgebrochen>()));
    expect(a.token, isNull);
    expect(a.konf.server, 'https://neu.test');
    expect(speicher.d, isEmpty);
  });

  test('Erneuern während Abmelden setzt keinen Token', () async {
    final tor = Completer<void>();
    final a = Anmeldung(konf: konf, client: langsam(tor), speicher: speicher, rueckweg: FalscherRueckweg());
    speicher.d['paperless.refresh_token'] = 'r0';
    speicher.d['paperless.server'] = konf.server;
    await a.wiederherstellen();
    final lauf = a.neuHolen();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await a.abmelden();
    tor.complete();
    await expectLater(lauf, throwsA(isA<AnmeldungAbgebrochen>()));
    expect(a.token, isNull);
    expect(speicher.d, isEmpty);
  });

  test('Sitzungsnummer ändert sich bei Anmelden, Abmelden und Serverwechsel, nicht bei Erneuerung', () async {
    final a = Anmeldung(konf: konf, client: server(), speicher: speicher, rueckweg: FalscherRueckweg());
    final n0 = a.sitzung;
    await a.anmelden();
    final n1 = a.sitzung;
    expect(n1, isNot(n0));
    await a.neuHolen();
    expect(a.sitzung, n1);
    await a.abmelden();
    expect(a.sitzung, isNot(n1));
    final n2 = a.sitzung;
    await a.konfSetzen(konf.kopie(server: 'https://anders.test'));
    expect(a.sitzung, isNot(n2));
  });

  /// Server, bei dem das id_token «alt» vom Tausch mit invalid_token abgelehnt wird.
  MockClient altesToken(List<String> codes) => MockClient((r) async {
        final p = r.url.path;
        if (p.endsWith('/.well-known/openid-configuration')) {
          return json({'authorization_endpoint': 'https://sso.test/authorize/', 'token_endpoint': 'https://sso.test/token/'});
        }
        if (p == '/token/') {
          if (r.bodyFields['grant_type'] == 'refresh_token') return json({'id_token': 'alt', 'refresh_token': 'r2'});
          codes.add(r.bodyFields['code']!);
          return json({'id_token': codes.length == 1 ? 'alt' : 'frisch', 'refresh_token': 'r1'});
        }
        if (p.endsWith('/provider/token')) {
          final id = (jsonDecode(r.body) as Map)['token']['id_token'];
          return id == 'alt'
              ? json({'status': 400, 'errors': [{'message': 'Invalid token.', 'code': 'invalid_token'}]}, 400)
              : json({'status': 200, 'meta': {'access_token': 'api-neu'}});
        }
        return http.Response('{}', 200);
      });

  test('invalid_token beim Tausch: einmal mit prompt=login neu anmelden', () async {
    final urls = <Uri>[];
    final rw = _MerkRueckweg(urls);
    final a = Anmeldung(konf: konf, client: altesToken([]), speicher: speicher, rueckweg: rw);
    await a.anmelden();
    expect(a.token, 'api-neu');
    expect(urls, hasLength(2));
    expect(urls[0].queryParameters.containsKey('prompt'), isFalse);
    expect(urls[1].queryParameters['prompt'], 'login');
    expect(urls[1].queryParameters['max_age'], '0');
  });

  test('invalid_token bei der stillen Erneuerung: abmelden, nächste Anmeldung mit prompt=login', () async {
    final urls = <Uri>[];
    final a = Anmeldung(konf: konf, client: altesToken(['schon-einmal']), speicher: speicher, rueckweg: _MerkRueckweg(urls));
    speicher.d['paperless.refresh_token'] = 'r0';
    speicher.d['paperless.server'] = konf.server;
    await a.wiederherstellen();
    expect(await a.neuHolen(), isNull);
    expect(a.angemeldet, isFalse);
    await a.anmelden();
    expect(urls.first.queryParameters['prompt'], 'login');
  });

  test('ServerKonf prüft Adressen', () {
    expect(konf.vollstaendig, isTrue);
    expect(const ServerKonf(server: 'http://paperless.test', issuer: 'https://x.test/').serverUri, isNull);
    expect(const ServerKonf(server: 'http://localhost:8000', issuer: 'https://x.test/').serverUri, isNotNull);
    expect(const ServerKonf(server: '', issuer: '').vollstaendig, isFalse);
  });
}

class _MerkRueckweg implements Rueckweg {
  _MerkRueckweg(this.urls);
  final List<Uri> urls;

  @override
  Future<Uri> anmelden(Uri Function(String) baueUrl) async {
    final u = baueUrl('http://127.0.0.1:5555/anmeldung');
    urls.add(u);
    return Uri.parse('http://127.0.0.1:5555/anmeldung?code=c${urls.length}&state=${u.queryParameters['state']}');
  }
}
