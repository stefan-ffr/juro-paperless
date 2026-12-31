import 'package:material_ui/material_ui.dart';

import '../protokoll.dart';
import '../zustand.dart';

/// Während des Starts: Fortschritt, nach einigen Sekunden mit Zugang zum Log.
class LadenSeite extends StatelessWidget {
  const LadenSeite({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 20),
              const Text('Juro Paperless startet …'),
              const SizedBox(height: 8),
              TextButton(onPressed: Protokoll.oeffnen, child: const Text('Log öffnen')),
            ],
          ),
        ),
      );
}

/// Der Start ist gescheitert oder hat zu lange gedauert.
class StartFehlerSeite extends StatelessWidget {
  const StartFehlerSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(Icons.error_outline, size: 44, color: cs.error),
                  const SizedBox(height: 12),
                  Text('Der Start ist nicht gelungen', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  Text(zustand.startFehler ?? 'Unbekannter Fehler', textAlign: TextAlign.center),
                  const SizedBox(height: 6),
                  Text('Prüfen Sie die Verbindung (Server nur im Netz oder per VPN erreichbar).', textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 20),
                  FilledButton(onPressed: zustand.starten, child: const Text('Erneut versuchen')),
                  const SizedBox(height: 8),
                  OutlinedButton(onPressed: Protokoll.oeffnen, child: const Text('Log öffnen')),
                  TextButton(onPressed: zustand.phaseEinrichten, child: const Text('Server ändern')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
