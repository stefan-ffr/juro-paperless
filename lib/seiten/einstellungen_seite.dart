import 'package:material_ui/material_ui.dart';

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
