/// Einfache Datenklassen für Paperless-ngx; nur, was die App braucht.
class Dokument {
  const Dokument({
    required this.id,
    required this.titel,
    required this.erstellt,
    required this.tags,
    this.korrespondent,
    this.typ,
    this.dateiname,
    this.seiten,
    this.ausschnitt,
    this.archivVorhanden = true,
  });

  factory Dokument.ausJson(Map<String, dynamic> j) {
    int? zahl(Object? o) => o is num ? o.toInt() : null;
    final hit = j['__search_hit__'];
    return Dokument(
      id: (j['id'] as num).toInt(),
      titel: '${j['title'] ?? ''}',
      erstellt: '${j['created'] ?? ''}'.split('T').first,
      tags: [for (final t in (j['tags'] as List? ?? const [])) (t as num).toInt()],
      korrespondent: zahl(j['correspondent']),
      typ: zahl(j['document_type']),
      dateiname: j['original_file_name'] as String?,
      seiten: zahl(j['page_count']),
      ausschnitt: hit is Map ? hit['highlights'] as String? : null,
      archivVorhanden: j['archived_file_name'] != null,
    );
  }

  final int id;
  final String titel;

  /// Datum `JJJJ-MM-TT`.
  final String erstellt;
  final List<int> tags;
  final int? korrespondent;
  final int? typ;
  final String? dateiname;
  final int? seiten;

  /// Treffertext der Volltextsuche (enthält `<span class="match">`).
  final String? ausschnitt;
  final bool archivVorhanden;
}

class Eintrag {
  const Eintrag(this.id, this.name, {this.farbe, this.anzahl});

  factory Eintrag.ausJson(Map<String, dynamic> j) => Eintrag(
        (j['id'] as num).toInt(),
        '${j['name']}',
        farbe: j['color'] as String? ?? j['colour'] as String?,
        anzahl: (j['document_count'] as num?)?.toInt(),
      );

  final int id;
  final String name;

  /// Tag-Farbe `#rrggbb`.
  final String? farbe;
  final int? anzahl;
}

/// Tags, Korrespondenten und Dokumenttypen (für Namen und Filter).
class Stammdaten {
  const Stammdaten({this.tags = const {}, this.korrespondenten = const {}, this.typen = const {}});

  final Map<int, Eintrag> tags;
  final Map<int, Eintrag> korrespondenten;
  final Map<int, Eintrag> typen;

  String tag(int id) => tags[id]?.name ?? '#$id';
  String? korrespondent(int? id) => id == null ? null : (korrespondenten[id]?.name ?? '#$id');
  String? typ(int? id) => id == null ? null : (typen[id]?.name ?? '#$id');
}

class DokumentSeite {
  const DokumentSeite(this.gesamt, this.dokumente);
  final int gesamt;
  final List<Dokument> dokumente;
}

/// Filter der Dokumentliste, wie in der Filterleiste der Weboberfläche.
class DokumentFilter {
  const DokumentFilter({
    this.suche = '',
    this.tags = const {},
    this.korrespondent,
    this.typ,
    this.von,
    this.bis,
    this.sortierung = '-created',
    this.ohneTag = false,
  });

  /// Volltextsuche (`?query=`); leer = keine.
  final String suche;
  final Set<int> tags;
  final int? korrespondent;
  final int? typ;

  /// Erstellt-Datum `JJJJ-MM-TT`.
  final String? von;
  final String? bis;
  final String sortierung;

  /// Nur Dokumente ohne Tag (`is_tagged=false`).
  final bool ohneTag;

  bool get leer => suche.isEmpty && tags.isEmpty && korrespondent == null && typ == null && von == null && bis == null && !ohneTag;

  DokumentFilter kopie({
    String? suche,
    Set<int>? tags,
    Object? korrespondent = _kein,
    Object? typ = _kein,
    Object? von = _kein,
    Object? bis = _kein,
    String? sortierung,
    bool? ohneTag,
  }) =>
      DokumentFilter(
        suche: suche ?? this.suche,
        tags: tags ?? this.tags,
        korrespondent: identical(korrespondent, _kein) ? this.korrespondent : korrespondent as int?,
        typ: identical(typ, _kein) ? this.typ : typ as int?,
        von: identical(von, _kein) ? this.von : von as String?,
        bis: identical(bis, _kein) ? this.bis : bis as String?,
        sortierung: sortierung ?? this.sortierung,
        ohneTag: ohneTag ?? this.ohneTag,
      );

  static const _kein = Object();

  /// Abfrageparameter für `/api/documents/`.
  Map<String, String> zuQuery() => {
        if (suche.isNotEmpty) 'query': suche,
        if (tags.isNotEmpty) 'tags__id__all': (tags.toList()..sort()).join(','),
        if (ohneTag) 'is_tagged': 'false',
        if (korrespondent != null) 'correspondent__id': '$korrespondent',
        if (typ != null) 'document_type__id': '$typ',
        'created__date__gte': ?von,
        'created__date__lte': ?bis,
        // Bei Volltextsuche sortiert der Server nach Treffer, sofern nicht gewählt.
        if (suche.isEmpty) 'ordering': sortierung,
      };
}

enum AufgabenStatus { wartet, laeuft, erfolg, fehler, unbekannt }

/// Verarbeitung eines Uploads in Paperless (Consumer-Aufgabe).
class Aufgabe {
  const Aufgabe(this.status, {this.dokumentId, this.meldung});

  factory Aufgabe.ausJson(Map<String, dynamic> j) {
    final roh = '${j['status'] ?? ''}'.toUpperCase();
    final doc = j['related_document'];
    return Aufgabe(
      switch (roh) {
        'PENDING' => AufgabenStatus.wartet,
        'STARTED' => AufgabenStatus.laeuft,
        'SUCCESS' => AufgabenStatus.erfolg,
        'FAILURE' || 'REVOKED' => AufgabenStatus.fehler,
        _ => AufgabenStatus.unbekannt,
      },
      dokumentId: doc is num ? doc.toInt() : int.tryParse('${doc ?? ''}'),
      meldung: j['result'] is String ? j['result'] as String : null,
    );
  }

  final AufgabenStatus status;

  /// Dokument, das aus dem Upload entstand (`related_document`), nur bei Erfolg.
  final int? dokumentId;
  final String? meldung;

  bool get fertig => status == AufgabenStatus.erfolg || status == AufgabenStatus.fehler;
}
