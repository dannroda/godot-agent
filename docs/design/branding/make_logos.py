"""Logos de AnvilMcp y ForgeAgent (m13-33): escribe los SVG en docs/design/branding/logos/.

Uso: python3 docs/design/branding/make_logos.py

Para cada plugin sale el símbolo para fondo oscuro y para fondo claro, el ícono de 16 px para el
editor (simplificado: sin las líneas de los nodos y con trazos más gruesos) y el logo con el nombre
al lado, en oscuro y en claro. El nombre va como <text> en Space Grotesk: donde esa fuente no está
instalada se ve otra. Para una versión final, pasar el texto a trazos en un editor de vectores.
"""
import pathlib

OUT = pathlib.Path(__file__).parent / "logos"
# fondo oscuro / fondo claro: acero, brasa, nombre, sufijo
DARK = {"steel": "#C9CED8", "ember": "#F0A85A", "text": "#F1F2F5", "muted": "#A3AAB8", "bg": "#1D212B"}
LIGHT = {"steel": "#3A4152", "ember": "#C96F1E", "text": "#1D212B", "muted": "#545C6E", "bg": "#F1F2F5"}

# Yunque de una sola pieza (cuerno a la izquierda, base plana) con tres agentes conectados.
ANVIL = """<path d="M44 44 V34 L38 27 M60 44 V22 M76 44 V34 L82 27" stroke="{steel}" stroke-width="4" stroke-linecap="round" stroke-linejoin="round" fill="none"/>
<circle cx="36" cy="22" r="6.5" fill="{ember}"/><circle cx="60" cy="15" r="6.5" fill="{ember}"/><circle cx="84" cy="22" r="6.5" fill="{ember}"/>
<path d="M6 44 H92 V54 H84 C76 56 70 60 68 66 V74 L78 80 V88 H30 V80 L40 74 V66 C38 60 32 56 24 55 C16 54 10 50 6 44 Z" fill="{steel}"/>"""
ANVIL_16 = """<circle cx="4.5" cy="3.2" r="1.5" fill="{ember}"/><circle cx="8.5" cy="2.2" r="1.5" fill="{ember}"/><circle cx="12.5" cy="3.2" r="1.5" fill="{ember}"/>
<path d="M1 6.5 H15 V8.6 H13.6 C12.6 8.9 11.8 9.6 11.6 10.5 V11.6 L13 12.6 V14.5 H4.5 V12.6 L5.9 11.6 V10.5 C5.6 9.6 4.6 8.9 3.4 8.8 C2.3 8.7 1.4 7.8 1 6.5 Z" fill="{steel}"/>"""

# Globo de chat con trazo grueso (para pesar lo mismo que el yunque) y el martillo adentro.
FORGE = """<path d="M24 14 H76 C84 14 90 20 90 28 V60 C90 68 84 74 76 74 H48 L28 90 V74 H24 C16 74 10 68 10 60 V28 C10 20 16 14 24 14 Z" stroke="{steel}" stroke-width="8" stroke-linejoin="round" fill="none"/>
<path d="M33 63 L52 44" stroke="{ember}" stroke-width="9" stroke-linecap="round"/>
<rect x="45" y="29.5" width="30" height="15" rx="3" transform="rotate(45 60 37)" fill="{ember}"/>"""
FORGE_16 = """<path d="M4 2.5 H12 C13.4 2.5 14.5 3.6 14.5 5 V10 C14.5 11.4 13.4 12.5 12 12.5 H7.5 L4.5 15 V12.5 H4 C2.6 12.5 1.5 11.4 1.5 10 V5 C1.5 3.6 2.6 2.5 4 2.5 Z" stroke="{steel}" stroke-width="1.5" stroke-linejoin="round" fill="none"/>
<path d="M5.4 10.4 L8.2 7.6" stroke="{ember}" stroke-width="1.8" stroke-linecap="round"/>
<rect x="7.3" y="4.9" width="5" height="2.6" rx="0.5" transform="rotate(45 9.8 6.2)" fill="{ember}"/>"""

LOGOS = {"anvil_mcp": (ANVIL, ANVIL_16, "Anvil", "Mcp"), "forge_agent": (FORGE, FORGE_16, "Forge", "Agent")}


def svg(width: int, height: int, body: str, view: str = "") -> str:
    return '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="%s">\n%s\n</svg>\n' % (width, height, view or "0 0 %d %d" % (width, height), body)


def lockup(symbol: str, first: str, second: str, colors: dict) -> str:
    text = ('<text x="132" y="70" font-family="Space Grotesk, Inter, sans-serif" font-size="56" font-weight="700" fill="{text}">%s'
            '<tspan font-weight="500" fill="{muted}">%s</tspan></text>') % (first, second)
    body = '<rect width="460" height="120" fill="{bg}"/>\n<g transform="translate(12 10)">%s</g>\n%s' % (symbol, text)
    return svg(460, 120, body.format(**colors))


def main() -> None:
    OUT.mkdir(exist_ok=True)
    for name, (symbol, small, first, second) in LOGOS.items():
        (OUT / ("%s.svg" % name)).write_text(svg(100, 100, symbol.format(**DARK)))
        (OUT / ("%s_light.svg" % name)).write_text(svg(100, 100, symbol.format(**LIGHT)))
        (OUT / ("%s_16.svg" % name)).write_text(svg(16, 16, small.format(**DARK)))
        for suffix, colors in (("dark", DARK), ("light", LIGHT)):
            (OUT / ("%s_lockup_%s.svg" % (name, suffix))).write_text(lockup(symbol, first, second, colors))
    print("logos: %d archivos en %s" % (len(list(OUT.glob("*.svg"))), OUT))


if __name__ == "__main__":
    main()
