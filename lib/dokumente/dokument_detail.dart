import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../api/api.dart';
import '../zustand.dart';
import 'dokumente_seite.dart';

/// Vorschau (PDF) mit Angaben und Download.
class DokumentDetail extends StatefulWidget {
  const DokumentDetail({super.key, required this.zustand, required this.dokument, required this.zurueck});

  final AppZustand zustand;
  final Dokument dokument;
  final VoidCallback zurueck;

  @override
  State<DokumentDetail> createState() => _DokumentDetailState();
}

class _DokumentDetailState extends State<DokumentDetail> {
  String? _meldung;
  bool _laedt = false;
  late final Future<Uint8List> _vorschau = widget.zustand.api.vorschau(widget.dokument.id);
  late Dokument _d = widget.dokument;
  bool _bearbeiten = false;
  late final _titel = TextEditingController(text: _d.titel);
  late String _erstellt = _d.erstellt;
  late int? _korr = _d.korrespondent;
  late int? _typ = _d.typ;
  late final Set<int> _tags = {..._d.tags};

  @override
  void dispose() {
    _titel.dispose();
    super.dispose();
  }

  Future<void> _speichern() async {
    setState(() {
      _laedt = true;
      _meldung = null;
    });
    try {
      final neu = await widget.zustand.api.dokumentAendern(_d.id, aenderung(
        titel: _titel.text.trim(),
        erstellt: _erstellt,
        korrespondent: _korr,
        typ: _typ,
        tags: _tags,
      ));
      if (!mounted) return;
      setState(() {
        _d = neu;
        _bearbeiten = false;
        _meldung = 'Gespeichert.';
      });
    } catch (e) {
      if (mounted) setState(() => _meldung = fehlerText(e));
    } finally {
      if (mounted) setState(() => _laedt = false);
    }
  }

  Future<void> _datumWaehlen() async {
    final d = await showDatePicker(context: context, initialDate: DateTime.tryParse(_erstellt) ?? DateTime.now(), firstDate: DateTime(1900), lastDate: DateTime(2100));
    if (d != null) setState(() => _erstellt = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
  }

  Future<void> _download({required bool original}) async {
    final api = widget.zustand.api;
    setState(() {
      _laedt = true;
      _meldung = null;
    });
    try {
      final r = await api.herunterladen(widget.dokument.id, original: original);
      final name = _sicherer(r.name ?? '${widget.dokument.titel}.pdf');
      // Auf dem Desktop schreibt file_picker die Datei selbst.
      final ziel = await FilePicker.saveFile(dialogTitle: 'Speichern unter', fileName: name, bytes: Uint8List.fromList(r.bytes));
      if (ziel == null) return;
      if (mounted) setState(() => _meldung = 'Gespeichert: $ziel');
    } catch (e) {
      if (mounted) setState(() => _meldung = fehlerText(e));
    } finally {
      if (mounted) setState(() => _laedt = false);
    }
  }

  /// Dateiname ohne Pfadteile.
  static String _sicherer(String n) => n.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final sd = widget.zustand.stammdaten;
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: cs.surfaceContainerLow, border: Border(bottom: BorderSide(color: cs.outlineVariant))),
          child: Row(
            children: [
              IconButton(onPressed: widget.zurueck, icon: const Icon(Icons.arrow_back), tooltip: 'Zurück zur Liste'),
              Expanded(child: Text(d.titel, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium)),
              if (_laedt) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              if (widget.zustand.darf('change', 'document'))
                FilledButton.icon(
                  onPressed: _laedt ? null : (_bearbeiten ? _speichern : () => setState(() => _bearbeiten = true)),
                  icon: Icon(_bearbeiten ? Icons.save_outlined : Icons.edit_outlined, size: 18),
                  label: Text(_bearbeiten ? 'Speichern' : 'Bearbeiten'),
                ),
              if (_bearbeiten) TextButton(onPressed: _laedt ? null : () => setState(() => _bearbeiten = false), child: const Text('Abbrechen')),
              const SizedBox(width: 8),
              OutlinedButton.icon(onPressed: _laedt ? null : () => _download(original: false), icon: const Icon(Icons.download, size: 18), label: const Text('Herunterladen')),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _laedt ? null : () => _download(original: true), child: const Text('Original')),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 300,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: _bearbeiten ? _formular(sd) : [
                    _zeile('Erstellt', datumDe(d.erstellt)),
                    _zeile('Korrespondent', sd.korrespondent(d.korrespondent) ?? '–'),
                    _zeile('Dokumenttyp', sd.typ(d.typ) ?? '–'),
                    _zeile('Dateiname', d.dateiname ?? '–'),
                    if (d.seiten != null) _zeile('Seiten', '${d.seiten}'),
                    const SizedBox(height: 8),
                    TagReihe(tags: d.tags, stammdaten: sd),
                    if (_meldung != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_meldung!)),
                  ],
                ),
              ),
              VerticalDivider(width: 1, color: cs.outlineVariant),
              Expanded(
                child: FutureBuilder<Uint8List>(
                  future: _vorschau,
                  builder: (_, s) => s.hasData
                      ? PdfViewer.data(s.data!, sourceName: 'dokument-${d.id}')
                      : Center(child: s.hasError ? Text(fehlerText(s.error!)) : const CircularProgressIndicator()),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _formular(Stammdaten sd) => [
        TextField(controller: _titel, decoration: const InputDecoration(labelText: 'Titel')),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _datumWaehlen, icon: const Icon(Icons.event, size: 18), label: Text('Erstellt: ${datumDe(_erstellt)}')),
        const SizedBox(height: 12),
        _auswahl('Korrespondent', sd.korrespondenten, _korr, (v) => setState(() => _korr = v)),
        const SizedBox(height: 12),
        _auswahl('Dokumenttyp', sd.typen, _typ, (v) => setState(() => _typ = v)),
        const SizedBox(height: 12),
        const Text('Tags'),
        Wrap(spacing: 6, children: [
          for (final t in sd.tags.values)
            FilterChip(label: Text(t.name), selected: _tags.contains(t.id), onSelected: (an) => setState(() => an ? _tags.add(t.id) : _tags.remove(t.id))),
        ]),
        if (_meldung != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_meldung!)),
      ];

  Widget _auswahl(String name, Map<int, Eintrag> m, int? wert, void Function(int?) setze) => DropdownButtonFormField<int?>(
        initialValue: m.containsKey(wert) ? wert : null,
        decoration: InputDecoration(labelText: name),
        isExpanded: true,
        items: [const DropdownMenuItem<int?>(value: null, child: Text('–')), for (final e in m.values) DropdownMenuItem<int?>(value: e.id, child: Text(e.name))],
        onChanged: setze,
      );

  Widget _zeile(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          Text(v),
        ]),
      );
}

/// PATCH-Inhalt für Paperless: Titel, Datum, Korrespondent, Typ, Tags.
/// `null` bei Korrespondent oder Typ löscht die Zuordnung.
Map<String, Object?> aenderung({required String titel, required String erstellt, int? korrespondent, int? typ, required Set<int> tags}) => {
      'title': titel,
      'created': erstellt,
      'correspondent': korrespondent,
      'document_type': typ,
      'tags': (tags.toList()..sort()),
    };
