# Juro Paperless

Desktop-Client (Windows, macOS, Linux) für [Paperless-ngx](https://docs.paperless-ngx.com/) 3.x
mit dem Look & Feel der Weboberfläche und einer Ordner-Synchronisation, die Dateien
automatisch nach Paperless überträgt.

Lizenz: MIT.

## Anmeldung

Die App meldet sich über einen OpenID-Connect-Anbieter (authentik) mit PKCE im Browser an
(Loopback `http://127.0.0.1:<port>/anmeldung`). Das `id_token` wird an die Headless-API von
django-allauth in Paperless übergeben (`/api/auth/headless/app/v1/auth/provider/token`); die
Antwort enthält den API-Token, den die App als `Authorization: Token …` sendet. Der Token und
das Refresh-Token liegen nur im sicheren Speicher des Systems.

Serverseitig nötig:

- ein OIDC-Client (öffentlich, PKCE) mit der Redirect-Regel `^http://127\.0\.0\.1:[0-9]{2,5}/anmeldung$`
  und den Scopes `openid email profile offline_access`,
- in Paperless ein allauth-Provider `authentik` mit derselben Client-ID und eine Token-Strategie,
  die `meta.access_token` als API-Token liefert.

## Konfiguration

Es steht nichts Serverspezifisches im Code. Die Vorgaben stehen in
[`assets/konfiguration.json`](assets/konfiguration.json) (Server, Issuer, Client-ID); beim ersten
Start bestätigt oder ändert man sie, später unter «Einstellungen».

## Entwicklung

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d linux   # oder windows, macos
```

Struktur: `lib/anmeldung`, `lib/api`, `lib/konfiguration`, `lib/seiten`, `lib/desktop`, `lib/sync`.

## Pakete und Releases

Ein Tag `vX.Y.Z` baut Windows (MSIX), Linux (deb, AppImage) und macOS (dmg). Für einen Teil
der Plattformen steht im Tag-Text eine Zeile `Plattformen: macos` (kommagetrennt). Die Pakete
erscheinen im Release dieses Repos; eine Kopie liegt als `paperless-vX.Y.Z` (nie «latest»)
in `Juro-CT/juro-home-releases`. Die Secrets (`JURO_PAPERLESS_MSIX_PFX_BASE64`,
`JURO_PAPERLESS_MSIX_PASSWORD`, `JURO_PAPERLESS_RELEASES_TOKEN`) liegen im GitHub-Environment
«release», das nur für `v*`-Tags freigegeben ist. Actions sind auf Commit-SHA gepinnt, Läufe
ausserhalb eines Release-Tags signieren nur mit einem Wegwerf-Zertifikat.
