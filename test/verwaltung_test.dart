import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';
import 'package:juro_paperless/verwaltung/verwaltung_modell.dart';

class FesteAnmeldung extends Anmeldung {
  FesteAnmeldung() : super(konf: const ServerKonf(server: 'https://p.test', issuer: 'https://s.test/o/x/'));
  int nummer = 1;
  @override
  int get sitzung => nummer;
  @override
  String? get token => 'tok';
}

http.Response json(Object o, [int s = 200]) => http.Response(jsonEncode(o), s, headers: {'content-type': 'application/json'});

void main() {
  final tags = ressourcen.first;
  final workflows = ressourcen.last;
  final liste = {'next': null, 'results': [{'id': 1, 'name': 'Bank', 'enabled': true}]};

  test('Ressourcen: Rechte-Namen und kein Benutzer-Anlegen (keine neuen Passwörter)', () {
    expect(ressourcen.map((r) => r.modell), ['tag', 'correspondent', 'documenttype', 'user', 'group', 'workflow']);
    expect(ressourcen.firstWhere((r) => r.id == 'benutzer').anlegen, isFalse);
  });

  test('Laden, Anlegen, Umbenennen, Löschen gehen an die richtigen Pfade', () async {
    final aufrufe = <String>[];
    final api = PaperlessApi(
      anmeldung: FesteAnmeldung(),
      client: MockClient((r) async {
        aufrufe.add('${r.method} ${r.url.path}${r.method == 'GET' ? '' : ' ${r.body}'}');
        return r.method == 'DELETE' ? http.Response('', 204) : json(r.method == 'GET' ? liste : {'id': 1});
      }),
    );
    final m = VerwaltungsModell(api: api, ressource: tags);
    await m.laden();
    expect(m.eintraege.single['name'], 'Bank');
    expect(await m.anlegen('Neu'), isNull);
    expect(await m.umbenennen(1, 'Konto'), isNull);
    expect(await m.loeschen(1), isNull);
    expect(aufrufe, containsAllInOrder(['POST /api/tags/ {"name":"Neu"}', 'PATCH /api/tags/1/ {"name":"Konto"}', 'DELETE /api/tags/1/ ']));
  });

  test('Workflows schalten per PATCH enabled', () async {
    String? body;
    final api = PaperlessApi(
      anmeldung: FesteAnmeldung(),
      client: MockClient((r) async {
        if (r.method == 'PATCH') body = r.body;
        return json(r.method == 'GET' ? liste : {});
      }),
    );
    final m = VerwaltungsModell(api: api, ressource: workflows);
    expect(await m.schalten(1, false), isNull);
    expect(body, '{"enabled":false}');
  });

  test('403: Rückmeldung an den Zustand (Menüpunkt verschwindet), keine Fehleranzeige', () async {
    String? gemeldet;
    final api = PaperlessApi(anmeldung: FesteAnmeldung(), client: MockClient((r) async => json({'detail': 'nein'}, 403)));
    final m = VerwaltungsModell(api: api, ressource: tags, beiVerboten: (x) => gemeldet = x);
    await m.laden();
    expect(gemeldet, 'tag');
    expect(m.fehler, isNull);
  });

  test('Fehlermeldung bei Änderung wird zurückgegeben, Liste unverändert', () async {
    final api = PaperlessApi(
      anmeldung: FesteAnmeldung(),
      client: MockClient((r) async => r.method == 'GET' ? json(liste) : json({'name': ['existiert schon']}, 400)),
    );
    final m = VerwaltungsModell(api: api, ressource: tags);
    await m.laden();
    expect(await m.anlegen('Bank'), isNotNull);
    expect(m.eintraege.length, 1);
  });

  test('Antwort nach Kontowechsel wird verworfen', () async {
    final anm = FesteAnmeldung();
    final c = Completer<http.Response>();
    final api = PaperlessApi(anmeldung: anm, client: MockClient((r) => c.future));
    final m = VerwaltungsModell(api: api, ressource: tags);
    final f = m.laden();
    anm.nummer = 2;
    c.complete(json(liste));
    await f;
    expect(m.eintraege, isEmpty);
  });

  test('Benutzeranzeige mit Namen', () {
    final api = PaperlessApi(anmeldung: FesteAnmeldung(), client: MockClient((r) async => json({})));
    final m = VerwaltungsModell(api: api, ressource: ressourcen.firstWhere((r) => r.id == 'benutzer'));
    expect(m.anzeige({'username': 'stefan', 'first_name': 'Stefan', 'last_name': 'M'}), 'stefan (Stefan M)');
  });
}
