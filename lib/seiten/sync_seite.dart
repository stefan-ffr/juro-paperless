import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../api/api.dart';
import '../sync/modelle.dart';
import '../sync/ordner_sync.dart';
import '../zustand.dart';

/// Seite «Synchronisation»: überwachte Ordner, Warteschlange, Meldungen.
class SyncSeite extends StatelessWidget {
  const SyncSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  Widget build(BuildContext context) {
    final s = zustand.sync;
    if (s == null) {
      return const Center(child: Text('Die Ordner-Synchronisation läuft nur in der Desktop-App.'));
    }
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => _Inhalt(sync: s, stammdaten: zustand.stammdaten),
    );
  }
}

class _Inhalt extends StatelessWidget {
  const _Inhalt({required this.sync, required this.stammdaten});

  final OrdnerSync sync;
  final Stammdaten stammdaten;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ordner = sync.ordner;
    final eintraege = sync.speicher.alle(sync.konto, limit: 100);
    final fehler = sync.zahlen[EintragStatus.fehler] ?? 0;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            Expanded(child: Text('Synchronisation', style: Theme.of(context).textTheme.headlineSmall)),
            OutlinedButton.icon(onPressed: sync.scannen, icon: const Icon(Icons.refresh, size: 18), label: const Text('Jetzt prüfen')),
            const SizedBox(width: 8),
            FilledButton.icon(onPressed: () => _bearbeiten(context, null), icon: const Icon(Icons.add, size: 18), label: const Text('Ordner hinzufügen')),
          ],
        ),
        const SizedBox(height: 4),
        Text(sync.statusText, style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 16),
        if (ordner.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Noch kein Ordner. Dateien, die in einem überwachten Ordner landen, werden automatisch nach Paperless übertragen.'))),
        for (final o in ordner)
          Card(
            child: ListTile(
              leading: Icon(o.netzlaufwerk ? Icons.lan_outlined : Icons.folder_outlined),
              title: Text(o.pfad, overflow: TextOverflow.ellipsis),
              subtitle: Text(_beschreibung(o)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Switch(value: o.aktiv, onChanged: (v) => sync.ordnerSpeichern(o.kopie(aktiv: v))),
                IconButton(icon: const Icon(Icons.edit_outlined), tooltip: 'Bearbeiten', onPressed: () => _bearbeiten(context, o)),
                IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Ordner entfernen', onPressed: () => _entfernen(context, o)),
              ]),
            ),
          ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text('Warteschlange', style: Theme.of(context).textTheme.titleMedium)),
          if (fehler > 0) TextButton.icon(onPressed: sync.fehlerErneut, icon: const Icon(Icons.replay, size: 18), label: const Text('Fehlgeschlagene erneut versuchen')),
        ]),
        if (eintraege.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nichts in der Warteschlange.')),
        for (final e in eintraege)
          ListTile(
            dense: true,
            leading: _symbol(e.status, cs),
            title: Text(p.basename(e.pfad), overflow: TextOverflow.ellipsis),
            subtitle: Text(_statusText(e)),
          ),
        if (sync.meldungen.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Meldungen', style: Theme.of(context).textTheme.titleMedium),
          for (final m in sync.meldungen.take(30))
            ListTile(
              dense: true,
              leading: Icon(m.fehler ? Icons.error_outline : Icons.info_outline, color: m.fehler ? cs.error : null, size: 18),
              title: Text(m.text),
              subtitle: Text('${m.zeit.hour.toString().padLeft(2, '0')}:${m.zeit.minute.toString().padLeft(2, '0')}'),
            ),
        ],
      ],
    );
  }

  String _beschreibung(OrdnerKonf o) {
    final teile = <String>[
      if (o.tags.isNotEmpty) 'Tags: ${o.tags.map(stammdaten.tag).join(', ')}',
      if (o.korrespondent != null) 'Korrespondent: ${stammdaten.korrespondent(o.korrespondent)}',
      'Danach: ${o.aktion.text}',
      if (o.netzlaufwerk) 'Netzlaufwerk (Abfrage im Takt)',
    ];
    return teile.join(' · ');
  }

  static String _statusText(SyncEintrag e) => switch (e.status) {
        EintragStatus.bereit => e.meldung ?? (e.versuche > 0 ? 'Neuer Versuch folgt' : 'Wartet auf Upload'),
        EintragStatus.hochgeladen => 'Paperless verarbeitet das Dokument …',
        EintragStatus.fertig => e.meldung ?? 'Übertragen (Dokument ${e.dokument})',
        EintragStatus.duplikat => e.meldung ?? 'Schon in Paperless vorhanden',
        EintragStatus.fehler => e.meldung ?? 'Fehler',
      };

  static Widget _symbol(EintragStatus s, ColorScheme cs) => switch (s) {
        EintragStatus.fertig => Icon(Icons.check_circle_outline, color: cs.primary, size: 20),
        EintragStatus.duplikat => const Icon(Icons.content_copy, size: 20),
        EintragStatus.fehler => Icon(Icons.error_outline, color: cs.error, size: 20),
        _ => const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
      };

  Future<void> _entfernen(BuildContext context, OrdnerKonf o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ordner entfernen?'),
        content: const Text('Der Ordner wird nicht mehr überwacht. Dateien bleiben unberührt; wartende Übertragungen dieses Ordners entfallen.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Entfernen'))],
      ),
    );
    if (ok == true) await sync.ordnerEntfernen(o.id);
  }

  Future<void> _bearbeiten(BuildContext context, OrdnerKonf? o) async {
    final neu = await showDialog<OrdnerKonf>(context: context, builder: (c) => _OrdnerDialog(start: o ?? const OrdnerKonf(pfad: ''), stammdaten: stammdaten));
    if (neu != null) await sync.ordnerSpeichern(neu);
  }
}

