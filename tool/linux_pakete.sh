#!/usr/bin/env bash
# Linux-Pakete aus dem fertigen Release-Bundle: deb und AppImage.
#   tool/linux_pakete.sh <version> [ausgabe-ordner]
# Voraussetzung: flutter build linux --release (build/linux/x64/release/bundle).
set -euo pipefail

VERSION=${1:?Version fehlt, z. B. 0.2.0}
AUS=${2:-dist}
WURZEL=$(cd "$(dirname "$0")/.." && pwd)
BUNDLE=$WURZEL/build/linux/x64/release/bundle
ID=net.juroct.paperless
NAME=juro-paperless
[ -x "$BUNDLE/juro_paperless" ] || { echo "Bundle fehlt: $BUNDLE" >&2; exit 1; }
mkdir -p "$AUS"
AUS=$(cd "$AUS" && pwd)
ARBEIT=$(mktemp -d)
trap 'rm -rf "$ARBEIT"' EXIT

desktop_datei() { # $1 = Exec
  cat <<EOF
[Desktop Entry]
Type=Application
Name=Juro Paperless
Comment=Client für Paperless-ngx mit Ordner-Synchronisation
Exec=$1
Icon=$ID
Terminal=false
Categories=Office;Utility;
StartupWMClass=$ID
EOF
}

# --- deb ---------------------------------------------------------------
D=$ARBEIT/deb
install -d "$D/DEBIAN" "$D/opt/$NAME" "$D/usr/bin" "$D/usr/share/applications" \
  "$D/usr/share/icons/hicolor/256x256/apps" "$D/usr/share/icons/hicolor/512x512/apps"
cp -a "$BUNDLE/." "$D/opt/$NAME/"
ln -s "/opt/$NAME/juro_paperless" "$D/usr/bin/$NAME"
desktop_datei "/opt/$NAME/juro_paperless %U" > "$D/usr/share/applications/$ID.desktop"
python3 - "$WURZEL/assets/app_icon.png" "$D/usr/share/icons/hicolor" "$ID" <<'EOF'
import sys
from PIL import Image
q, ziel, i = sys.argv[1:]
for n in (256, 512):
    Image.open(q).resize((n, n), Image.LANCZOS).save(f"{ziel}/{n}x{n}/apps/{i}.png")
EOF
GROESSE=$(du -sk "$D" | cut -f1)
cat > "$D/DEBIAN/control" <<EOF
Package: $NAME
Version: $VERSION
Architecture: amd64
Maintainer: Juro CT <admin@juroct.net>
Installed-Size: $GROESSE
Section: utils
Priority: optional
Depends: libgtk-3-0t64 | libgtk-3-0, libsecret-1-0, libx11-6, libxi6
Recommends: libnotify-bin
Description: Juro Paperless
 Desktop-Client für Paperless-ngx: Dokumente suchen, bearbeiten und
 hochladen sowie Ordner automatisch nach Paperless übertragen.
EOF
find "$D" -type d -exec chmod 755 {} +
dpkg-deb --root-owner-group --build "$D" "$AUS/${NAME}_${VERSION}_amd64.deb" >/dev/null

# --- AppImage ----------------------------------------------------------
A=$ARBEIT/AppDir
install -d "$A/usr/lib/$NAME"
cp -a "$BUNDLE/." "$A/usr/lib/$NAME/"
desktop_datei "juro_paperless %U" > "$A/$ID.desktop"
cp "$D/usr/share/icons/hicolor/256x256/apps/$ID.png" "$A/$ID.png"
cat > "$A/AppRun" <<EOF
#!/bin/sh
HIER=\$(dirname "\$(readlink -f "\$0")")
exec "\$HIER/usr/lib/$NAME/juro_paperless" "\$@"
EOF
chmod 755 "$A/AppRun"
# Feste Versionen, vor der Ausführung gegen tool/pruefsummen.sha256 geprüft.
TOOL_VERSION=1.9.1
RUNTIME_VERSION=20251108
SUMMEN=$WURZEL/tool/pruefsummen.sha256
holen() { # $1 = URL, $2 = Zieldatei
  curl -fsSL --proto '=https' -o "$2" "$1"
  ( cd "$(dirname "$2")" && grep " $(basename "$2")\$" "$SUMMEN" | sha256sum -c - >/dev/null ) \
    || { echo "Prüfsumme falsch: $(basename "$2")" >&2; exit 1; }
}
WERKZEUG=$ARBEIT/appimagetool-x86_64.AppImage
RUNTIME=$ARBEIT/runtime-x86_64
holen "https://github.com/AppImage/appimagetool/releases/download/$TOOL_VERSION/appimagetool-x86_64.AppImage" "$WERKZEUG"
holen "https://github.com/AppImage/type2-runtime/releases/download/$RUNTIME_VERSION/runtime-x86_64" "$RUNTIME"
chmod 755 "$WERKZEUG"
ARCH=x86_64 "$WERKZEUG" --appimage-extract-and-run --no-appstream --runtime-file "$RUNTIME" "$A" "$AUS/${NAME}-${VERSION}-x86_64.AppImage" >/dev/null
ls -l "$AUS"
