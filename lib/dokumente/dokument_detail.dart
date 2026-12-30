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
    final d = widget.dokument;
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
                  children: [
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

  Widget _zeile(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          Text(v),
        ]),
      );
}
