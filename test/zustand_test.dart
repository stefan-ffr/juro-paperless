import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';
import 'package:juro_paperless/seiten/geruest.dart';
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
    final z2 = bauen(s, profilAntwort);
    await z2.starten();
    expect(z2.phase, Phase.bereit);
    expect(z2.profil!.name, 'u');
  });

  test('Menüpunkte ohne Recht oder nach 403 fehlen', () async {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test';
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
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test';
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
    final z2 = bauen(s, c);
    await z2.starten();
    expect(z2.stammdaten.tags.keys, [1]);
    await z2.konfBestaetigen(z2.konf.kopie(server: 'https://anderer.test'));
    expect(z2.stammdaten.tags, isEmpty);
    expect(z2.profil, isNull);
  });

  test('Späte Stammdaten nach dem Abmelden werden verworfen', () async {
    SharedPreferences.setMockInitialValues({'konfiguration': '{"server":"https://p.test","issuer":"https://s.test/o/x/"}'});
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test';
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
    final s = Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test';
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
    final z2 = bauen(Speicher()..d['paperless.api_token'] = 'tok'..d['paperless.server'] = 'https://p.test', c);
    await z2.starten();
    await z2.abmelden();
    expect(z2.fehler, isNull);
  });
}
