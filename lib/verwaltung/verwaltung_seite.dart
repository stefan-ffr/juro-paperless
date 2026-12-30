import 'package:material_ui/material_ui.dart';

import '../zustand.dart';
import 'verwaltung_modell.dart';

/// Ressourcen, die das Konto sehen darf.
List<Ressource> sichtbareRessourcen(AppZustand z) => [for (final r in ressourcen) if (z.darf('view', r.modell)) r];

class VerwaltungSeite extends StatelessWidget {
  const VerwaltungSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: zustand,
      builder: (context, _) {
        final liste = sichtbareRessourcen(zustand);
        if (liste.isEmpty) return const Center(child: Text('Keine Verwaltungsrechte.'));
        return DefaultTabController(
          key: ValueKey(liste.map((r) => r.id).join(',')),
          length: liste.length,
          child: Column(
            children: [
              TabBar(isScrollable: true, tabs: [for (final r in liste) Tab(text: r.titel)]),
              Expanded(child: TabBarView(children: [for (final r in liste) RessourcenListe(zustand: zustand, ressource: r)])),
            ],
          ),
        );
      },
    );
  }
}

class RessourcenListe extends StatefulWidget {
  const RessourcenListe({super.key, required this.zustand, required this.ressource});

  final AppZustand zustand;
  final Ressource ressource;

  @override
  State<RessourcenListe> createState() => _RessourcenListeState();
}

class _RessourcenListeState extends State<RessourcenListe> {
  late final VerwaltungsModell _m = VerwaltungsModell(api: widget.zustand.api, ressource: widget.ressource, beiVerboten: widget.zustand.alsVerbotenMerken);

  @override
  void initState() {
    super.initState();
    _m.laden();
  }

  @override
  void dispose() {
    _m.dispose();
    super.dispose();
  }

  Future<String?> _frage(String titel, {String start = ''}) {
    final c = TextEditingController(text: start);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titel),
        content: TextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Speichern')),
        ],
      ),
    );
  }

  Future<bool> _bestaetigen(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Wirklich löschen?'),
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Löschen')),
          ],
        ),
      ) ??
      false;

  void _fehler(String? f) {
    if (f != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(f)));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.ressource;
    final z = widget.zustand;
    return ListenableBuilder(
      listenable: _m,
      builder: (context, _) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Text('${_m.eintraege.length} Einträge'),
                  const Spacer(),
                  IconButton(tooltip: 'Neu laden', onPressed: _m.laden, icon: const Icon(Icons.refresh)),
                  if (r.anlegen && z.darf('add', r.modell))
                    FilledButton.icon(
                      onPressed: () async {
                        final n = await _frage('Neu: ${r.titel}');
                        if (n != null && n.isNotEmpty) _fehler(await _m.anlegen(n));
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Neu'),
                    ),
                ],
              ),
            ),
            if (_m.fehler != null) Padding(padding: const EdgeInsets.all(12), child: Text(_m.fehler!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            if (_m.laedt) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                children: [
                  for (final e in _m.eintraege)
                    ListTile(
                      title: Text(_m.anzeige(e)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (r.schalter != null && z.darf('change', r.modell))
                            Switch(value: e[r.schalter] == true, onChanged: (v) async => _fehler(await _m.schalten((e['id'] as num).toInt(), v))),
                          if (r.umbenennen && z.darf('change', r.modell))
                            IconButton(
                              tooltip: 'Umbenennen',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () async {
                                final n = await _frage('Umbenennen', start: '${e[r.nameFeld]}');
                                if (n != null && n.isNotEmpty) _fehler(await _m.umbenennen((e['id'] as num).toInt(), n));
                              },
                            ),
                          if (z.darf('delete', r.modell))
                            IconButton(
                              tooltip: 'Löschen',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                if (await _bestaetigen('«${_m.anzeige(e)}» wird in Paperless gelöscht.')) _fehler(await _m.loeschen((e['id'] as num).toInt()));
                              },
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
