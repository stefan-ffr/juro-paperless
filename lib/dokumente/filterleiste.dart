import 'package:material_ui/material_ui.dart';

import '../api/api.dart';
import 'dokumente_modell.dart';

/// Filterleiste wie in der Weboberfläche: Suche, Tags, Korrespondent, Typ,
/// Datum, Sortierung, Ansicht.
class Filterleiste extends StatefulWidget {
  const Filterleiste({super.key, required this.modell, required this.stammdaten});

  final DokumenteModell modell;
  final Stammdaten stammdaten;

  @override
  State<Filterleiste> createState() => _FilterleisteState();
}

class _FilterleisteState extends State<Filterleiste> {
  late final _suche = TextEditingController(text: widget.modell.filter.suche);

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  DokumentFilter get _f => widget.modell.filter;
  void _setze(DokumentFilter f) => widget.modell.filterSetzen(f);

  Future<void> _datum(bool von) async {
    final aktuell = DateTime.tryParse((von ? _f.von : _f.bis) ?? '') ?? DateTime.now();
    final d = await showDatePicker(context: context, initialDate: aktuell, firstDate: DateTime(1970), lastDate: DateTime(2100));
    if (d == null) return;
    final iso = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    _setze(von ? _f.kopie(von: iso) : _f.kopie(bis: iso));
  }

  @override
  Widget build(BuildContext context) {
    final sd = widget.stammdaten;
    final f = _f;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLow, border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 260,
            child: TextField(
              controller: _suche,
              decoration: InputDecoration(
                hintText: 'Volltextsuche',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: f.suche.isEmpty ? null : IconButton(icon: const Icon(Icons.close, size: 16), onPressed: () {
                  _suche.clear();
                  _setze(f.kopie(suche: ''));
                }),
              ),
              onSubmitted: (v) => _setze(f.kopie(suche: v.trim())),
            ),
          ),
          PopupMenuButton<int>(
            tooltip: 'Tags',
            child: Chip(avatar: const Icon(Icons.sell_outlined, size: 16), label: Text(f.tags.isEmpty ? 'Tags' : 'Tags (${f.tags.length})')),
            itemBuilder: (_) => [
              for (final t in sd.tags.values)
                CheckedPopupMenuItem<int>(value: t.id, checked: f.tags.contains(t.id), child: Text(t.name)),
            ],
            onSelected: (id) => _setze(f.kopie(tags: {...f.tags}..toggle(id))),
          ),
          _auswahl('Korrespondent', sd.korrespondenten, f.korrespondent, (v) => _setze(f.kopie(korrespondent: v))),
          _auswahl('Dokumenttyp', sd.typen, f.typ, (v) => _setze(f.kopie(typ: v))),
          ActionChip(avatar: const Icon(Icons.event, size: 16), label: Text(f.von == null ? 'Von' : 'Von ${f.von}'), onPressed: () => _datum(true)),
          ActionChip(avatar: const Icon(Icons.event, size: 16), label: Text(f.bis == null ? 'Bis' : 'Bis ${f.bis}'), onPressed: () => _datum(false)),
          if (f.von != null || f.bis != null) IconButton(onPressed: () => _setze(f.kopie(von: null, bis: null)), icon: const Icon(Icons.event_busy, size: 18), tooltip: 'Datum zurücksetzen'),
          DropdownButton<String>(
            value: f.sortierung,
            underline: const SizedBox.shrink(),
            items: const [
              DropdownMenuItem(value: '-created', child: Text('Neueste zuerst')),
              DropdownMenuItem(value: 'created', child: Text('Älteste zuerst')),
              DropdownMenuItem(value: 'title', child: Text('Titel A–Z')),
              DropdownMenuItem(value: '-added', child: Text('Zuletzt hinzugefügt')),
            ],
            onChanged: (v) => v == null ? null : _setze(f.kopie(sortierung: v)),
          ),
          if (!f.leer)
            TextButton.icon(
              onPressed: () {
                _suche.clear();
                _setze(DokumentFilter(sortierung: f.sortierung));
              },
              icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
              label: const Text('Filter löschen'),
            ),
          IconButton(
            onPressed: widget.modell.ansichtWechseln,
            icon: Icon(widget.modell.tabelle ? Icons.grid_view : Icons.table_rows_outlined),
            tooltip: widget.modell.tabelle ? 'Als Karten' : 'Als Tabelle',
          ),
        ],
      ),
    );
  }

  Widget _auswahl(String name, Map<int, Eintrag> m, int? wert, void Function(int?) setze) => PopupMenuButton<int>(
        tooltip: name,
        child: Chip(label: Text(wert == null ? name : (m[wert]?.name ?? '#$wert'))),
        itemBuilder: (_) => [
          PopupMenuItem<int>(value: -1, child: Text('Alle')),
          for (final e in m.values) PopupMenuItem<int>(value: e.id, child: Text(e.name)),
        ],
        onSelected: (id) => setze(id == -1 ? null : id),
      );
}

extension on Set<int> {
  void toggle(int v) => contains(v) ? remove(v) : add(v);
}
