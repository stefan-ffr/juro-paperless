import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juro_paperless/main.dart' as app;

/// Startet die echte App und erkennt einen Hänger beim Start: Nach höchstens
/// 30 s muss ein anderer Bildschirm als «startet …» zu sehen sein (hier: der
/// Einrichten-Dialog, weil nichts konfiguriert ist).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Start hängt nicht am Spinner', (t) async {
    app.main(const []);
    final ende = DateTime.now().add(const Duration(seconds: 30));
    var weiter = true;
    while (weiter && DateTime.now().isBefore(ende)) {
      await t.pump(const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      weiter = find.text('Juro Paperless startet …').evaluate().isNotEmpty || find.byType(Scaffold).evaluate().isEmpty;
    }
    expect(find.text('Juro Paperless startet …'), findsNothing, reason: 'Die App hängt beim Start');
    expect(find.byType(Scaffold), findsWidgets);
  });
}
