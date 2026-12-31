import 'package:material_ui/material_ui.dart';

import '../protokoll.dart';
import '../thema.dart';
import '../zustand.dart';
import 'einrichten_seite.dart';

class EinstellungenSeite extends StatelessWidget {
  const EinstellungenSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  Widget build(BuildContext context) {
    final d = zustand.desktop;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Einstellungen', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        if (zustand.speicherWarnung != null) Card(child: ListTile(leading: const Icon(Icons.warning_amber_outlined), title: Text(zustand.speicherWarnung!))),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: KonfFormular(start: zustand.konf, knopf: 'Speichern', speichern: zustand.konfBestaetigen),
          ),
        ),
        if (istDesktop && d != null)
          Card(
            child: ValueListenableBuilder<bool>(
              valueListenable: d.autostart,
              builder: (_, an, _) => SwitchListTile(
                title: const Text('Beim Anmelden starten'),
                subtitle: const Text('Startet im Tray, damit die Ordner-Synchronisation läuft.'),
                value: an,
                onChanged: d.autostartSetzen,
              ),
            ),
          ),
        Card(
          child: Builder(
            builder: (context) => ListTile(
              leading: const Icon(Icons.verified_user_outlined),
              title: const Text('Anmeldung prüfen'),
              subtitle: Text('${zustand.profil?.name ?? '-'} (Benutzer-ID ${zustand.profil?.id ?? '-'}) auf ${zustand.konf.server}'),
              onTap: () async {
                final m = ScaffoldMessenger.of(context);
                try {
                  final pr = await zustand.api.profil();
                  m.showSnackBar(SnackBar(content: Text('Der Token gehört zu «${pr.name}» (ID ${pr.id}${pr.superuser ? ', Superuser' : ''}).')));
                } catch (e) {
                  m.showSnackBar(SnackBar(content: Text('Prüfung fehlgeschlagen: $e')));
                }
              },
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.article_outlined),
            title: const Text('Log öffnen'),
            subtitle: Text(Protokoll.pfad),
            onTap: Protokoll.oeffnen,
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Abmelden'),
            subtitle: Text(zustand.profil?.name ?? ''),
            onTap: zustand.abmelden,
          ),
        ),
      ],
    );
  }
}
