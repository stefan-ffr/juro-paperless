import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// Desktop-Teil: nur eine Instanz, Tray, Autostart (ab Werk an, mit
/// `--versteckt`), Schliessen legt die App in den Tray.
class DesktopDienst {
  /// Startargument des Autostarts: nur Tray, kein Fenster.
  static const versteckt = '--versteckt';

  /// Lokaler Port, der die laufende Instanz anzeigt (nur 127.0.0.1).
  static const instanzPort = 47931;

  static const appName = 'Juro Paperless';
  static const appId = 'net.juroct.paperless';

  final autostart = ValueNotifier<bool>(false);
  final meldung = ValueNotifier<String?>(null);

  /// Zusatzpunkte im Tray-Menü (Synchronisation folgt in W4).
  final List<({String text, void Function() tun})> trayPunkte = [];

  /// Kurzer Synchronisations-Status für Tooltip des Tray-Symbols.
  final syncStatus = ValueNotifier<String?>(null);

  void statusSetzen(String? text) {
    syncStatus.value = text;
    _tray?.setTooltip(text == null ? appName : '$appName – $text');
  }

  Window? _fenster;
  TrayIcon? _tray;
  MenuItem? _autostartPunkt;
  LaunchAtLogin? _autostart;
  ServerSocket? _instanz;

  /// Läuft schon eine Instanz, holt sie ihr Fenster nach vorn, und diese hier
  /// soll sich beenden (Rückgabe false).
  Future<bool> alleinStarten() async {
    try {
      _instanz = await ServerSocket.bind(InternetAddress.loopbackIPv4, instanzPort);
      _instanz!.listen((s) {
        s.listen((_) => zeigen(), onError: (_) {}, cancelOnError: true);
        s.destroy();
        zeigen();
      }, onError: (_) {});
      return true;
    } on SocketException {
      try {
        final s = await Socket.connect(InternetAddress.loopbackIPv4, instanzPort, timeout: const Duration(seconds: 2));
        s.write('zeigen');
        await s.flush();
        await s.close();
      } catch (_) {}
      return false;
    }
  }

  Future<void> starten(List<String> args) async {
    final f = WindowManager.instance.getCurrent();
    _fenster = f;
    if (f != null) {
      f.title = appName;
      f.minimumSize = const Size(900, 600).toNative();
      f.addListener((e) {
        if (e is WindowCloseRequestedEvent) {
          e.request.cancel();
          f.hide();
          if (!Platform.isMacOS) f.isVisibleInTaskbar = false;
        }
      });
      if (args.contains(versteckt)) {
        f.hide();
        if (!Platform.isMacOS) f.isVisibleInTaskbar = false;
      }
    }

    // macOS startet per SMAppService das Bündel selbst und reicht keine
    // Argumente durch: dort öffnet der Autostart das Fenster.
    final l = Platform.isMacOS ? LaunchAtLogin.create() : LaunchAtLogin.createWithIdAndDisplayName(appId, appName);
    _autostart = l;
    try {
      // AppImage: der Autostart muss auf die AppImage-Datei selbst zeigen.
      l?.setProgram(Platform.environment['APPIMAGE'] ?? Platform.resolvedExecutable, const [versteckt]);
      autostart.value = l?.isEnabled ?? false;
      // Ab Werk an: beim ersten Start einschalten; wer es abschaltet, bleibt dabei.
      if (l != null && !autostart.value && !_schonGefragt()) {
        autostart.value = l.enable();
      }
    } catch (_) {}

    _trayAnlegen();
  }

  void _trayAnlegen() {
    final t = TrayIcon.create();
    if (t == null) return;
    _tray = t;
    t.icon = ImageAsset.fromAsset(Platform.isWindows ? 'assets/tray.ico' : (Platform.isMacOS ? 'assets/tray_mac.png' : 'assets/tray.png'));
    if (Platform.isMacOS) t.isIconTemplate = true;
    t.setTooltip(appName);
    t.addListener((e) {
      if (e is TrayIconClickedEvent || e is TrayIconDoubleClickedEvent) zeigen();
    });

    final m = Menu.create()!;
    void punkt(String text, void Function() tun) {
      final p = MenuItem.createWithLabelAndType(text, MenuItemType.normal)!;
      p.addListener((e) {
        if (e is MenuItemClickedEvent) tun();
      });
      m.addItem(p);
    }

    punkt('Öffnen', zeigen);
    for (final p in trayPunkte) {
      punkt(p.text, () {
        zeigen();
        p.tun();
      });
    }
    m.addSeparator();
    final a = MenuItem.createWithLabelAndType('Beim Anmelden starten', MenuItemType.checkbox)!;
    a.state = autostart.value ? MenuItemState.checked : MenuItemState.unchecked;
    a.addListener((e) {
      if (e is MenuItemClickedEvent) autostartSetzen(!autostart.value);
    });
    m.addItem(a);
    _autostartPunkt = a;
    m.addSeparator();
    punkt('Beenden', beenden);

    t.setContextMenu(m);
    t.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
    t.setVisible(true);
  }

  bool _schonGefragt() {
    final f = File('${konfigOrdner()}${Platform.pathSeparator}autostart-gesetzt');
    if (f.existsSync()) return true;
    try {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync('1');
    } catch (_) {}
    return false;
  }

  /// Ordner für Einstellungsdateien und die Warteschlange.
  static String konfigOrdner() {
    final e = Platform.environment;
    if (Platform.isWindows) return '${e['APPDATA']}\\$appName';
    if (Platform.isMacOS) return '${e['HOME']}/Library/Application Support/$appId';
    return '${e['XDG_CONFIG_HOME'] ?? '${e['HOME']}/.config'}/juro-paperless';
  }

  void zeigen() {
    final f = _fenster;
    if (f == null) return;
    if (!Platform.isMacOS) f.isVisibleInTaskbar = true;
    f.show();
    f.focus();
  }

  Future<void> autostartSetzen(bool an) async {
    try {
      final l = _autostart;
      if (l == null) return;
      if (an) {
        autostart.value = l.enable();
      } else {
        l.disable();
        autostart.value = l.isEnabled;
      }
    } catch (e) {
      debugPrint('Juro Paperless: Autostart: $e');
      meldung.value = 'Der Autostart liess sich nicht ändern.';
    }
    _autostartPunkt?.state = autostart.value ? MenuItemState.checked : MenuItemState.unchecked;
  }

  Future<void> beenden() async {
    _tray?.setVisible(false);
    _tray?.dispose();
    await _instanz?.close();
    exit(0);
  }
}
