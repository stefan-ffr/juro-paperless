import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juro_paperless/anmeldung/anmeldung.dart';
import 'package:juro_paperless/api/api.dart';
import 'package:juro_paperless/konfiguration/konfiguration.dart';
import 'package:juro_paperless/sync/dateien.dart';
import 'package:juro_paperless/sync/modelle.dart';
import 'package:juro_paperless/sync/ordner_sync.dart';
import 'package:juro_paperless/sync/speicher.dart';
import 'package:path/path.dart' as p;

class FesteAnmeldung extends Anmeldung {
  FesteAnmeldung() : super(konf: const ServerKonf(server: 'https://p.test', issuer: 'https://s.test/o/x/'));
  int nummer = 1;
  @override
  int get sitzung => nummer;
  @override
  String? get token => 'tok';
}

/// Dateisystem im Speicher; Kopien für den Upload liegen echt im Temp-Ordner.
class FakeDateien implements Dateien {
  final Map<String, (List<int>, int)> dateien = {};
  final List<(String, String)> verschoben = [];
  final List<String> kopien = [];
  bool verschiebenKaputt = false;
  bool quarantaene = false;
  Exception? verschiebenFehler;
  String? verbot;
  @override
  Future<String?> aktionVerbot(String datei, {required String ordner}) async => verbot;

  void Function()? beiVerschieben;
  late final Directory tmp = Directory.systemTemp.createTempSync('fake');

  void lege(String pfad, String inhalt, {int mtime = 1000}) => dateien[pfad] = (utf8.encode(inhalt), mtime);

  @override
  Future<List<String>> liste(String ordner) async => [for (final k in dateien.keys) if (p.isWithin(ordner, k)) k];

  @override
  Future<DateiInfo?> info(String pfad, {required String ordner}) async {
    final d = dateien[pfad];
    return d == null ? null : DateiInfo(d.$1.length, d.$2);
  }

  @override
  Future<GepruefteKopie?> kopieren(String pfad, {required String ordner}) async {
    final d = dateien[pfad];
    if (d == null) return null;
    final f = File(p.join(tmp.path, 'k${kopien.length}${p.extension(pfad)}'))..writeAsBytesSync(d.$1);
    kopien.add(f.path);
    return GepruefteKopie(pfad: f.path, groesse: d.$1.length, sha256: sha256.convert(d.$1).toString(), md5: md5.convert(d.$1).toString(), weg: () async => f.deleteSync());
  }

  @override
  Future<String> inPrivat(String von, {required String ordner, required DateiInfo erwartet}) async {
    final d = dateien[von];
    if (d == null || DateiInfo(d.$1.length, d.$2) != erwartet) throw const FileSystemException('weg');
    final neu = p.join(ordner, internOrdner, 'v1', p.basename(von));
    dateien[neu] = dateien.remove(von)!;
    if (verschiebenFehler != null) {
      dateien[von] = dateien[neu]!;
      dateien.remove(neu);
      throw verschiebenFehler!;
    }
    if (quarantaene) throw QuarantaeneFehler(neu, 'Datei verändert');
    return neu;
  }

  @override
  Future<String> verschieben(String von, String nach, {required String ordner, DateiInfo? erwartet}) async {
    if (verschiebenKaputt) throw const FileSystemException('kaputt');
    beiVerschieben?.call();
    final d = dateien.remove(von)!;
    dateien[nach] = d;
    verschoben.add((von, nach));
    return nach;
  }
}

class FakePapierkorb implements Papierkorb {
  final List<String> pfade = [];
  bool kaputt = false;
  @override
  Future<void> verschiebe(String pfad) async {
    if (kaputt) throw const FileSystemException('kein Papierkorb');
    pfade.add(pfad);
  }
}

/// Paperless-Attrappe, die Anfragen mitschreibt.
class Server {
  final List<http.Request> anfragen = [];
  Set<String> vorhandenePruefsummen = {};
  String aufgabeStatus = 'SUCCESS';
  Object? relatedDocument = 77;
  String? aufgabeErgebnis;
  int? postStatus;
  int? suchStatus;
  int posts = 0;
  bool dokumentFehlt = false;

