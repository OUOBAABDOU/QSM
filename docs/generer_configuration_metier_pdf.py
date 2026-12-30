"""Produit les deux PDF de configuration métier à partir des sources Markdown."""
from pathlib import Path
from xml.sax.saxutils import escape
import re
from reportlab.pdfgen import canvas
from reportlab.lib.pagesizes import A4
from reportlab.lib.colors import HexColor, white
from reportlab.lib.styles import ParagraphStyle
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import Paragraph

ROOT = Path(__file__).resolve().parents[1]
for family, filename in [("Arial", "arial.ttf"), ("ArialB", "arialbd.ttf")]:
    pdfmetrics.registerFont(TTFont(family, str(Path("C:/Windows/Fonts") / filename)))
W, H = A4
INK = HexColor("#172C40")
TEAL = HexColor("#087F8C")
MUTED = HexColor("#52677A")
LINE = HexColor("#D4DFE5")

def parse_page(source):
    result = []
    for line in source.splitlines():
        line = line.strip()
        if not line:
            continue
        heading = re.match(r"^(#{1,3}) (.*)", line)
        if heading:
            result.append(("h" + str(len(heading[1])), heading[2]))
        elif line.startswith("- "):
            result.append(("bullet", line[2:]))
        else:
            result.append(("field" if "____" in line else "body", line))
    return result

def layout(items, scale):
    settings = {
        "h1": ("ArialB", 24, 29, INK, 0, 13),
        "h2": ("ArialB", 19, 24, INK, 0, 14),
        "h3": ("ArialB", 12, 16, TEAL, 7, 5),
        "body": ("Arial", 10.5, 15, INK, 0, 8),
        "field": ("Arial", 10.5, 15, INK, 3, 20),
        "bullet": ("Arial", 10.5, 15, INK, 0, 6),
    }
    output, total = [], 0
    for kind, text in items:
        font, size, leading, color, before, after = settings[kind]
        indent = 15 if kind == "bullet" else 0
        style = ParagraphStyle("p", fontName=font, fontSize=size*scale,
                               leading=leading*scale, textColor=color)
        p = Paragraph(escape(text), style)
        _, height = p.wrap(W-92-indent, H)
        output.append((kind, p, height, before*scale, after*scale, indent))
        total += height + (before+after)*scale
    return output, total

def generate(source, name, label, header="CONFIGURATION MÉTIER", footer="Version de discussion"):
    pages = (ROOT / "docs" / source).read_text(encoding="utf-8").split("---PAGE---")
    out = ROOT / "output" / "pdf" / name
    out.parent.mkdir(parents=True, exist_ok=True)
    c = canvas.Canvas(str(out), pagesize=A4)
    c.setTitle(label)
    for index, page in enumerate(pages, 1):
        items = parse_page(page)
        scale = 1.0
        while True:
            elements, height = layout(items, scale)
            if height <= H-145:
                break
            scale -= 0.02
            if scale < 0.88:
                raise ValueError(f"Page {index} trop longue")
        c.setFillColor(TEAL); c.rect(0, H-8, W, 8, fill=1, stroke=0)
        c.setFont("ArialB", 9); c.drawString(46, H-33, "QSM  /  " + header)
        c.setFillColor(MUTED); c.setFont("Arial", 9); c.drawRightString(W-46, H-33, label)
        c.setStrokeColor(LINE); c.line(46, 42, W-46, 42)
        c.setFont("Arial", 8); c.drawString(46, 27, "Quincaillerie Stock Manager  |  " + footer)
        c.drawRightString(W-46, 27, f"{index} / {len(pages)}")
        y = H-65
        for kind, p, h, before, after, indent in elements:
            y -= before
            if kind == "bullet":
                c.setFillColor(TEAL); c.circle(50, y-6, 2, fill=1, stroke=0)
            p.drawOn(c, 46+indent, y-h)
            y -= h+after
        c.showPage()
    c.save()
    print(out)

if __name__ == "__main__":
    generate("CAHIER_DES_CHARGES_CONFIGURATION_METIER_QSM.md",
             "QSM_Configuration_metier_Cahier_technique.pdf", "Cahier technique")
    generate("CAHIER_DES_CHARGES_SIMPLIFIE_CONFIGURATION_QSM.md",
             "QSM_Configuration_metier_Presentation_commercant.pdf", "Présentation commerçant")
