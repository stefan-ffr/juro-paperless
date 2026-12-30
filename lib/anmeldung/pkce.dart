import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// PKCE (RFC 7636) mit S256 und ein zufälliger `state`.
class Pkce {
  Pkce._(this.verifier, this.challenge, this.state);

  factory Pkce.neu([Random? zufall]) {
    final r = zufall ?? Random.secure();
    final verifier = _zufall(r, 64);
    return Pkce._(verifier, challengeFuer(verifier), _zufall(r, 24));
  }

  final String verifier;
  final String challenge;
  final String state;

  static String challengeFuer(String verifier) =>
      base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');

  static const _zeichen = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

  static String _zufall(Random r, int n) =>
      String.fromCharCodes(List.generate(n, (_) => _zeichen.codeUnitAt(r.nextInt(_zeichen.length))));
}

/// Nutzlast eines JWT lesen, OHNE Signaturprüfung. Nur für Anzeige und
/// Ablaufzeit; geprüft wird das Token vom Server.
Map<String, dynamic> jwtNutzlast(String token) {
  final teile = token.split('.');
  if (teile.length != 3) return const {};
  try {
    final roh = utf8.decode(base64Url.decode(base64Url.normalize(teile[1])));
    final d = jsonDecode(roh);
    return d is Map<String, dynamic> ? d : const {};
  } catch (_) {
    return const {};
  }
}