  MockClient get client => MockClient((r) async {
        anfragen.add(r);
        final path = r.url.path;
        if (path.endsWith('post_document/')) {
          posts++;
          if (postStatus != null) return http.Response(jsonEncode({'detail': 'abgelehnt'}), postStatus!);
          return http.Response(jsonEncode('task-$posts'), 200);
        }
        if (path.endsWith('/tasks/')) {
          return http.Response(jsonEncode({'results': [{'status': aufgabeStatus, 'related_document': relatedDocument, 'result': aufgabeErgebnis}]}), 200);
        }
        if (RegExp(r'/documents/\d+/$').hasMatch(path)) {
          return dokumentFehlt ? http.Response(jsonEncode({'detail': 'Nicht gefunden.'}), 404) : http.Response(jsonEncode({'id': 1}), 200);
        }
        if (path.endsWith('/documents/')) {
          if (suchStatus != null) return http.Response('{}', suchStatus!);
          final c = r.url.queryParameters['checksum__iexact'];
          return http.Response(jsonEncode({'results': vorhandenePruefsummen.contains(c) ? [{'id': 5}] : []}), 200);
        }
        return http.Response('{}', 404);
      });

  List<http.Request> get uploads => anfragen.where((r) => r.url.path.endsWith('post_document/')).toList();
}

const ordnerPfad = '/daten/scans';
String shaVon(String s) => sha256.convert(utf8.encode(s)).toString();

