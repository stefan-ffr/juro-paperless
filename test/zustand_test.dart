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
}
