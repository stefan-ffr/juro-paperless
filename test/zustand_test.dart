import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';
import 'package:juro_paperless/seiten/geruest.dart';
import 'package:juro_paperless/protokoll.dart';
import 'package:juro_paperless/zustand.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Speicher implements GeheimSpeicher {
  final Map<String, String> d = {};
  @override
  Future<String?> lesen(String k) async => d[k];
  @override
  Future<void> schreiben(String k, String? w) async => w == null ? d.remove(k) : d[k] = w;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppZustand bauen(Speicher s, MockClient c) {
    final a = Anmeldung(konf: const ServerKonf(server: '', issuer: ''), client: c, speicher: s);
    return AppZustand(
      anmeldung: a,
      api: PaperlessApi(anmeldung: a, client: c),
      konfSpeicher: KonfSpeicher(vorgabe: () async => '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'),
    );
  }

  final profilAntwort = MockClient((r) async => http.Response(jsonEncode({'user': {'id': 1, 'username': 'u'}, 'permissions': ['view_document']}), 200));

  test('Erststart zeigt den Einrichten-Dialog mit der Vorgabe', () async {
    SharedPreferences.setMockInitialValues({});
    final z = bauen(Speicher(), profilAntwort);
    await z.starten();
    expect(z.phase, Phase.einrichten);
    expect(z.konf.server, 'https://p.test');
  });

  test('bestätigte Konfiguration ohne Token führt zur Anmeldung, mit Token ins Gerüst', () async {
    SharedPreferences.setMockInitialValues({});
    final s = Speicher();
    final z = bauen(s, profilAntwort);
    await z.starten();
    await z.konfBestaetigen(z.konf);
    expect(z.phase, Phase.anmelden);

    s.d['paperless.api_token'] = 'tok';
    s.d['paperless.server'] = 'https://p.test';
    s.d['paperless.issuer'] = 'https://s.test/o/x/';
    final z2 = bauen(s, profilAntwort);
    await z2.starten();
    expect(z2.phase, Phase.bereit);
    expect(z2.profil!.name, 'u');
  });

  test('Menüpunkte ohne Recht oder nach 403 fehlen', () async {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/o/x/';
    final z = bauen(s, profilAntwort);
    await z.starten();
    expect(z.darf('view', 'document'), isTrue);
    expect(z.darf('view', 'workflow'), isFalse);
    z.alsVerbotenMerken('document');
    expect(z.darf('view', 'document'), isFalse);
    expect(sichtbareIds(z), contains('dashboard'));
  });

  test('Stammdaten und Profil verschwinden bei Abmelden und Konfigurationswechsel', () async {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/o/x/';
    final c = MockClient((r) async {
      if (r.url.path.endsWith('/tags/')) return http.Response(jsonEncode({'next': null, 'results': [{'id': 1, 'name': 'Bank'}]}), 200);
      if (r.url.path.contains('ui_settings')) return http.Response(jsonEncode({'user': {'id': 1, 'username': 'u'}, 'permissions': []}), 200);
      return http.Response(jsonEncode({'next': null, 'results': []}), 200);
    });
    final z = bauen(s, c);
    await z.starten();
    expect(z.stammdaten.tags.keys, [1]);
    await z.abmelden();
    expect(z.stammdaten.tags, isEmpty);
    expect(z.profil, isNull);

    s.d['paperless.api_token'] = 'tok';
    s.d['paperless.server'] = 'https://p.test';
    s.d['paperless.issuer'] = 'https://s.test/o/x/';
    final z2 = bauen(s, c);
    await z2.starten();
    expect(z2.stammdaten.tags.keys, [1]);
    await z2.konfBestaetigen(z2.konf.kopie(server: 'https://anderer.test'));
    expect(z2.stammdaten.tags, isEmpty);
    expect(z2.profil, isNull);
  });

  test('Späte Stammdaten nach dem Abmelden werden verworfen', () async {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/o/x/';
    final tor = Completer<void>();
    final c = MockClient((r) async {
      if (r.url.path.contains('ui_settings')) return http.Response(jsonEncode({'user': {'id': 1, 'username': 'u'}, 'permissions': []}), 200);
      await tor.future;
      return http.Response(jsonEncode({'next': null, 'results': [{'id': 1, 'name': 'Altes Konto'}]}), 200);
    });
    final z = bauen(s, c);
    final start = z.starten();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await z.abmelden();
    tor.complete();
    await start;
    expect(z.stammdaten.tags, isEmpty);
    expect(z.phase, Phase.anmelden);
  });

  test('Token abgelaufen und nicht erneuerbar: zurück zur Anmeldung mit Hinweis', () async {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/o/x/';
    final c = MockClient((r) async {
      if (r.url.path.contains('ui_settings') || r.url.path.endsWith('/tags/') || r.url.path.contains('correspondents') || r.url.path.contains('document_types')) {
        return http.Response(jsonEncode({'user': {'id': 1, 'username': 'u'}, 'permissions': [], 'next': null, 'results': []}), 200);
      }
      return http.Response('{}', 401);
    });
    final z = bauen(s, c);
    await z.starten();
    expect(z.phase, Phase.bereit);
    await expectLater(z.api.get('documents/'), throwsA(isA<NichtAngemeldet>()));
    expect(z.phase, Phase.anmelden);
    expect(z.fehler, contains('abgelaufen'));
    expect(s.d, isEmpty);

    // Bewusstes Abmelden zeigt keinen Fehler.
    final z2 = bauen(Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test'..d['paperless.issuer'] = 'https://s.test/o/x/', c);
    await z2.starten();
    await z2.abmelden();
    expect(z2.fehler, isNull);
  });

  test('Schlüsselspeicher wirft: Fehlerbildschirm statt Dauer-Spinner, «Erneut versuchen» geht', () async {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    final kaputt = Speicher();
    final kk = _KaputterSpeicher(kaputt);
    final a = Anmeldung(konf: const ServerKonf(server: '', issuer: ''), client: profilAntwort, speicher: kk);
    final z = AppZustand(
      anmeldung: a,
      api: PaperlessApi(anmeldung: a, client: profilAntwort),
      konfSpeicher: KonfSpeicher(vorgabe: () async => '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'),
    );
    await z.starten();
    expect(z.phase, Phase.startfehler);
    expect(z.startFehler, isNotEmpty);
    kaputt.d['paperless.api_token'] = 'tok';
    kaputt.d['paperless.server'] = 'https://p.test';
    kaputt.d['paperless.issuer'] = 'https://s.test/o/x/';
    kk.kaputt = false;
    await z.starten();
    expect(z.phase, Phase.bereit);
  });

  test('Hängender Schlüsselspeicher: nach dem Zeitlimit Fehlerbildschirm', () {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    fakeAsync((t) {
      final a = Anmeldung(konf: const ServerKonf(server: '', issuer: ''), client: profilAntwort, speicher: _HaengenderSpeicher());
      final z = AppZustand(
        anmeldung: a,
        api: PaperlessApi(anmeldung: a, client: profilAntwort),
        konfSpeicher: KonfSpeicher(vorgabe: () async => '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'),
      );
      z.starten();
      t.elapse(const Duration(seconds: 60));
      expect(z.phase, Phase.startfehler);
      expect(z.startFehler, contains('zu lange'));
    });
  });

  test('Protokoll: Tokens und JWTs werden unkenntlich gemacht', () {
    final t = Protokoll.bereinigen('Authorization: Token abcdef1234567890 und eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.c2lnbmF0dXJl code=abc123&state=x access_token":"geheimwert123"');
    expect(t, isNot(contains('abcdef1234567890')));
    expect(t, isNot(contains('eyJhbGci')));
    expect(t, isNot(contains('abc123')));
    expect(t, isNot(contains('geheimwert123')));
    expect(t, contains('state=x'));
  });
}

class _KaputterSpeicher implements GeheimSpeicher {
  _KaputterSpeicher(this.innen);
  final Speicher innen;
  bool kaputt = true;
  @override
  Future<String?> lesen(String k) async => kaputt ? throw StateError('Schlüsselbund kaputt') : innen.lesen(k);
  @override
  Future<void> schreiben(String k, String? w) => innen.schreiben(k, w);
}

class _HaengenderSpeicher implements GeheimSpeicher {
  @override
  Future<String?> lesen(String k) => Completer<String?>().future;
  @override
  Future<void> schreiben(String k, String? w) async {}
}
