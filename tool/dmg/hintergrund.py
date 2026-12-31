"""Hintergrund des macOS-Installers (dmg) im Juro-Design zeichnen.

    JURO_INTER=<Ordner mit Inter-*.ttf> python3 tool/dmg/hintergrund.py

Schreibt hintergrund.png (660 x 400) und hintergrund@2x.png (Retina). Die
Bilder liegen im Repo; neu zeichnen nur, wenn sich das Design ändert.

Design-Quellen, nichts neu erfunden:
  * Kopfleiste wie juroct.net (juroct-cdn v1/juroct.css, .juro-topbar):
    --juro-primary #1a3a5c, 56 px hoch, logo-white.svg 28 px, App-Name daneben
    (.juro-topbar-app: Gewicht 400, Deckkraft 0.85). Schrift --juro-font Inter.
  * Fläche, Text wie App (lib/thema.dart): bg #f8fafc, text #0f172a, leise
    #64748b, Linie #e2e8f0; Akzent Juro-Blau #1F6FEB (wie Juro Home).
Symbole setzt create-dmg auf (165, 200) und (495, 200), 128 pt
(.github/workflows/veroeffentlichen.yml).
Benötigt Pillow und rsvg-convert (librsvg) mit Inter in fontconfig.
"""
import io
import os
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HIER = Path(__file__).resolve().parent
INTER = Path(os.environ.get("JURO_INTER", Path.home() / ".local/share/fonts"))
BREITE, HOEHE = 660, 400
LINKS, RECHTS, MITTE_Y = 165, 495, 200
JURO_PRIMARY = (0x1A, 0x3A, 0x5C)
FLAECHE = (0xF8, 0xFA, 0xFC)
LEISE = (0x64, 0x74, 0x8B)
LINIE = (0xE2, 0xE8, 0xF0)
AKZENT = (0x1F, 0x6F, 0xEB)


def schrift(schnitt: str, pt: float, f: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(INTER / f"Inter-{schnitt}.ttf"), round(pt * f))


def logo(hoehe_px: int) -> Image.Image:
    png = subprocess.run(["rsvg-convert", "-h", str(hoehe_px), str(HIER / "juro-logo-white.svg")],
                         check=True, capture_output=True).stdout
    bild = Image.open(io.BytesIO(png)).convert("RGBA")
    # viewBox ist breiter als der Schriftzug: rechts den leeren Rand weg.
    return bild.crop((0, 0, bild.getbbox()[2], bild.height))


def zeichnen(f: int) -> Image.Image:
    b, h = BREITE * f, HOEHE * f
    bild = Image.new("RGBA", (b, h), FLAECHE + (255,))
    d = ImageDraw.Draw(bild)

    # Kopfleiste wie .juro-topbar, mit dem Schatten von --juro-shadow angedeutet.
    leiste = 56 * f
    for i in range(3 * f):
        t = 0.08 * (1 - i / (3 * f))  # Deckkraft, auf die Fläche gemischt
        farbe = tuple(round(c + (s - c) * t) for c, s in zip(FLAECHE, (15, 23, 42)))
        d.line([(0, leiste + i), (b, leiste + i)], fill=farbe + (255,))
    d.rectangle([0, 0, b, leiste - 1], fill=JURO_PRIMARY)
    l = logo(28 * f)
    x = 24 * f
    bild.alpha_composite(l, (x, (leiste - l.height) // 2))
    app = schrift("Regular", 15.2, f)  # 0.95rem
    d.text((x + l.width + 10 * f, leiste // 2), "Paperless", font=app, fill=(255, 255, 255, 217), anchor="lm")

    # Pfeil zwischen App-Symbol und «Programme».
    y = MITTE_Y * f
    x0, x1 = (LINKS + 88) * f, (RECHTS - 88) * f
    d.line([(x0, y), (x1 - 20 * f, y)], fill=AKZENT, width=5 * f)
    d.polygon([(x1, y), (x1 - 24 * f, y - 14 * f), (x1 - 24 * f, y + 14 * f)], fill=AKZENT)
    d.text(((x0 + x1) // 2, y - 22 * f), "hierher ziehen", font=schrift("Medium", 13, f), fill=AKZENT, anchor="mm")

    # Hinweis unten in der Sie-Form.
    d.line([(40 * f, h - 62 * f), (b - 40 * f, h - 62 * f)], fill=LINIE, width=f)
    d.text((b // 2, h - 38 * f), "Ziehen Sie «Juro Paperless» in den Ordner «Programme».",
           font=schrift("Regular", 13, f), fill=LEISE, anchor="mm")
    return bild.convert("RGB")


if __name__ == "__main__":
    zeichnen(1).save(HIER / "hintergrund.png", optimize=True)
    zeichnen(2).save(HIER / "hintergrund@2x.png", optimize=True)
    print("hintergrund.png, hintergrund@2x.png geschrieben")