void main() {
  late FakeDateien dateien;
  late FakePapierkorb korb;
  late Server server;
  late SyncSpeicher speicher;
  late FesteAnmeldung anm;
  var uhr = DateTime(2026, 12, 30, 12);

  setUp(() {
    dateien = FakeDateien();
    korb = FakePapierkorb();
    server = Server();
    speicher = SyncSpeicher.imSpeicher();
    anm = FesteAnmeldung();
    uhr = DateTime(2026, 12, 30, 12);
  });
  tearDown(() => dateien.tmp.deleteSync(recursive: true));

  OrdnerSync engine({String konto = 'p.test|1', SyncSpeicher? sp, DateTime Function()? jetzt, MockClient? client}) => OrdnerSync(
        api: PaperlessApi(anmeldung: anm, client: client ?? server.client),
        speicher: sp ?? speicher,
        konto: konto,
        dateien: dateien,
        papierkorb: korb,
        jetzt: jetzt ?? () => uhr,
        aufgabePause: Duration.zero,
      );

  /// Ordner anlegen, Datei beobachten (zweimal) und alles abarbeiten.
  Future<void> durchlauf(OrdnerSync e) async {
    await e.scannen(); // erste Beobachtung
    await e.scannen(); // zweite, gleiche: stabil
    await e.verarbeiten(); // Upload
    await e.verarbeiten(); // Aufgabe
  }

  OrdnerKonf ordner({Set<int> tags = const {}, int? korr, AktionDanach aktion = AktionDanach.liegenLassen}) =>
      OrdnerKonf(pfad: ordnerPfad, tags: tags, korrespondent: korr, aktion: aktion);

  test('Stabilität: eine einzelne Beobachtung genügt nicht, Änderung setzt zurück', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await e.scannen();
    expect(speicher.alle('p.test|1'), isEmpty);
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt mehr', mtime: 2000); // wächst noch
    await e.scannen();
    expect(speicher.alle('p.test|1'), isEmpty);
    await e.scannen();
    expect(speicher.alle('p.test|1'), hasLength(1));
    // Eine bekannte Datei wird nicht nochmals eingereiht.
    await e.scannen();
    await e.scannen();
    expect(speicher.alle('p.test|1'), hasLength(1));
  });

  test('Ignorierte Dateien und der Ordner «Erledigt» kommen nie in die Schlange', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    for (final n in ['a.pdf.part', 'b.teil', r'~$c.docx', '.d.pdf', 'Erledigt/e.pdf']) {
      dateien.lege('$ordnerPfad/$n', 'x');
    }
    await e.scannen();
    await e.scannen();
    expect(speicher.alle('p.test|1'), isEmpty);
  });

  test('Liegen lassen: Upload mit Vorgaben aus dem Ordner, Datei bleibt', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner(tags: {3, 4}, korr: 9));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    final up = utf8.decode(server.uploads.single.bodyBytes, allowMalformed: true);
    expect(RegExp('name="tags"').allMatches(up).length, 2);
    expect(up, contains('name="correspondent"'));
    expect(up, contains('name="from_webui"'));
    expect(up, contains('filename="a.pdf"'));
    final eintrag = speicher.alle('p.test|1').single;
    expect(eintrag.status, EintragStatus.fertig);
    expect(eintrag.dokument, 77);
    expect(dateien.dateien.containsKey('$ordnerPfad/a.pdf'), isTrue);
    expect(dateien.verschoben, isEmpty);
    expect(korb.pfade, isEmpty);
    // Die private Kopie ist weg.
    expect(File(dateien.kopien.single).existsSync(), isFalse);
  });

  test('Vorgaben gelten je Ordner', () async {
    final e = engine();
    await e.ordnerSpeichern(const OrdnerKonf(pfad: '/a', tags: {1}));
    await e.ordnerSpeichern(const OrdnerKonf(pfad: '/b', korrespondent: 2));
    dateien.lege('/a/x.pdf', 'eins');
    dateien.lege('/b/y.pdf', 'zwei');
    await e.scannen();
    await e.scannen();
    await e.verarbeiten();
    final bodies = [for (final u in server.uploads) utf8.decode(u.bodyBytes, allowMalformed: true)];
    expect(bodies.firstWhere((b) => b.contains('x.pdf')), allOf(contains('name="tags"'), isNot(contains('name="correspondent"'))));
    expect(bodies.firstWhere((b) => b.contains('y.pdf')), allOf(contains('name="correspondent"'), isNot(contains('name="tags"'))));
  });

  test('Aktion «Erledigt»: Datei wandert nach Erledigt, Unterordner bleiben erhalten', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/2026/a.pdf', 'inhalt');
    await durchlauf(e);
    expect(dateien.verschoben.single, ('$ordnerPfad/2026/a.pdf', '$ordnerPfad/Erledigt/2026/a.pdf'));
    // Die verschobene Datei wird nicht erneut aufgenommen.
    await e.scannen();
    await e.scannen();
    expect(server.posts, 1);
  });

  test('Aktion «Papierkorb»: System-Papierkorb, nie endgültig löschen', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.papierkorb));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    expect(korb.pfade, ['$ordnerPfad/$internOrdner/v1/a.pdf']);
    expect(speicher.alle('p.test|1').single.status, EintragStatus.fertig);
  });

  test('Papierkorb nicht verfügbar: nach «Erledigt» verschieben mit Hinweis, nie löschen', () async {
    korb.kaputt = true;
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.papierkorb));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    final x = speicher.alle('p.test|1').single;
    expect(x.status, EintragStatus.fertig);
    expect(x.meldung, contains('«Erledigt»'));
    expect(dateien.verschoben.single.$2, '$ordnerPfad/Erledigt/a.pdf');
    expect(korb.pfade, isEmpty);
  });

  test('Papierkorb und «Erledigt» gehen beide nicht: Datei bleibt liegen, Fehlermeldung', () async {
    korb.kaputt = true;
    dateien.verschiebenKaputt = true;
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.papierkorb));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    expect(dateien.dateien.keys.where((k) => k.endsWith('/a.pdf')), isNotEmpty, reason: 'nie gelöscht');
    expect(e.meldungen.any((m) => m.fehler && m.text.contains(internOrdner)), isTrue, reason: 'Quarantäne-Pfad wird gemeldet');
  });

  test('Abweichung erst nach dem rename: Quarantäne, Pfad gemeldet, nicht zurückgeführt, nicht im Papierkorb', () async {
    dateien.quarantaene = true;
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.papierkorb));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    final q = '$ordnerPfad/$internOrdner/v1/a.pdf';
    expect(dateien.dateien.containsKey(q), isTrue);
    expect(dateien.dateien.containsKey('$ordnerPfad/a.pdf'), isFalse);
    expect(korb.pfade, isEmpty);
    expect(speicher.alle('p.test|1').single.meldung, allOf(contains(q), contains('Datei verändert')));
    expect(e.meldungen.any((m) => m.fehler && m.text.contains(q)), isTrue);
  });

  for (final a in [AktionDanach.papierkorb, AktionDanach.erledigt]) {
    test('Unsicherer Ordner ($a): keine Aktion, Upload ging, Datei bleibt, Hinweis', () async {
      dateien.verbot = 'Der Ordner ist für andere Benutzer beschreibbar';
      final e = engine();
      await e.ordnerSpeichern(ordner(aktion: a));
      dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
      await durchlauf(e);
      expect(dateien.dateien.keys, ['$ordnerPfad/a.pdf']);
      expect(dateien.verschoben, isEmpty);
      expect(korb.pfade, isEmpty);
      expect(server.posts, greaterThan(0));
      expect(speicher.alle('p.test|1').single.meldung, contains('bleibt liegen'));
    });
  }

  test('AktionVerboten aus inPrivat: kein Rückfall auf «Erledigt», Datei bleibt, Hinweis', () async {
    korb.kaputt = true;
    dateien.verschiebenFehler = const AktionVerboten('Ein Ordner im Pfad ist für andere Benutzer beschreibbar');
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.papierkorb));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    expect(dateien.verschoben, isEmpty);
    expect(dateien.dateien.keys, ['$ordnerPfad/a.pdf']);
    expect(korb.pfade, isEmpty);
    expect(speicher.alle('p.test|1').single.meldung, contains('bleibt liegen'));
  });

  test('Aktion nur, wenn der Server das Dokument gerade bestätigt (GET vor dem Verschieben)', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    server.dokumentFehlt = true; // Aufgabe meldet Erfolg, Abruf liefert 404
    await durchlauf(e);
    expect(dateien.verschoben, isEmpty);
    expect(dateien.dateien.containsKey('$ordnerPfad/a.pdf'), isTrue);
    expect(e.meldungen.any((m) => m.fehler && m.text.contains('nicht auffindbar')), isTrue);
  });

  test('Bestätigung vor der Aktion: der Abruf kommt vor dem Verschieben', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    var abrufVorVerschieben = false;
    dateien.beiVerschieben = () => abrufVorVerschieben = server.anfragen.any((r) => RegExp(r'/documents/77/$').hasMatch(r.url.path));
    await durchlauf(e);
    expect(abrufVorVerschieben, isTrue);
  });

  test('Aktion erst bei SUCCESS mit related_document', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    server.aufgabeStatus = 'STARTED';
    await durchlauf(e);
    expect(dateien.verschoben, isEmpty);
    expect(speicher.alle('p.test|1').single.status, EintragStatus.hochgeladen);

    server.aufgabeStatus = 'SUCCESS';
    server.relatedDocument = null; // Erfolg ohne Dokument: nichts tun
    await e.verarbeiten();
    expect(dateien.verschoben, isEmpty);
    expect(speicher.alle('p.test|1').single.status, EintragStatus.hochgeladen);
    expect(speicher.alle('p.test|1').single.versuche, 1);

    // Backoff abwarten, dann mit Dokument.
    uhr = uhr.add(const Duration(minutes: 5));
    server.relatedDocument = '88';
    await e.verarbeiten();
    expect(dateien.verschoben, hasLength(1));
    expect(speicher.alle('p.test|1').single.dokument, 88);
  });

  test('Fehlgeschlagene Aufgabe: neu hochladen mit Backoff; Duplikat-Meldung = duplikat ohne Aktion', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    server.aufgabeStatus = 'FAILURE';
    server.aufgabeErgebnis = 'Dokument ist ein Duplikat: duplicate of X';
    await durchlauf(e);
    final x = speicher.alle('p.test|1').single;
    expect(x.status, EintragStatus.duplikat);
    expect(dateien.verschoben, isEmpty);

    // Anderes Dokument, anderer Fehler: zurück auf «bereit» mit Backoff.
    dateien.lege('$ordnerPfad/b.pdf', 'anders');
    server.aufgabeErgebnis = 'Parser kaputt';
    await e.scannen();
    await e.scannen();
    await e.verarbeiten();
    await e.verarbeiten();
    final y = speicher.alle('p.test|1').first;
    expect(y.status, EintragStatus.bereit);
    expect(y.versuche, 1);
    expect(y.naechster, uhr.add(const Duration(seconds: 30)).millisecondsSinceEpoch);
  });

  test('Duplikatschutz: Prüfsumme beim Server bekannt, kein Upload', () async {
    server.vorhandenePruefsummen = {shaVon('inhalt')};
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    expect(server.posts, 0);
    final x = speicher.alle('p.test|1').single;
    expect(x.status, EintragStatus.duplikat);
    expect(x.dokument, 5);
    // Der Inhalt ist in Paperless: die Aktion danach läuft.
    expect(dateien.verschoben, hasLength(1));
  });

  test('Lokaler Treffer ist nur ein Hinweis: Server kennt die Prüfsumme nicht, also Upload', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await durchlauf(e);
    expect(server.posts, 1);
    // Zweite Datei mit gleichem Inhalt; Paperless hat das Dokument inzwischen nicht mehr.
    dateien.lege('$ordnerPfad/kopie.pdf', 'inhalt');
    await e.scannen();
    await e.scannen();
    await e.verarbeiten();
    expect(server.posts, 2);
  });

  test('Prüfsummentreffer, aber Dokument nicht abrufbar (404): kein Duplikat, normaler Upload', () async {
    server.vorhandenePruefsummen = {shaVon('inhalt')};
    server.dokumentFehlt = true;
    final e = engine();
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await e.scannen();
    await e.scannen();
    await e.verarbeiten();
    expect(server.posts, 1);
    expect(dateien.verschoben, isEmpty);
  });

  test('MD5-Treffer (ältere Paperless-Versionen) zählt als Duplikat', () async {
    server.vorhandenePruefsummen = {md5.convert(utf8.encode('neu')).toString()};
    final e = engine();
    await e.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/n.pdf', 'neu');
    await durchlauf(e);
    expect(server.posts, 0);
    expect(speicher.alle('p.test|1').single.status, EintragStatus.duplikat);
  });

  test('Backoff bei Serverfehlern: 30 s, 60 s, 120 s … mit fake_async', () {
    fakeAsync((z) {
      final start = DateTime(2026, 12, 30, 12);
      server.suchStatus = 503;
      final e = OrdnerSync(
        api: PaperlessApi(anmeldung: anm, client: server.client),
        speicher: speicher,
        konto: 'p.test|1',
        dateien: dateien,
        papierkorb: korb,
        jetzt: () => start.add(z.elapsed),
        scanIntervall: const Duration(minutes: 5),
        stabilIntervall: const Duration(seconds: 5),
        arbeitsIntervall: const Duration(seconds: 5),
      );
      e.ordnerSpeichern(ordner());
      z.flushMicrotasks();
      dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
      e.starten();
      z.flushMicrotasks();
      // Stabil nach zwei Beobachtungen, dann der erste (fehlschlagende) Versuch.
      z.elapse(const Duration(seconds: 20));
      var x = speicher.alle('p.test|1').single;
      expect(x.versuche, 1);
      final erster = x.naechster;
      expect(erster - start.add(const Duration(seconds: 0)).millisecondsSinceEpoch, greaterThanOrEqualTo(30000));
      // Vor Ablauf passiert nichts.
      z.elapse(const Duration(seconds: 10));
      expect(speicher.alle('p.test|1').single.versuche, 1);
      z.elapse(const Duration(seconds: 10));
      x = speicher.alle('p.test|1').single;
      expect(x.versuche, 2);
      expect(x.naechster - erster, greaterThanOrEqualTo(60000));
      // Nach Erholung des Servers geht es nach der Wartezeit (60 s) weiter: Die
      // Duplikatabfrage klappt. (Den Upload selbst liest echte Dateien; das
      // prüfen die Tests ohne fake_async.)
      server.suchStatus = null;
      final vorher = server.anfragen.length;
      z.elapse(const Duration(seconds: 30));
      expect(server.anfragen.length, vorher, reason: 'noch in der Wartezeit');
      z.elapse(const Duration(seconds: 90));
      expect(server.anfragen.length, greaterThan(vorher));
      e.dispose();
    });
  });

  test('Endgültige Ablehnung (400): Status fehler ohne Wiederholung; Erneut versuchen holt zurück', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    server.postStatus = 400;
    await durchlauf(e);
    var x = speicher.alle('p.test|1').single;
    expect(x.status, EintragStatus.fehler);
    expect(x.versuche, 0);
    final n = server.posts;
    await e.verarbeiten();
    expect(server.posts, n);
    server.postStatus = null;
    e.fehlerErneut();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await e.verarbeiten();
    x = speicher.alle('p.test|1').single;
    expect(x.status, anyOf(EintragStatus.hochgeladen, EintragStatus.fertig));
  });

  test('Neustart: Warteschlange überlebt, kein zweiter Upload', () async {
    final tmp = Directory.systemTemp.createTempSync('db');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final db = p.join(tmp.path, 'sync.db');
    var sp = SyncSpeicher.datei(db);
    var e = engine(sp: sp);
    await e.ordnerSpeichern(ordner(aktion: AktionDanach.erledigt));
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    server.aufgabeStatus = 'STARTED';
    await durchlauf(e);
    expect(sp.alle('p.test|1').single.status, EintragStatus.hochgeladen);
    await e.stoppen();
    sp.schliessen();

    // «Neustart»: neue Engine, gleiche Datenbank.
    sp = SyncSpeicher.datei(db);
    e = engine(sp: sp);
    expect(e.ordner.single.aktion, AktionDanach.erledigt);
    server.aufgabeStatus = 'SUCCESS';
    await e.scannen(); // bekannte Datei: nicht erneut eingereiht
    await e.verarbeiten();
    expect(server.posts, 1);
    expect(sp.alle('p.test|1').single.status, EintragStatus.fertig);
    expect(dateien.verschoben, hasLength(1));
    sp.schliessen();
  });

  test('Datei nach der Beobachtung geändert: Eintrag verworfen, nichts hochgeladen', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await e.scannen();
    await e.scannen();
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt geändert', mtime: 5000);
    await e.verarbeiten();
    expect(server.posts, 0);
    expect(speicher.alle('p.test|1'), isEmpty);
  });

  test('Konto: fremde Einträge und Ordner werden nie hochgeladen', () async {
    final fremd = engine(konto: 'p.test|2');
    await fremd.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await fremd.scannen();
    await fremd.scannen();
    expect(speicher.alle('p.test|2'), hasLength(1));
    await fremd.stoppen();

    final meins = engine(konto: 'p.test|1');
    expect(meins.ordner, isEmpty);
    await meins.scannen();
    await meins.verarbeiten();
    expect(server.posts, 0);
    expect(speicher.alle('p.test|2').single.status, EintragStatus.bereit);
  });

  test('Kontowechsel/Abmelden: Engine lädt nichts mehr hoch', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await e.scannen();
    await e.scannen();
    anm.nummer = 2; // anderes Konto angemeldet
    await e.verarbeiten();
    await e.scannen();
    expect(server.posts, 0);
    expect(speicher.alle('p.test|1').single.status, EintragStatus.bereit);
  });

  test('Verschwundene Datei: Status fehler mit Hinweis', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await e.scannen();
    await e.scannen();
    dateien.dateien.clear();
    await e.verarbeiten();
    final x = speicher.alle('p.test|1').single;
    expect(x.status, EintragStatus.fehler);
    expect(x.meldung, isNotNull);
  });

  test('Status-Text für den Tray', () async {
    final e = engine();
    await e.ordnerSpeichern(ordner());
    expect(e.statusText, 'Alles übertragen');
    dateien.lege('$ordnerPfad/a.pdf', 'inhalt');
    await e.scannen();
    expect(e.statusText, '1 in Arbeit');
  });
}
