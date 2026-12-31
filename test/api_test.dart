import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';

class Speicher implements GeheimSpeicher {
  final Map<String, String> d = {};
  @override
  Future<String?> lesen(String k) async => d[k];
  @override
  Future<void> schreiben(String k, String? w) async => w == null ? d.remove(k) : d[k] = w;
}

/// Anmeldung mit festem Token, ohne Netz: «neuHolen» liefert [neu].
class TestAnmeldung extends Anmeldung {
  TestAnmeldung(this.neu) : super(konf: const ServerKonf(server: 'https://paperless.test', issuer: 'https://sso.test/o/x/'), speicher: Speicher());
  final String? neu;
  int erneuert = 0;
  int abgemeldet = 0;
  int nummer = 1;
  @override
  int get sitzung => nummer;
  String? t = 'alt';

  @override
  String? get token => t;
  @override
  Future<String?> neuHolen() async {
    erneuert++;
    t = neu;
    return neu;
  }

  @override
  Future<void> abmelden({bool widerrufAbwarten = false}) async {
    abgemeldet++;
    t = null;
  }
}

http.Response json(Object o, [int s = 200]) => http.Response(jsonEncode(o), s);

void main() {
  test('sendet Token- und Versionskopf', () async {
    late http.BaseRequest gesehen;
    final api = PaperlessApi(anmeldung: TestAnmeldung('x'), client: MockClient((r) async {
      gesehen = r;
      return json({'count': 0, 'results': []});
    }));
    await api.get('documents/', query: {'query': 'rechnung'});
    expect(gesehen.headers['Authorization'], 'Token alt');
    expect(gesehen.headers['Accept'], contains('version='));
    expect(gesehen.url.toString(), 'https://paperless.test/api/documents/?query=rechnung');
  });

  test('401: holt still neuen Token und wiederholt einmal', () async {
    final a = TestAnmeldung('neu');
    final gesehen = <String?>[];
    final api = PaperlessApi(anmeldung: a, client: MockClient((r) async {
      gesehen.add(r.headers['Authorization']);
      return r.headers['Authorization'] == 'Token neu' ? json({'ok': true}) : json({'detail': 'x'}, 401);
    }));
    expect(await api.get('tags/'), {'ok': true});
    expect(gesehen, ['Token alt', 'Token neu']);
    expect(a.erneuert, 1);
  });

  test('401 ohne Erneuerung wirft NichtAngemeldet', () async {
    final api = PaperlessApi(anmeldung: TestAnmeldung(null), client: MockClient((r) async => json({}, 401)));
    expect(api.get('tags/'), throwsA(isA<NichtAngemeldet>()));
  });

  test('403 wird als verboten gemeldet, Feldfehler als Text', () async {
    final api = PaperlessApi(anmeldung: TestAnmeldung('x'), client: MockClient((r) async {
      return r.method == 'GET' ? json({'detail': 'Sie haben keine Berechtigung'}, 403) : json({'title': ['Pflichtfeld']}, 400);
    }));
    await expectLater(api.get('workflows/'), throwsA(isA<ApiFehler>().having((e) => e.verboten, 'verboten', true)));
    await expectLater(api.patch('documents/1/', {'title': ''}), throwsA(isA<ApiFehler>().having((e) => e.meldung, 'meldung', 'title: Pflichtfeld')));
  });

  test('alle() blättert durch die Seiten', () async {
    final api = PaperlessApi(anmeldung: TestAnmeldung('x'), client: MockClient((r) async {
      final s = int.parse(r.url.queryParameters['page']!);
      return json({'next': s < 3 ? 'weiter' : null, 'results': [{'id': s}]});
    }));
    expect((await api.alle('tags/')).map((e) => e['id']), [1, 2, 3]);
  });

  test('Profil: Rechte mit und ohne App-Präfix, Superuser darf alles', () {
    final p = Profil.ausJson({
      'user': {'id': 3, 'username': 'ab', 'first_name': 'Anna', 'last_name': 'Beispiel'},
      'permissions': ['documents.view_document', 'add_tag'],
    });
    expect(p.name, 'Anna Beispiel');
    expect(p.darf('view', 'document'), isTrue);
    expect(p.darf('add', 'tag'), isTrue);
    expect(p.darf('view', 'workflow'), isFalse);
    expect(Profil.ausJson({'user': {'is_superuser': true}}).darf('view', 'workflow'), isTrue);
  });

  test('Kontowechsel während eines POST mit 401: kein Wiederholen, kein Abmelden', () async {
    final a = TestAnmeldung('neu');
    var posts = 0;
    final api = PaperlessApi(anmeldung: a, client: MockClient((r) async {
      posts++;
      a.nummer = 2; // anderes Konto, während die Anfrage unterwegs ist
      return json({'detail': 'x'}, 401);
    }));
    await expectLater(api.post('documents/1/notes/', {'note': 'x'}), throwsA(isA<SitzungGewechselt>()));
    expect(posts, 1);
    expect(a.erneuert, 0);
    expect(a.abgemeldet, 0);
  });

  test('Kontowechsel während der Wiederholung: zweiter 401 meldet das neue Konto nicht ab', () async {
    final a = TestAnmeldung('neu');
    var n = 0;
    final api = PaperlessApi(anmeldung: a, client: MockClient((r) async {
      n++;
      if (n == 2) a.nummer = 2;
      return json({'detail': 'x'}, 401);
    }));
    await expectLater(api.patch('documents/1/', {'title': 'x'}), throwsA(isA<SitzungGewechselt>()));
    expect(n, 2);
    expect(a.abgemeldet, 0);
  });
}
