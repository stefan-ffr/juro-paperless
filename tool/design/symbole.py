"""Zeichnet die Juro-Paperless-Symbole im Juro-Design (wie juro-scan / Juro Home):
Juro-Blau #1F6FEB, weisses Flachsymbol, abgerundetes Quadrat.

    python3 tool/design/symbole.py

Schreibt assets/app_icon.png (1024), tray.png, tray.ico, tray_mac.png (Template, schwarz).
"""
from pathlib import Path

from PIL import Image, ImageDraw

ASSETS = Path(__file__).resolve().parents[2] / "assets"
BLAU = (0x1F, 0x6F, 0xEB, 255)
WEISS = (255, 255, 255, 255)


def dokument(d: ImageDraw.ImageDraw, s: int, farbe, loch, falte) -> None:
    """Blatt mit umgeschlagener Ecke und drei Zeilen, in einem s x s Feld."""
    x0, x1 = s * 0.27, s * 0.73
    y0, y1 = s * 0.17, s * 0.83
    ecke = s * 0.18
    d.polygon([(x0, y0), (x1 - ecke, y0), (x1, y0 + ecke), (x1, y1), (x0, y1)], fill=farbe)
    # Umschlag der Ecke als Ausschnitt mit Rand
    d.polygon([(x1 - ecke, y0), (x1 - ecke, y0 + ecke), (x1, y0 + ecke)], fill=falte)
    z0, z1 = x0 + s * 0.07, x1 - s * 0.07
    for i, y in enumerate((0.47, 0.59, 0.71)):
        d.rectangle([z0, s * y, z1 if i < 2 else z1 - s * 0.1, s * (y + 0.045)], fill=loch)


def kachel(s: int) -> Image.Image:
    f = 4  # Überabtastung
    b = Image.new("RGBA", (s * f, s * f), (0, 0, 0, 0))
    d = ImageDraw.Draw(b)
    d.rounded_rectangle([0, 0, s * f - 1, s * f - 1], radius=int(s * f * 0.22), fill=BLAU)
    dokument(d, s * f, WEISS, BLAU, (0xBF, 0xD8, 0xFB, 255))
    return b.resize((s, s), Image.LANCZOS)


def vorlage(s: int) -> Image.Image:
    f = 4
    b = Image.new("RGBA", (s * f, s * f), (0, 0, 0, 0))
    d = ImageDraw.Draw(b)
    dokument(d, s * f, (0, 0, 0, 255), (0, 0, 0, 0), (0, 0, 0, 120))
    return b.resize((s, s), Image.LANCZOS)


if __name__ == "__main__":
    kachel(1024).save(ASSETS / "app_icon.png", optimize=True)
    kachel(64).save(ASSETS / "tray.png", optimize=True)
    kachel(256).save(ASSETS / "tray.ico", sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (256, 256)])
    vorlage(44).save(ASSETS / "tray_mac.png", optimize=True)
    print("Symbole geschrieben")
