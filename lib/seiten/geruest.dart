import 'package:material_ui/material_ui.dart';

import '../thema.dart';
import '../zustand.dart';
import '../dokumente/dokumente_seite.dart';
import '../upload/upload_seite.dart';
import 'dashboard_seite.dart';
import 'sync_seite.dart';
import 'einstellungen_seite.dart';
import '../verwaltung/verwaltung_seite.dart';

/// Ein Eintrag der Seitenleiste. [recht] = (Aktion, Modell); fehlt das Recht
/// oder meldete der Server 403, bleibt der Punkt weg.
class NavEintrag {
  const NavEintrag(this.id, this.titel, this.icon, this.seite, {this.recht, this.sichtbar});

  final String id;
  final String titel;
  final IconData icon;
  final Widget Function(AppZustand) seite;
  final (String, String)? recht;

  /// Eigene Sichtbarkeitsregel (statt [recht]).
  final bool Function(AppZustand)? sichtbar;
}

final List<NavEintrag> navEintraege = [
  NavEintrag('dashboard', 'Übersicht', Icons.home_outlined, (z) => DashboardSeite(zustand: z)),
  NavEintrag('dokumente', 'Dokumente', Icons.description_outlined, (z) => DokumenteSeite(zustand: z), recht: ('view', 'document')),
  NavEintrag('hochladen', 'Hochladen', Icons.upload_file_outlined, (z) => UploadSeite(zustand: z), recht: ('add', 'document')),
  NavEintrag('sync', 'Synchronisation', Icons.sync, (z) => SyncSeite(zustand: z)),
  NavEintrag('verwaltung', 'Verwaltung', Icons.admin_panel_settings_outlined, (z) => VerwaltungSeite(zustand: z),
      sichtbar: (z) => sichtbareRessourcen(z).isNotEmpty),
  NavEintrag('einstellungen', 'Einstellungen', Icons.settings_outlined, (z) => EinstellungenSeite(zustand: z)),
];

/// Hauptfenster: grüne Kopfzeile, dunkle Seitenleiste, Inhalt.
class Geruest extends StatefulWidget {
  const Geruest({super.key, required this.zustand});

  final AppZustand zustand;

  @override
  State<Geruest> createState() => _GeruestState();
}

class _GeruestState extends State<Geruest> {
  String _aktiv = 'dashboard';

  @override
  void initState() {
    super.initState();
    widget.zustand.oeffneSeite.addListener(_seiteAngefordert);
  }

  @override
  void dispose() {
    widget.zustand.oeffneSeite.removeListener(_seiteAngefordert);
    super.dispose();
  }

  void _seiteAngefordert() {
    final id = widget.zustand.oeffneSeite.value;
    if (id == null) return;
    widget.zustand.oeffneSeite.value = null;
    setState(() => _aktiv = id);
  }

  List<NavEintrag> get _sichtbar => [
        for (final e in navEintraege)
          if (e.sichtbar != null ? e.sichtbar!(widget.zustand) : (e.recht == null || widget.zustand.darf(e.recht!.$1, e.recht!.$2))) e,
      ];

  @override
  Widget build(BuildContext context) {
    final z = widget.zustand;
    final eintraege = _sichtbar;
    final aktiv = eintraege.firstWhere((e) => e.id == _aktiv, orElse: () => eintraege.first);
    return Scaffold(
      body: Column(
        children: [
          Container(
            height: 48,
            color: PaperlessFarben.kopf,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Image.asset('assets/app_icon.png', width: 26, height: 26, filterQuality: FilterQuality.medium),
                const SizedBox(width: 10),
                const Text('JURO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16, letterSpacing: 0.5)),
                const SizedBox(width: 10),
                const Text('Paperless', style: TextStyle(color: Color(0xD9FFFFFF), fontSize: 15)),
                const Spacer(),
                Text(z.profil?.name ?? '', style: const TextStyle(color: Colors.white)),
              ],
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 210,
                  color: PaperlessFarben.seitenleiste,
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    children: [
                      for (final e in eintraege)
                        ListTile(
                          dense: true,
                          selected: e.id == aktiv.id,
                          selectedTileColor: PaperlessFarben.akzent.withValues(alpha: 0.35),
                          iconColor: PaperlessFarben.seitenleisteText,
                          selectedColor: Colors.white,
                          textColor: PaperlessFarben.seitenleisteText,
                          leading: Icon(e.icon, size: 20),
                          title: Text(e.titel),
                          onTap: () => setState(() => _aktiv = e.id),
                        ),
                    ],
                  ),
                ),
                Expanded(child: aktiv.seite(z)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

List<String> sichtbareIds(AppZustand z) => [for (final e in navEintraege) if (e.recht == null || z.darf(e.recht!.$1, e.recht!.$2)) e.id];
