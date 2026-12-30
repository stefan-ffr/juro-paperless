import 'package:material_ui/material_ui.dart';

import '../api/api.dart';
import '../zustand.dart';
import 'dokument_detail.dart';
import 'dokumente_modell.dart';
import 'filterleiste.dart';

/// Dokumentliste als Karten oder Tabelle mit Filterleiste (wie die Weboberfläche).
class DokumenteSeite extends StatefulWidget {
  const DokumenteSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  State<DokumenteSeite> createState() => _DokumenteSeiteState();
}

class _DokumenteSeiteState extends State<DokumenteSeite> {
  late final DokumenteModell _m = DokumenteModell(api: widget.zustand.api, beiVerboten: () => widget.zustand.alsVerbotenMerken('document'));
  Dokument? _offen;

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

  @override
  Widget build(BuildContext context) {
    final offen = _offen;
    if (offen != null) {
      return DokumentDetail(zustand: widget.zustand, dokument: offen, zurueck: () => setState(() => _offen = null));
    }
    return ListenableBuilder(
      listenable: Listenable.merge([_m, widget.zustand]),
      builder: (context, _) {
        final sd = widget.zustand.stammdaten;
        return Column(
          children: [
            Filterleiste(modell: _m, stammdaten: sd),
            Expanded(
              child: _m.fehler != null
                  ? Center(child: Text(_m.fehler!, style: TextStyle(color: Theme.of(context).colorScheme.error)))
                  : _m.dokumente.isEmpty && !_m.laedt
                      ? const Center(child: Text('Keine Dokumente gefunden.'))
                      : (_m.tabelle ? _tabelle(sd) : _karten(sd)),
            ),
            _fuss(context),
          ],
        );
      },
    );
  }

  Widget _fuss(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
        child: Row(
          children: [
            Text('${_m.gesamt} Dokumente'),
            if (_m.laedt) const Padding(padding: EdgeInsets.only(left: 12), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
            const Spacer(),
            IconButton(onPressed: _m.seite > 1 ? () => _m.seiteSetzen(_m.seite - 1) : null, icon: const Icon(Icons.chevron_left), tooltip: 'Vorherige Seite'),
            Text('Seite ${_m.seite} von ${_m.seitenZahl}'),
            IconButton(onPressed: _m.seite < _m.seitenZahl ? () => _m.seiteSetzen(_m.seite + 1) : null, icon: const Icon(Icons.chevron_right), tooltip: 'Nächste Seite'),
          ],
        ),
      );

  Widget _karten(Stammdaten sd) => GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 320, mainAxisExtent: 250, crossAxisSpacing: 12, mainAxisSpacing: 12),
        itemCount: _m.dokumente.length,
        itemBuilder: (_, i) => DokumentKarte(api: widget.zustand.api, dokument: _m.dokumente[i], stammdaten: sd, onTap: () => setState(() => _offen = _m.dokumente[i])),
      );

  Widget _tabelle(Stammdaten sd) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                showCheckboxColumn: false,
                columns: const [
                  DataColumn(label: Text('Titel')),
                  DataColumn(label: Text('Korrespondent')),
                  DataColumn(label: Text('Dokumenttyp')),
                  DataColumn(label: Text('Tags')),
                  DataColumn(label: Text('Erstellt')),
                ],
                rows: [
                  for (final d in _m.dokumente)
                    DataRow(
                      onSelectChanged: (_) => setState(() => _offen = d),
                      cells: [
                        DataCell(ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: Text(d.titel, overflow: TextOverflow.ellipsis))),
                        DataCell(Text(sd.korrespondent(d.korrespondent) ?? '')),
                        DataCell(Text(sd.typ(d.typ) ?? '')),
                        DataCell(TagReihe(tags: d.tags, stammdaten: sd)),
                        DataCell(Text(datumDe(d.erstellt))),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      );
}

String datumDe(String iso) {
  final t = iso.split('-');
  return t.length == 3 ? '${t[2]}.${t[1]}.${t[0]}' : iso;
}

/// Farbige Tag-Kapseln wie in der Weboberfläche.
class TagReihe extends StatelessWidget {
  const TagReihe({super.key, required this.tags, required this.stammdaten});

  final List<int> tags;
  final Stammdaten stammdaten;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 4, runSpacing: 4, children: [for (final t in tags) TagKapsel(name: stammdaten.tag(t), farbe: stammdaten.tags[t]?.farbe)]);
}

Color farbeAus(String? hex, Color vorgabe) {
  if (hex == null) return vorgabe;
  final h = hex.replaceFirst('#', '');
  final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
  return v == null ? vorgabe : Color(v);
}

class TagKapsel extends StatelessWidget {
  const TagKapsel({super.key, required this.name, this.farbe});

  final String name;
  final String? farbe;

  @override
  Widget build(BuildContext context) {
    final bg = farbeAus(farbe, Theme.of(context).colorScheme.primary);
    final text = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark ? Colors.white : Colors.black;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(name, style: TextStyle(color: text, fontSize: 12)),
    );
  }
}

class DokumentKarte extends StatelessWidget {
  const DokumentKarte({super.key, required this.api, required this.dokument, required this.stammdaten, required this.onTap});

  final PaperlessApi api;
  final Dokument dokument;
  final Stammdaten stammdaten;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final k = stammdaten.korrespondent(dokument.korrespondent);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Image.network(
                api.vorlageUrl(dokument.id).toString(),
                headers: api.bildKoepfe(),
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                errorBuilder: (_, _, _) => Container(color: cs.surfaceContainerHighest, child: const Icon(Icons.description_outlined, size: 40)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(dokument.titel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text([?k, datumDe(dokument.erstellt)].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                  const SizedBox(height: 4),
                  SizedBox(height: 22, child: ClipRect(child: TagReihe(tags: dokument.tags, stammdaten: stammdaten))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
