import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Systemmeldungen (Windows-Toast, macOS-Mitteilung, Linux/freedesktop).
/// Scheitert die Einrichtung, bleibt die App ohne Meldungen funktionsfähig;
/// die Seite «Synchronisation» zeigt alles trotzdem.
class MeldungsDienst {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _bereit = false;
  int _nummer = 0;

  /// Feste Kennung dieser App für Windows-Toasts.
  static const _guid = '6f0d2d84-6f5b-4e0e-9c2a-4a1f3b7d9c10';

  Future<void> starten() async {
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          macOS: DarwinInitializationSettings(),
          linux: LinuxInitializationSettings(defaultActionName: 'Öffnen'),
          windows: WindowsInitializationSettings(appName: 'Juro Paperless', appUserModelId: 'net.juroct.paperless', guid: _guid),
        ),
      );
      _bereit = true;
    } catch (e) {
      debugPrint('Juro Paperless: Meldungen nicht verfügbar: $e');
    }
  }

  Future<void> zeigen(String titel, String text) async {
    if (!_bereit) return;
    try {
      await _plugin.show(id: _nummer++ % 1000, title: titel, body: text);
    } catch (e) {
      debugPrint('Juro Paperless: Meldung fehlgeschlagen: $e');
    }
  }
}
