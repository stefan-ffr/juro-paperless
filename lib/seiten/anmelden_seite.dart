import 'package:material_ui/material_ui.dart';

import '../zustand.dart';

class AnmeldenSeite extends StatelessWidget {
  const AnmeldenSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: Image.asset('assets/app_icon.png', width: 72, height: 72, filterQuality: FilterQuality.medium)),
                  const SizedBox(height: 12),
                  Text('Juro Paperless', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 6),
                  Text(zustand.konf.server, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: zustand.beschaeftigt ? null : zustand.anmelden,
                    icon: zustand.beschaeftigt ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.login),
                    label: Text(zustand.beschaeftigt ? 'Warte auf den Browser …' : 'Im Browser anmelden'),
                  ),
                  if (zustand.fehler != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(zustand.fehler!, textAlign: TextAlign.center, style: TextStyle(color: cs.error))),
                  if (zustand.speicherWarnung != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(zustand.speicherWarnung!, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant))),
                  const SizedBox(height: 8),
                  TextButton(onPressed: zustand.beschaeftigt ? null : () => zustand.phaseEinrichten(), child: const Text('Server ändern')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
