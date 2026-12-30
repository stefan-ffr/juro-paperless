import 'package:material_ui/material_ui.dart';

import '../konfiguration/konfiguration.dart';
import '../zustand.dart';

/// Erststart: Server und Anmeldedienst bestätigen oder ändern.
class EinrichtenSeite extends StatelessWidget {
  const EinrichtenSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: KonfFormular(
                  start: zustand.konf,
                  titel: 'Willkommen bei Juro Paperless',
                  hinweis: 'Bitte prüfen Sie, mit welchem Paperless-Server sich die App verbindet. Die Werte lassen sich später unter «Einstellungen» ändern.',
                  knopf: 'Weiter',
                  speichern: zustand.konfBestaetigen,
                ),
              ),
            ),
          ),
        ),
      );
}

/// Formular für [ServerKonf]; auch in den Einstellungen verwendet.
class KonfFormular extends StatefulWidget {
  const KonfFormular({super.key, required this.start, required this.knopf, required this.speichern, this.titel, this.hinweis});

  final ServerKonf start;
  final String knopf;
  final String? titel;
  final String? hinweis;
  final Future<void> Function(ServerKonf) speichern;

  @override
  State<KonfFormular> createState() => _KonfFormularState();
}

class _KonfFormularState extends State<KonfFormular> {
  late final _server = TextEditingController(text: widget.start.server);
  late final _issuer = TextEditingController(text: widget.start.issuer);
  late final _client = TextEditingController(text: widget.start.clientId);
  String? _fehler;

  @override
  void dispose() {
    _server.dispose();
    _issuer.dispose();
    _client.dispose();
    super.dispose();
  }

  Future<void> _los() async {
    final k = widget.start.kopie(server: _server.text.trim(), issuer: _issuer.text.trim(), clientId: _client.text.trim());
    if (k.serverUri == null) return setState(() => _fehler = 'Die Serveradresse muss mit https:// beginnen.');
    if (k.issuerUri == null) return setState(() => _fehler = 'Der Issuer muss eine https-Adresse sein (…/application/o/<name>/).');
    if (k.clientId.isEmpty) return setState(() => _fehler = 'Die Client-ID fehlt.');
    setState(() => _fehler = null);
    await widget.speichern(k);
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.titel != null) Text(widget.titel!, style: Theme.of(context).textTheme.headlineSmall),
          if (widget.hinweis != null) ...[const SizedBox(height: 8), Text(widget.hinweis!)],
          const SizedBox(height: 16),
          TextField(controller: _server, decoration: const InputDecoration(labelText: 'Paperless-Server', hintText: 'https://paperless.example.org')),
          const SizedBox(height: 12),
          TextField(
            controller: _issuer,
            decoration: const InputDecoration(labelText: 'Issuer der Anmeldung (authentik)', hintText: 'https://authentik.example.org/application/o/paperless-app/'),
          ),
          const SizedBox(height: 12),
          TextField(controller: _client, decoration: const InputDecoration(labelText: 'Client-ID')),
          if (_fehler != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_fehler!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          const SizedBox(height: 20),
          Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: _los, child: Text(widget.knopf))),
        ],
      );
}
