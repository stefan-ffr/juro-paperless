import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import 'anmeldung/anmeldung.dart';
import 'api/api.dart';
import 'app.dart';
import 'desktop/desktop_dienst.dart';
import 'desktop/meldungen.dart';
import 'sync/ordner_sync.dart';
import 'sync/speicher.dart';
import 'konfiguration/konfiguration.dart';
import 'protokoll.dart';
import 'thema.dart';
import 'zustand.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Protokoll.info('Start Juro Paperless (${Platform.operatingSystem})');
  FlutterError.onError = (d) => Protokoll.fehler('Flutter-Fehler', d.exception, d.stack);
  PlatformDispatcher.instance.onError = (e, st) {
    Protokoll.fehler('Unbehandelter Fehler', e, st);
    return true;
  };
  DesktopDienst? desktop;
  if (istDesktop) {
    desktop = DesktopDienst();
    // Zweite Instanz: die laufende zeigt ihr Fenster, diese endet.
    if (!await Protokoll.schritt('Einzelinstanz', desktop.alleinStarten, limit: const Duration(seconds: 10)).catchError((_) => true)) exit(0);
  }
  final anmeldung = Anmeldung(konf: const ServerKonf(server: '', issuer: ''));
  final api = PaperlessApi(anmeldung: anmeldung);
  final meldungen = istDesktop ? MeldungsDienst() : null;
  late final AppZustand zustand;
  zustand = AppZustand(
    anmeldung: anmeldung,
    api: api,
    desktop: desktop,
    syncBauer: !istDesktop
        ? null
        : (konto) {
            final ordner = Directory(DesktopDienst.konfigOrdner())..createSync(recursive: true);
            return OrdnerSync(
              api: api,
              speicher: SyncSpeicher.datei('${ordner.path}${Platform.pathSeparator}sync.db'),
              konto: konto,
              besitztSpeicher: true,
              beiMeldung: (m) {
                // Nur Fehler und Übertragungen melden; «schon vorhanden» bleibt leise.
                if (m.fehler || m.text.contains('übertragen')) meldungen?.zeigen(m.fehler ? 'Synchronisation: Problem' : 'Juro Paperless', m.text);
              },
            );
          },
  );
  desktop?.trayPunkte.add((text: 'Synchronisation', tun: () => zustand.oeffneSeite.value = 'sync'));
  runApp(JuroPaperlessApp(zustand: zustand));
  // Die Anmeldung hängt von nichts anderem ab: Tray, Fenster, Autostart und
  // Mitteilungen laufen daneben, jeweils mit Zeitlimit, und halten den Start nie auf.
  if (desktop != null) {
    unawaited(Protokoll.schritt('Tray, Fenster, Autostart', () => desktop!.starten(args), limit: const Duration(seconds: 20)).catchError((_) {}));
  }
  await zustand.starten();
}
