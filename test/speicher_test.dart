import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';
import 'package:juro_paperless/protokoll.dart';

class FakeBund implements Schluesselbund {
  final Map<String, String> d = {};
  bool haengt = false;
  bool loeschenKaputt = false;
  final List<String> geloescht = [];
  @override
  Future<String?> lesen(String k) => haengt ? Completer<String?>().future : Future.value(d[k]);
  @override
  Future<void> schreiben(String k, String w) => haengt ? Completer<void>().future : Future(() => d[k] = w);
  @override
  Future<void> loeschen(String k) {
    if (haengt) return Completer<void>().future;
    if (loeschenKaputt) return Future.error(StateError('Löschen scheitert'));
    geloescht.add(k);
    d.remove(k);
    return Future.value();
  }
}

void main() {
  late Directory ordner;
  late FakeBund bund;
  setUp(() {
    ordner = Directory.systemTemp.createTempSync('speicher');
    bund = FakeBund();
  });
  tearDown(() => ordner.deleteSync(recursive: true));

  SicherSpeicher neu() => SicherSpeicher(bund: bund, ordner: ordner, macos: true, limit: const Duration(milliseconds: 200));

  test('Normalfall: Schlüsselbund, keine Dateien auf der Platte', () async {
    final s = neu();
    await s.schreiben('paperless.api_token', 'tok');
    expect(await s.lesen('paperless.api_token'), 'tok');
    expect(bund.d['paperless.api_token'], 'tok');
    expect(ordner.listSync(), isEmpty);
    expect(s.warnung, isNull);
  });

  test('Hängender Schlüsselbund: nur Arbeitsspeicher, nie eine Datei, Hinweis gesetzt', () async {
    bund.haengt = true;
    final s = neu();
    await s.schreiben('paperless.api_token', 'geheim');
    expect(await s.lesen('paperless.api_token'), 'geheim');
    expect(s.warnung, isNotNull);
    expect(ordner.listSync(), isEmpty, reason: 'kein Klartext auf der Platte');
    // Neustart: nichts da.
    expect(await neu().lesen('paperless.api_token'), isNull);
  });

  test('Alte Rückfalldatei: Inhalt in den Schlüsselbund, Datei gelöscht', () async {
    File('${ordner.path}/geheim.json').writeAsStringSync(jsonEncode({'paperless.api_token': 'alt', 'paperless.server': 'https://p.test', 'fremd': 'x'}));
    final s = neu();
    expect(await s.lesen('paperless.api_token'), 'alt');
    expect(bund.d.keys, containsAll(['paperless.api_token', 'paperless.server']));
    expect(bund.d.containsKey('fremd'), isFalse);
    expect(File('${ordner.path}/geheim.json').existsSync(), isFalse);
  });

  test('Alte Rückfalldatei bei defektem Schlüsselbund: verworfen und gelöscht', () async {
    File('${ordner.path}/geheim.json').writeAsStringSync(jsonEncode({'paperless.api_token': 'alt'}));
    bund.haengt = true;
    final s = neu();
    expect(await s.lesen('paperless.api_token'), isNull);
    expect(File('${ordner.path}/geheim.json').existsSync(), isFalse);
  });

  test('Abmelden: Löschen scheitert, Sperrmarke verhindert Lesen, nächster Start wiederholt das Löschen', () async {
    bund.d['paperless.api_token'] = 'alt';
    bund.loeschenKaputt = true;
    final s = neu();
    await s.schreiben('paperless.api_token', null);
    expect(File('${ordner.path}/abgemeldet').existsSync(), isTrue);
    expect(bund.d['paperless.api_token'], 'alt');
    expect(await s.lesen('paperless.api_token'), isNull, reason: 'alte Werte werden ignoriert');
    expect(await neu().lesen('paperless.api_token'), isNull, reason: 'auch nach Neustart, solange Löschen scheitert');
    bund.loeschenKaputt = false;
    final s3 = neu();
    expect(await s3.lesen('paperless.api_token'), isNull);
    expect(bund.d, isEmpty, reason: 'beim Start erneut gelöscht');
    expect(File('${ordner.path}/abgemeldet').existsSync(), isFalse);
  });

  test('Neue Anmeldung bei Sperrmarke: erst alles löschen, dann schreiben; Marke fällt weg', () async {
    bund.d['paperless.refresh_token'] = 'uralt';
    File('${ordner.path}/abgemeldet').writeAsStringSync('x');
    bund.loeschenKaputt = true;
    final s = neu();
    await s.schreiben('paperless.api_token', 'neu');
    expect(bund.d['paperless.api_token'], isNull, reason: 'Löschen scheiterte: Wert nur im Speicher');
    expect(await s.lesen('paperless.api_token'), 'neu');
  });

  test('Abmelden räumt beide: Schlüsselbund und alte Datei', () async {
    final s = neu();
    await s.schreiben('paperless.api_token', 'tok');
    File('${ordner.path}/geheim.json').writeAsStringSync('{}');
    final s2 = neu();
    await s2.schreiben('paperless.api_token', null);
    expect(bund.d, isEmpty);
    expect(File('${ordner.path}/geheim.json').existsSync(), isFalse);
  });

  test('Anmeldung.abmelden widerruft den Refresh-Token (revocation_endpoint)', () async {
    final posts = <String>[];
    final c = MockClient((r) async {
      if (r.method == 'POST') {
        posts.add('${r.url} ${r.body}');
        return http.Response('', 200);
      }
      return http.Response(jsonEncode({'revocation_endpoint': 'https://s.test/application/o/revoke/'}), 200);
    });
    final sp = _Mem()..d['paperless.refresh_token'] = 'refresh-xyz-123456'..d['paperless.api_token'] = 't'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/application/o/paperless-app/';
    final a = Anmeldung(konf: const ServerKonf(server: 'https://p.test', issuer: 'https://s.test/application/o/paperless-app/'), client: c, speicher: sp);
    await a.wiederherstellen();
    await a.abmelden();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(posts.single, allOf(contains('https://s.test/application/o/revoke/'), contains('refresh-xyz-123456'), contains('client_id=paperless-app')));
    expect(sp.d, isEmpty);
  });

  test('Serverwechsel: Widerruf geht an den ALTEN Issuer, der neue Host sieht das alte Token nie', () async {
    final anfragen = <(String, String)>[];
    final c = MockClient((r) async {
      anfragen.add((r.url.host, r.method == 'POST' ? r.body : ''));
      if (r.method == 'POST') return http.Response('', 200);
      return http.Response(jsonEncode({'revocation_endpoint': 'https://alt.test/application/o/revoke/'}), 200);
    });
    final sp = _Mem()..d['paperless.refresh_token'] = 'altes-refresh-123456'..d['paperless.api_token'] = 'altes-api-123456'..d['paperless.server'] = 'https://p.alt'..d['paperless.issuer'] = 'https://alt.test/application/o/paperless-app/';
    final a = Anmeldung(konf: const ServerKonf(server: 'https://p.alt', issuer: 'https://alt.test/application/o/paperless-app/'), client: c, speicher: sp);
    await a.wiederherstellen();
    await a.konfSetzen(const ServerKonf(server: 'https://p.neu', issuer: 'https://neu.test/application/o/paperless-app/'));
    // Widerruf wurde abgewartet: schon jetzt angekommen.
    expect(anfragen.where((x) => x.$1 == 'alt.test' && x.$2.contains('altes-refresh-123456')), hasLength(1));
    expect(anfragen.where((x) => x.$1 == 'neu.test'), isEmpty, reason: 'der neue Host bekommt keine Anfrage mit dem alten Token');
    expect(anfragen.any((x) => x.$2.contains('altes-')), isTrue);
    expect(sp.d, isEmpty);
    expect(a.konf.server, 'https://p.neu');
    expect(a.token, isNull);
  });

  test('Konfigurationswechsel: Zustand wird vor dem ersten await umgestellt, laufendes Speichern landet nirgends', () async {
    final c = MockClient((r) async => http.Response('', 200));
    final sp = _Mem()..d['paperless.refresh_token'] = 'altes-refresh-123456'..d['paperless.api_token'] = 'alt-api-123456'..d['paperless.server'] = 'https://p.alt'..d['paperless.issuer'] = 'https://alt.test/application/o/paperless-app/';
    final a = Anmeldung(konf: const ServerKonf(server: 'https://p.alt', issuer: 'https://alt.test/o/x/'), client: c, speicher: sp);
    sp.d['paperless.issuer'] = 'https://alt.test/o/x/';
    await a.wiederherstellen();
    final gen = a.sitzung;
    expect(a.token, 'alt-api-123456');
    final f = a.konfSetzen(const ServerKonf(server: 'https://p.neu', issuer: 'https://neu.test/o/x/'));
    // Ohne await dazwischen: sofort neu.
    expect(a.konf.server, 'https://p.neu');
    expect(a.token, isNull);
    expect(a.sitzung, isNot(gen));
    // Eine parallele wiederherstellen() sieht ebenfalls nur den neuen Zustand und übernimmt kein altes Token.
    expect(await a.wiederherstellen(), isFalse);
    expect(a.token, isNull);
    await f;
    expect(sp.d, isEmpty);
  });

  test('Löschen im Speicher scheitert beim Konfigurationswechsel: Widerruf geht trotzdem an den alten Issuer', () async {
    final anfragen = <(String, String)>[];
    final c = MockClient((r) async {
      anfragen.add((r.url.host, r.method == 'POST' ? r.body : ''));
      return r.method == 'POST' ? http.Response('', 200) : http.Response(jsonEncode({'revocation_endpoint': 'https://alt.test/application/o/revoke/'}), 200);
    });
    final sp = _Kaputt()..d['paperless.refresh_token'] = 'altes-refresh-123456'..d['paperless.api_token'] = 'alt-api'..d['paperless.server'] = 'https://p.alt'..d['paperless.issuer'] = 'https://alt.test/application/o/paperless-app/';
    final a = Anmeldung(konf: const ServerKonf(server: 'https://p.alt', issuer: 'https://alt.test/application/o/paperless-app/'), client: c, speicher: sp);
    await a.wiederherstellen();
    sp.kaputt = true;
    await a.konfSetzen(const ServerKonf(server: 'https://p.neu', issuer: 'https://neu.test/application/o/paperless-app/'));
    expect(anfragen.where((x) => x.$1 == 'alt.test' && x.$2.contains('altes-refresh-123456')), hasLength(1));
    expect(anfragen.where((x) => x.$1 == 'neu.test'), isEmpty);
    expect(a.token, isNull);
  });

  test('Abmelden: scheitert das Löschen, wird «Abmeldung unvollständig» geworfen, Zustand im Speicher ist weg, alle Schlüssel versucht', () async {
    final c = MockClient((r) async => http.Response('', 200));
    final sp = _Kaputt()..d['paperless.refresh_token'] = 'r-123456789'..d['paperless.api_token'] = 't-123456789'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/application/o/paperless-app/';
    final a = Anmeldung(konf: const ServerKonf(server: 'https://p.test', issuer: 'https://s.test/application/o/paperless-app/'), client: c, speicher: sp);
    await a.wiederherstellen();
    sp.kaputt = true;
    await expectLater(a.abmelden(), throwsA(isA<AnmeldungFehler>().having((e) => e.meldung, 'meldung', contains('Abmeldung unvollständig'))));
    expect(a.token, isNull);
    expect(sp.versucht, containsAll(['paperless.api_token', 'paperless.refresh_token', 'paperless.server', 'paperless.issuer']));
  });

  test('401 und Erneuerung scheitern, Löschen im Speicher scheitert auch: trotzdem NichtAngemeldet, Listener benachrichtigt, kein Fehler nach oben', () async {
    final c = MockClient((r) async {
      if (r.url.host == 'p.test') return http.Response('{}', 401);
      if (r.method == 'POST') return http.Response('{"error":"invalid_grant"}', 400);
      return http.Response(jsonEncode({'authorization_endpoint': 'https://s.test/authorize', 'token_endpoint': 'https://s.test/token'}), 200);
    });
    final sp = _Kaputt()..d['paperless.refresh_token'] = 'r-123456789'..d['paperless.api_token'] = 't-123456789'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/application/o/paperless-app/';
    final a = Anmeldung(konf: const ServerKonf(server: 'https://p.test', issuer: 'https://s.test/application/o/paperless-app/'), client: c, speicher: sp);
    await a.wiederherstellen();
    sp.kaputt = true;
    var benachrichtigt = 0;
    a.addListener(() => benachrichtigt++);
    final api = PaperlessApi(anmeldung: a, client: c);
    await expectLater(api.get('documents/'), throwsA(isA<NichtAngemeldet>()));
    expect(a.token, isNull);
    expect(benachrichtigt, greaterThan(0));
    expect(sp.versucht, contains('paperless.api_token'));
  });

  test('Token gehört zu Server UND Issuer: anderer oder fehlender Issuer verwirft es', () async {
    for (final gespeichert in <String?>['https://andere.test/application/o/paperless-app/', null]) {
      final sp = _Mem()..d['paperless.api_token'] = 't'..d['paperless.refresh_token'] = 'r'..d['paperless.server'] = 'https://p.test';
      if (gespeichert != null) sp.d['paperless.issuer'] = gespeichert;
      final a = Anmeldung(konf: const ServerKonf(server: 'https://p.test', issuer: 'https://s.test/application/o/paperless-app/'), client: MockClient((r) async => http.Response('', 200)), speicher: sp);
      expect(await a.wiederherstellen(), isFalse, reason: '$gespeichert');
      expect(a.token, isNull);
      expect(sp.d, isEmpty);
    }
  });

  test('Protokoll: Ausnahmen werden nur als Typ beschrieben, api_token wird bereinigt', () {
    expect(Protokoll.beschreibe(const FormatException('Inhalt: {"api_token":"geheim123"}')), 'FormatException');
    expect(Protokoll.beschreibe(StateError('Token abc')), 'StateError');
    expect(Protokoll.beschreibe(PlatformException(code: '-34018', message: 'Inhalt')), 'PlatformException(-34018)');
    expect(Protokoll.bereinigen('{"api_token":"geheim123456"} api_token=xyz987654'), isNot(contains('geheim123456')));
    expect(Protokoll.bereinigen('api_token=xyz987654'), isNot(contains('xyz987654')));
  });
}

class _Mem implements GeheimSpeicher {
  final Map<String, String> d = {};
  @override
  Future<String?> lesen(String k) async => d[k];
  @override
  Future<void> schreiben(String k, String? w) async => w == null ? d.remove(k) : d[k] = w;
}

class _Kaputt extends _Mem {
  bool kaputt = false;
  final List<String> versucht = [];
  @override
  Future<void> schreiben(String k, String? w) {
    if (w == null) versucht.add(k);
    return kaputt && w == null ? Future.error(StateError('Löschen scheitert')) : super.schreiben(k, w);
  }
}
