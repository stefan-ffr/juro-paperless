import 'package:material_ui/material_ui.dart';

import 'seiten/anmelden_seite.dart';
import 'seiten/einrichten_seite.dart';
import 'seiten/geruest.dart';
import 'seiten/start_seite.dart';
import 'thema.dart';
import 'zustand.dart';

class JuroPaperlessApp extends StatelessWidget {
  const JuroPaperlessApp({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Juro Paperless',
        debugShowCheckedModeBanner: false,
        locale: const Locale('de', 'CH'),
        supportedLocales: const [Locale('de', 'CH'), Locale('de')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: paperlessThema(Brightness.light),
        darkTheme: paperlessThema(Brightness.dark),
        home: ListenableBuilder(
          listenable: zustand,
          builder: (context, _) => switch (zustand.phase) {
            Phase.laden => const LadenSeite(),
            Phase.startfehler => StartFehlerSeite(zustand: zustand),
            Phase.einrichten => EinrichtenSeite(zustand: zustand),
            Phase.anmelden => AnmeldenSeite(zustand: zustand),
            // Neue Sitzung = neues Gerüst: Listen, Filter und Uploads des alten Kontos fallen weg.
            Phase.bereit => Geruest(key: ValueKey(zustand.anmeldung.sitzung), zustand: zustand),
          },
        ),
      );
}
