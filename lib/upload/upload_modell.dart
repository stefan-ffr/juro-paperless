import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../api/api.dart';
import '../api/aufgaben.dart';

enum UploadStatus { wartet, laedtHoch, verarbeitet, fertig, fehler }

class UploadPosten {
  UploadPosten(this.pfad) : name = p.basename(pfad);

  final String pfad;
  final String name;
  UploadStatus status = UploadStatus.wartet;
  String? meldung;
  int? dokumentId;
}

/// Hochladen aus der Oberfläche (Drag & Drop, Dateiwahl): nacheinander, mit
/// Aufgabenstatus aus Paperless.
class UploadModell extends ChangeNotifier {
  UploadModell({required this.api, this.pause = const Duration(seconds: 2)}) : _sitzung = api.anmeldung.sitzung;

  final PaperlessApi api;
  final Duration pause;
  final List<UploadPosten> posten = [];
  bool _laeuft = false;

  /// Uploads gehören zum Konto der Sitzung, in der sie angelegt wurden. Nach
  /// Abmelden oder Kontowechsel (und nach dispose) wird nichts mehr
  /// hochgeladen.
  final int _sitzung;
  bool _verworfen = false;

  bool get _veraltet => _verworfen || _sitzung != api.anmeldung.sitzung;

  @override
  void dispose() {
    _verworfen = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_verworfen) super.notifyListeners();
  }

  /// Optionale Vorgaben für alle neuen Uploads.
  Set<int> tags = {};
  int? korrespondent;
  int? typ;

  void hinzufuegen(Iterable<String> pfade) {
    for (final pfad in pfade) {
      posten.add(UploadPosten(pfad));
    }
    notifyListeners();
    _abarbeiten();
  }

  void entfernenFertige() {
    posten.removeWhere((x) => x.status == UploadStatus.fertig || x.status == UploadStatus.fehler);
    notifyListeners();
  }

  Future<void> _abarbeiten() async {
    if (_laeuft) return;
    _laeuft = true;
    try {
      while (true) {
        if (_veraltet) break;
        final n = posten.where((x) => x.status == UploadStatus.wartet).firstOrNull;
        if (n == null) break;
        await _einzeln(n);
      }
    } finally {
      _laeuft = false;
    }
  }

  Future<void> _einzeln(UploadPosten x) async {
    x.status = UploadStatus.laedtHoch;
    notifyListeners();
    try {
      if (_veraltet) throw const ApiFehler(401, 'Abgebrochen: Konto gewechselt oder abgemeldet.');
      final id = await api.hochladen(x.pfad, tags: tags, korrespondent: korrespondent, typ: typ);
      x.status = UploadStatus.verarbeitet;
      notifyListeners();
      final a = await aufgabeAbwarten(api, id, pause: pause, abbrechen: () => _veraltet);
      if (a.status == AufgabenStatus.erfolg) {
        x.status = UploadStatus.fertig;
        x.dokumentId = a.dokumentId;
      } else {
        x.status = UploadStatus.fehler;
        x.meldung = _lesbar(a.meldung);
      }
    } catch (e) {
      x.status = UploadStatus.fehler;
      x.meldung = fehlerText(e);
    }
    notifyListeners();
  }

  /// Paperless meldet Duplikate usw. auf Englisch; kurze Übersetzung der
  /// häufigsten Fälle, sonst der Originaltext.
  static String _lesbar(String? m) {
    if (m == null || m.isEmpty) return 'Paperless konnte das Dokument nicht verarbeiten.';
    if (m.toLowerCase().contains('duplicate')) return 'Das Dokument ist in Paperless schon vorhanden.';
    return m;
  }
}