class _OrdnerDialog extends StatefulWidget {
  const _OrdnerDialog({required this.start, required this.stammdaten});

  final OrdnerKonf start;
  final Stammdaten stammdaten;

  @override
  State<_OrdnerDialog> createState() => _OrdnerDialogState();
}

class _OrdnerDialogState extends State<_OrdnerDialog> {
  late OrdnerKonf _k = widget.start;

  Future<void> _waehlen() async {
    final pfad = await FilePicker.pickDirectory(dialogTitle: 'Ordner wählen');
    if (pfad != null) setState(() => _k = _k.kopie(pfad: pfad.toFilePath()));
  }

  @override
  Widget build(BuildContext context) {
    final sd = widget.stammdaten;
    return AlertDialog(
      title: Text(widget.start.pfad.isEmpty ? 'Ordner hinzufügen' : 'Ordner bearbeiten'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(child: Text(_k.pfad.isEmpty ? 'Kein Ordner gewählt' : _k.pfad, overflow: TextOverflow.ellipsis)),
                OutlinedButton(onPressed: _waehlen, child: const Text('Wählen …')),
              ]),
              const SizedBox(height: 16),
              const Text('Tags (gelten immer, auch gegen die automatische Zuordnung)'),
              Wrap(spacing: 6, children: [
                for (final t in sd.tags.values)
                  FilterChip(
                    label: Text(t.name),
                    selected: _k.tags.contains(t.id),
                    onSelected: (an) => setState(() => _k = _k.kopie(tags: {..._k.tags}..toggle(t.id, an))),
                  ),
              ]),
              const SizedBox(height: 12),
              DropdownButtonFormField<int?>(
                initialValue: sd.korrespondenten.containsKey(_k.korrespondent) ? _k.korrespondent : null,
                decoration: const InputDecoration(labelText: 'Korrespondent'),
                isExpanded: true,
                items: [const DropdownMenuItem<int?>(value: null, child: Text('Automatisch')), for (final e in sd.korrespondenten.values) DropdownMenuItem<int?>(value: e.id, child: Text(e.name))],
                onChanged: (v) => setState(() => _k = _k.kopie(korrespondent: v)),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<AktionDanach>(
                initialValue: _k.aktion,
                decoration: const InputDecoration(labelText: 'Nach erfolgreicher Übertragung'),
                isExpanded: true,
                items: [for (final a in AktionDanach.values) DropdownMenuItem(value: a, child: Text(a.text))],
                onChanged: (v) => setState(() => _k = _k.kopie(aktion: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Netzlaufwerk'),
                subtitle: const Text('Ohne Dateisystem-Ereignisse, nur regelmässig abfragen.'),
                value: _k.netzlaufwerk,
                onChanged: (v) => setState(() => _k = _k.kopie(netzlaufwerk: v)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: _k.pfad.isEmpty ? null : () => Navigator.pop(context, _k), child: const Text('Speichern')),
      ],
    );
  }
}

extension on Set<int> {
  void toggle(int v, bool an) => an ? add(v) : remove(v);
}
