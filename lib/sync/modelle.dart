import 'dart:convert';

/// Was nach erfolgreicher Übernahme mit der Quelldatei geschieht.
enum AktionDanach {
  /// Datei bleibt im Ordner.
  liegenLassen,

  /// Datei wandert in den Unterordner «Erledigt».
  erledigt,

  /// Datei kommt in den System-Papierkorb (nie endgültig löschen).
  papierkorb;

  String get text => switch (this) {
        liegenLassen => 'Liegen lassen',
        erledigt => 'Nach «Erledigt» verschieben',
        papierkorb => 'In den Papierkorb',
      };
}

/// Ein überwachter Ordner samt Vorgaben. Tags und Korrespondent gewinnen
/// gegen die automatische Zuordnung (KI, Regeln) von Paperless.
class OrdnerKonf {
  const OrdnerKonf({
    this.id = 0,
    required this.pfad,
    this.tags = const {},
    this.korrespondent,
    this.aktion = AktionDanach.liegenLassen,
    this.netzlaufwerk = false,
    this.aktiv = true,
  });

  final int id;
  final String pfad;
  final Set<int> tags;
  final int? korrespondent;
  final AktionDanach aktion;

  /// Netzlaufwerk: keine Dateisystem-Ereignisse, nur regelmässig abfragen.
  final bool netzlaufwerk;
  final bool aktiv;

  OrdnerKonf kopie({int? id, String? pfad, Set<int>? tags, Object? korrespondent = _kein, AktionDanach? aktion, bool? netzlaufwerk, bool? aktiv}) => OrdnerKonf(
        id: id ?? this.id,
        pfad: pfad ?? this.pfad,
        tags: tags ?? this.tags,
        korrespondent: identical(korrespondent, _kein) ? this.korrespondent : korrespondent as int?,
        aktion: aktion ?? this.aktion,
        netzlaufwerk: netzlaufwerk ?? this.netzlaufwerk,
        aktiv: aktiv ?? this.aktiv,
      );

  static const _kein = Object();

  String get tagsJson => jsonEncode((tags.toList()..sort()));
  static Set<int> tagsAus(String s) => {for (final t in jsonDecode(s) as List) (t as num).toInt()};
}

enum EintragStatus {
  /// Stabil und bereit zum Hochladen (Prüfsumme/Duplikat/Upload folgen).
  bereit,

  /// Hochgeladen, Paperless verarbeitet noch.
  hochgeladen,

  /// Übernommen (Aktion danach ausgeführt).
  fertig,

  /// Schon in Paperless vorhanden.
  duplikat,

  /// Endgültig gescheitert; erst «Erneut versuchen» holt ihn zurück.
  fehler,
}

class SyncEintrag {
  SyncEintrag({
    required this.id,
    required this.konto,
    required this.ordnerId,
    required this.pfad,
    required this.groesse,
    required this.mtime,
    required this.status,
    this.sha256,
    this.aufgabe,
    this.dokument,
    this.versuche = 0,
    this.naechster = 0,
    this.meldung,
  });

  final int id;
  final String konto;
  final int ordnerId;
  final String pfad;
  final int groesse;

  /// Änderungszeit in Millisekunden seit 1970.
  final int mtime;
  EintragStatus status;
  String? sha256;
  String? aufgabe;
  int? dokument;
  int versuche;

  /// Frühester nächster Versuch (ms seit 1970).
  int naechster;
  String? meldung;

  bool get offen => status == EintragStatus.bereit || status == EintragStatus.hochgeladen;
}

/// Wartezeit nach dem [versuche]-ten Fehlschlag: 30 s, 60 s, 120 s … höchstens 1 h.
Duration backoffFuer(int versuche) {
  final n = versuche < 1 ? 1 : versuche;
  final s = 30 * (1 << (n > 8 ? 8 : n - 1));
  return Duration(seconds: s > 3600 ? 3600 : s);
}
