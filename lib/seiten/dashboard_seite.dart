import 'package:material_ui/material_ui.dart';

import '../zustand.dart';

class DashboardSeite extends StatefulWidget {
  const DashboardSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  State<DashboardSeite> createState() => _DashboardSeiteState();
}

class _DashboardSeiteState extends State<DashboardSeite> {
  late final Future<String?> _version = widget.zustand.api.serverVersion().catchError((_) => null);

  @override
  Widget build(BuildContext context) {
    final z = widget.zustand;
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Übersicht', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(z.profil?.name ?? 'Nicht geladen'),
            subtitle: Text(z.profil == null ? 'Profil nicht verfügbar' : (z.profil!.superuser ? 'Superuser' : 'Benutzer')),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text(z.konf.server),
            subtitle: FutureBuilder<String?>(
              future: _version,
              builder: (_, s) => Text(s.connectionState != ConnectionState.done ? 'Verbinde …' : (s.data != null ? 'Paperless-ngx ${s.data}' : 'Version unbekannt')),
            ),
          ),
        ),
        if (z.fehler != null) Card(color: cs.errorContainer, child: ListTile(leading: const Icon(Icons.error_outline), title: Text(z.fehler!))),
      ],
    );
  }
}
