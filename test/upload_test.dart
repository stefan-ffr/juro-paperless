import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/api/aufgaben.dart';
import 'package:juro_paperless/dokumente/dokument_detail.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';
import 'package:juro_paperless/upload/upload_modell.dart';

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
  late Directory tmp;
  late String datei;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('upload');
    datei = '${tmp.path}/Rechnung.pdf';
    File(datei).writeAsStringSync('%PDF-1.4 inhalt');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  PaperlessApi apiMit(Future<http.Response> Function(http.Request) h) => PaperlessApi(anmeldung: FesteAnmeldung(), client: MockClient(h));

  test('Upload wie im Web: from_webui, Vorgaben, Tags einzeln, Datei', () async {
    late http.Request gesehen;
    final api = apiMit((r) async {
      gesehen = r;
      return json('11111111-aaaa');
    });
    final id = await api.hochladen(datei, tags: {3, 4}, korrespondent: 7);
    expect(id, '11111111-aaaa');
    expect(gesehen.url.path, '/api/documents/post_document/');
    expect(gesehen.headers['Authorization'], 'Token tok');
    final body = utf8.decode(gesehen.bodyBytes, allowMalformed: true);
    expect(body, contains('name="from_webui"'));
    expect(body, contains('true'));
    expect(RegExp(r'name="tags"').allMatches(body).length, 2);
    expect(body, contains('name="correspondent"'));
    expect(body, contains('filename="Rechnung.pdf"'));
    expect(body, contains('%PDF-1.4 inhalt'));
  });

  test('Aufgabe: Status werden übersetzt', () {
    expect(Aufgabe.ausJson({'status': 'SUCCESS', 'related_document': '42'}).dokumentId, 42);
    expect(Aufgabe.ausJson({'status': 'PENDING'}).fertig, isFalse);
    expect(Aufgabe.ausJson({'status': 'FAILURE', 'result': 'x'}).status, AufgabenStatus.fehler);
  });

  test('aufgabeAbwarten: fragt im Abstand ab, bis SUCCESS', () {
    fakeAsync((z) {
      var n = 0;
      final api = apiMit((r) async {
        n++;
        return json({'results': [if (n >= 2) {'status': n < 4 ? 'STARTED' : 'SUCCESS', 'related_document': 9}]});
      });
      Aufgabe? ergebnis;
      aufgabeAbwarten(api, 'abc').then((a) => ergebnis = a);
      z.elapse(const Duration(seconds: 1));
      expect(ergebnis, isNull);
      z.elapse(const Duration(seconds: 20));
      expect(ergebnis!.dokumentId, 9);
      expect(n, 4);
    });
  });

  test('aufgabeAbwarten: Zeitlimit', () {
    fakeAsync((z) {
      final api = apiMit((r) async => json({'results': [{'status': 'STARTED'}]}));
      Object? fehler;
      aufgabeAbwarten(api, 'abc', versuche: 3).catchError((Object e) {
        fehler = e;
        return const Aufgabe(AufgabenStatus.unbekannt);
      });
      z.elapse(const Duration(seconds: 30));
      expect((fehler as ApiFehler).status, 408);
    });
  });

  test('UploadModell: nacheinander hochladen und bis Fertig verfolgen', () async {
    final urls = <String>[];
    final api = apiMit((r) async {
      urls.add('${r.method} ${r.url.path}');
      if (r.url.path.endsWith('post_document/')) return json('t-${urls.length}');
      return json({'results': [{'status': 'SUCCESS', 'related_document': 5}]});
    });
    final m = UploadModell(api: api, pause: Duration.zero)..hinzufuegen([datei, datei]);
    while (m.posten.any((x) => x.status != UploadStatus.fertig)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(m.posten.map((x) => x.dokumentId), [5, 5]);
    // Erst Datei 1 komplett, dann Datei 2.
    expect(urls.map((u) => u.split(' ').last).toList(), ['/api/documents/post_document/', '/api/tasks/', '/api/documents/post_document/', '/api/tasks/']);
  });

  test('UploadModell: Duplikat meldet verständlich, Serverfehler ebenfalls', () async {
    final api = apiMit((r) async {
      if (r.url.path.endsWith('post_document/')) return json('t');
      return json({'results': [{'status': 'FAILURE', 'result': 'It is a duplicate of X'}]});
    });
    final m = UploadModell(api: api, pause: Duration.zero)..hinzufuegen([datei]);
    while (m.posten.first.status != UploadStatus.fehler) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(m.posten.first.meldung, contains('schon vorhanden'));

    final api2 = apiMit((r) async => json({'detail': 'Keine Berechtigung'}, 403));
    final m2 = UploadModell(api: api2, pause: Duration.zero)..hinzufuegen([datei]);
    while (m2.posten.first.status != UploadStatus.fehler) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(m2.posten.first.meldung, 'Keine Berechtigung');
  });

  test('Bearbeiten: PATCH mit Titel, Datum, Korrespondent, Typ, Tags', () async {
    late http.Request gesehen;
    final api = apiMit((r) async {
      gesehen = r;
      return json({'id': 1, 'title': 'Neu', 'created': '2026-05-06', 'tags': [2, 3]});
    });
    final d = await api.dokumentAendern(1, aenderung(titel: 'Neu', erstellt: '2026-05-06', korrespondent: null, typ: 8, tags: {3, 2}));
    expect(gesehen.method, 'PATCH');
    expect(gesehen.url.path, '/api/documents/1/');
    expect(jsonDecode(gesehen.body), {'title': 'Neu', 'created': '2026-05-06', 'correspondent': null, 'document_type': 8, 'tags': [2, 3]});
    expect(d.titel, 'Neu');
  });

  test('Prüfsummen-Abfrage liefert ID oder null', () async {
    final api = apiMit((r) async => json({'results': r.url.queryParameters['checksum__iexact'] == 'abc' ? [{'id': 12}] : []}));
    expect(await api.dokumentMitPruefsumme('abc'), 12);
    expect(await api.dokumentMitPruefsumme('xyz'), isNull);
  });

  test('Kontowechsel: wartende Uploads gehen nicht unter dem neuen Konto hoch', () async {
    final anm = FesteAnmeldung();
    final posts = <String>[];
    final api = PaperlessApi(anmeldung: anm, client: MockClient((r) async {
      if (r.url.path.endsWith('post_document/')) {
        posts.add(r.url.path);
        anm.nummer = 2; // während des ersten Uploads wechselt das Konto
        return json('t');
      }
      return json({'results': [{'status': 'STARTED'}]});
    }));
    final m = UploadModell(api: api, pause: Duration.zero)..hinzufuegen([datei, datei]);
    while (m.posten.first.status != UploadStatus.fehler) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(posts, hasLength(1));
    expect(m.posten.first.meldung, contains('Konto'));
    expect(m.posten.last.status, UploadStatus.wartet);
  });
}
