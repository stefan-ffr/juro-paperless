import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'anmeldung/anmeldung.dart';
import 'api/api.dart';
import 'app.dart';
import 'desktop/desktop_dienst.dart';
import 'konfiguration/konfiguration.dart';
import 'thema.dart';
import 'zustand.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  DesktopDienst? desktop;
  if (istDesktop) {
    desktop = DesktopDienst();
    // Zweite Instanz: die laufende zeigt ihr Fenster, diese endet.
    if (!await desktop.alleinStarten()) exit(0);
  }
  final anmeldung = Anmeldung(konf: const ServerKonf(server: '', issuer: ''));
  final zustand = AppZustand(anmeldung: anmeldung, api: PaperlessApi(anmeldung: anmeldung), desktop: desktop);
  runApp(JuroPaperlessApp(zustand: zustand));
  await desktop?.starten(args);
  await zustand.starten();
}
