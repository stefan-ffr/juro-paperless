import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/dokumente/dokumente_modell.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';

class FesteAnmeldung extends Anmeldung {
  FesteAnmeldung() : super(konf: const ServerKonf(server: 'https://p.test', issuer: 'https://s.test/o/x/'));
  int nummer = 1;
  @override
  int get sitzung => nummer;
  @override
  String? get token => 'tok';
}

http.Response json(Object o, [int s = 200]) => http.Response(jsonEncode(o), s, headers: {'content-type': 'application/json'});

Map<String, dynamic> doc(int id, {String titel = 'Rechnung', List<int> tags = const [1]}) =>
    {'id': id, 'title': titel, 'created': '2026-03-04T00:00:00+01:00', 'tags': tags, 'correspondent': 2, 'document_type': 3, 'original_file_name': 'a.pdf', 'archived_file_name': 'a.pdf'};

void main() {
  PaperlessApi apiMit(Future<http.Response> Function(http.Request) h) => PaperlessApi(anmeldung: FesteAnmeldung(), client: MockClient(h));

  test('Filter wird in Abfrageparameter übersetzt', () {
    const f = DokumentFilter(suche: 'miete', tags: {5, 2}, korrespondent: 7, typ: 9, von: '2026-01-01', bis: '2026-12-31');
    expect(f.zuQuery(), {
      'query': 'miete',
      'tags__id__all': '2,5',
      'correspondent__id': '7',
      'document_type__id': '9',
      'created__date__gte': '2026-01-01',
      'created__date__lte': '2026-12-31',
    });
    expect(const DokumentFilter().zuQuery(), {'ordering': '-created'});
    expect(const DokumentFilter().leer, isTrue);
    expect(f.kopie(korrespondent: null).korrespondent, isNull);
    expect(f.kopie(suche: 'x').korrespondent, 7);
  });

  test('api.dokumente liest Seite, Datum und Treffer', () async {
    late Uri url;
    final api = apiMit((r) async {
      url = r.url;
      return json({'count': 1, 'results': [doc(4)..['__search_hit__'] = {'highlights': 'a <span class="match">Miete</span>'}]});
    });
    final s = await api.dokumente(const DokumentFilter(suche: 'miete'), seite: 2);
    expect(url.queryParameters['query'], 'miete');
    expect(url.queryParameters['page'], '2');
    expect(s.gesamt, 1);
    expect(s.dokumente.single.erstellt, '2026-03-04');
    expect(s.dokumente.single.ausschnitt, contains('Miete'));
  });

  test('Stammdaten: fehlendes Recht (403) ergibt leere Liste', () async {
    final api = apiMit((r) async {
      if (r.url.path.endsWith('/tags/')) return json({'detail': 'nein'}, 403);
      return json({'next': null, 'results': [{'id': 1, 'name': 'Bank'}]});
    });
    final sd = await api.stammdaten();
    expect(sd.tags, isEmpty);
    expect(sd.korrespondent(1), 'Bank');
    expect(sd.korrespondent(99), '#99');
  });

  test('Dateiname aus Content-Disposition', () {
    expect(PaperlessApi.dateinameAusKopf('attachment; filename="r.pdf"'), 'r.pdf');
    expect(PaperlessApi.dateinameAusKopf("attachment; filename*=UTF-8''K%C3%BCndigung.pdf"), 'Kündigung.pdf');
    expect(PaperlessApi.dateinameAusKopf(null), isNull);
  });

  test('Modell: Filterwechsel springt auf Seite 1, Seitenzahl aus Gesamtzahl', () async {
    final seiten = <String?>[];
    final m = DokumenteModell(api: apiMit((r) async {
      seiten.add(r.url.queryParameters['page']);
      return json({'count': 60, 'results': [doc(1)]});
    }), proSeite: 25);
    await m.laden();
    expect(m.seitenZahl, 3);
    await m.seiteSetzen(3);
    await m.filterSetzen(const DokumentFilter(suche: 'x'));
    expect(m.seite, 1);
    expect(seiten, ['1', '3', '1']);
  });

  test('Modell: veraltete Antwort wird verworfen', () async {
    final tor = Completer<void>();
    var n = 0;
    final m = DokumenteModell(api: apiMit((r) async {
      final mein = ++n;
      if (mein == 1) await tor.future;
      return json({'count': 1, 'results': [doc(mein, titel: 'Anfrage $mein')]});
    }));
    final alt = m.laden();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await m.laden();
    tor.complete();
    await alt;
    expect(m.dokumente.single.titel, 'Anfrage 2');
  });

  test('Modell: 403 ruft beiVerboten, hinter der letzten Seite zurück auf Seite 1', () async {
    var verboten = 0;
    final m = DokumenteModell(api: apiMit((r) async => json({'detail': 'Keine Berechtigung'}, 403)), beiVerboten: () => verboten++);
    await m.laden();
    expect(verboten, 1);
    expect(m.fehler, 'Keine Berechtigung');

    final seiten = <String?>[];
    final m2 = DokumenteModell(api: apiMit((r) async {
      seiten.add(r.url.queryParameters['page']);
      return r.url.queryParameters['page'] == '1' ? json({'count': 1, 'results': [doc(1)]}) : json({'detail': 'Ungültige Seite.'}, 404);
    }));
    m2.seite = 5;
    await m2.laden();
    expect(m2.seite, 1);
    expect(m2.dokumente, hasLength(1));
  });

  test('Modell: Antwort einer früheren Sitzung (Kontowechsel) wird verworfen', () async {
    final tor = Completer<void>();
    final anm = FesteAnmeldung();
    final m = DokumenteModell(api: PaperlessApi(anmeldung: anm, client: MockClient((r) async {
      await tor.future;
      return json({'count': 1, 'results': [doc(1, titel: 'Fremdes Konto')]});
    })));
    final lauf = m.laden();
    anm.nummer = 2; // abgemeldet und anders angemeldet
    tor.complete();
    await lauf;
    expect(m.dokumente, isEmpty);
    expect(m.gesamt, 0);
  });

  test('Modell: nach dispose keine Benachrichtigung mehr', () async {
    final tor = Completer<void>();
    final m = DokumenteModell(api: apiMit((r) async {
      await tor.future;
      return json({'count': 0, 'results': []});
    }));
    final lauf = m.laden();
    m.dispose();
    tor.complete();
    await lauf; // würde bei notifyListeners nach dispose werfen
  });
}
