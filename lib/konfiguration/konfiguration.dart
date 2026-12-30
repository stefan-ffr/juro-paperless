import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

/// Wohin die App sich verbindet und wie sie sich anmeldet.
///
/// Es steht nichts fest im Code: Die Vorgaben stehen in
/// `assets/konfiguration.json`, jede Installation kann sie im Erststart-Dialog
/// oder unter «Einstellungen» überschreiben.
class ServerKonf {
  const ServerKonf({required this.server, required this.issuer, this.clientId = 'paperless-app', this.scopes = 'openid email profile offline_access'});

  factory ServerKonf.ausJson(Map<String, dynamic> j) => ServerKonf(
        server: _text(j['server']),
        issuer: _text(j['issuer']),
        clientId: _text(j['client_id']).isEmpty ? 'paperless-app' : _text(j['client_id']),
        scopes: _text(j['scopes']).isEmpty ? 'openid email profile offline_access' : _text(j['scopes']),
      );

  static String _text(Object? o) => (o ?? '').toString().trim();

  /// Basisadresse von Paperless-ngx, ohne Pfad am Ende.
  final String server;

  /// OIDC-Issuer der authentik-Anwendung (`…/application/o/NAME/`).
  final String issuer;
  final String clientId;
  final String scopes;

  Map<String, dynamic> zuJson() => {'server': server, 'issuer': issuer, 'client_id': clientId, 'scopes': scopes};

  /// Gültige https-Adresse (http nur für localhost zum Testen).
  Uri? get serverUri {
    final u = Uri.tryParse(server.replaceFirst(RegExp(r'/+$'), ''));
    if (u == null || u.host.isEmpty) return null;
    if (u.scheme == 'https' || (u.scheme == 'http' && (u.host == 'localhost' || u.host == '127.0.0.1'))) return u;
    return null;
  }

  Uri? get issuerUri {
    final u = Uri.tryParse(issuer);
    return (u == null || u.host.isEmpty || u.scheme != 'https') ? null : u;
  }

  bool get vollstaendig => serverUri != null && issuerUri != null && clientId.isNotEmpty;

  ServerKonf kopie({String? server, String? issuer, String? clientId, String? scopes}) =>
      ServerKonf(server: server ?? this.server, issuer: issuer ?? this.issuer, clientId: clientId ?? this.clientId, scopes: scopes ?? this.scopes);
}

/// Lädt und speichert die Konfiguration (Vorgabe aus dem Asset, Änderungen
/// in den Einstellungen des Systems).
class KonfSpeicher {
  KonfSpeicher({Future<String> Function()? vorgabe}) : _vorgabe = vorgabe ?? (() => rootBundle.loadString('assets/konfiguration.json'));

  static const _schluessel = 'konfiguration';
  final Future<String> Function() _vorgabe;

  Future<ServerKonf> vorgabe() async {
    try {
      return ServerKonf.ausJson(jsonDecode(await _vorgabe()) as Map<String, dynamic>);
    } catch (_) {
      return const ServerKonf(server: '', issuer: '');
    }
  }

  /// Gespeicherte Konfiguration; sonst die Vorgabe. Zweiter Wert: ob der
  /// Nutzer sie schon bestätigt hat (sonst zeigt die App den Erststart-Dialog).
  Future<(ServerKonf, bool)> laden() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_schluessel);
    if (s != null) {
      try {
        return (ServerKonf.ausJson(jsonDecode(s) as Map<String, dynamic>), true);
      } catch (_) {}
    }
    return (await vorgabe(), false);
  }

  Future<void> speichern(ServerKonf k) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_schluessel, jsonEncode(k.zuJson()));
  }
}
