import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../zustand.dart';
import 'upload_modell.dart';

/// Hochladen per Drag & Drop oder Dateiwahl.
class UploadSeite extends StatefulWidget {
  const UploadSeite({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  State<UploadSeite> createState() => _UploadSeiteState();
}

class _UploadSeiteState extends State<UploadSeite> {
  late final UploadModell _m = UploadModell(api: widget.zustand.api);
  bool _ueber = false;

  @override
  void dispose() {
    _m.dispose();
    super.dispose();
  }

  Future<void> _waehlen() async {
    final r = await FilePicker.pickFiles(dialogTitle: 'Dokumente zum Hochladen wählen');
    _m.hinzufuegen([for (final f in r) ?f.path]);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _m,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('Hochladen', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          DropTarget(
            onDragEntered: (_) => setState(() => _ueber = true),
            onDragExited: (_) => setState(() => _ueber = false),
            onDragDone: (d) {
              setState(() => _ueber = false);
              _m.hinzufuegen([for (final f in d.files) f.path]);
            },
            child: InkWell(
              onTap: _waehlen,
              child: Container(
                height: 160,
                decoration: BoxDecoration(
                  color: _ueber ? cs.primary.withValues(alpha: 0.1) : cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _ueber ? cs.primary : cs.outlineVariant, width: 2),
                ),
                child: const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.upload_file, size: 40), SizedBox(height: 8), Text('Dateien hierher ziehen oder klicken')])),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_m.posten.any((x) => x.status == UploadStatus.fertig || x.status == UploadStatus.fehler))
            Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _m.entfernenFertige, child: const Text('Erledigte entfernen'))),
          for (final x in _m.posten)
            Card(
              child: ListTile(
                leading: _symbol(x.status, cs),
                title: Text(x.name, overflow: TextOverflow.ellipsis),
                subtitle: Text(_text(x)),
              ),
            ),
        ],
      ),
    );
  }

  static String _text(UploadPosten x) => switch (x.status) {
        UploadStatus.wartet => 'Wartet',
        UploadStatus.laedtHoch => 'Wird hochgeladen …',
        UploadStatus.verarbeitet => 'Paperless verarbeitet das Dokument …',
        UploadStatus.fertig => 'Fertig${x.dokumentId == null ? '' : ' (Dokument ${x.dokumentId})'}',
        UploadStatus.fehler => x.meldung ?? 'Fehler',
      };

  static Widget _symbol(UploadStatus s, ColorScheme cs) => switch (s) {
        UploadStatus.fertig => Icon(Icons.check_circle_outline, color: cs.primary),
        UploadStatus.fehler => Icon(Icons.error_outline, color: cs.error),
        UploadStatus.wartet => const Icon(Icons.schedule),
        _ => const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      };
}
