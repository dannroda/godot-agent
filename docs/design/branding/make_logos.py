"""Logos de AnvilMcp y ForgeAgent: escribe los SVG en docs/design/branding/logos/.

Uso: python3 docs/design/branding/make_logos.py

Genera para cada plugin el simbolo en oscuro y claro, el icono de 16 px, el tile redondeado,
el lockup horizontal en oscuro y claro, y la hoja completa (logo_sheet.svg).
"""
import pathlib

OUT = pathlib.Path(__file__).parent / "logos"

DARK = {
    "steel": "#C9CED8",
    "ember": "#F0A85A",
    "text": "#E4E7EE",
    "muted": "#A3AAB8",
    "bg": "#1D212B",
    "tile": "#262B38",
}
LIGHT = {
    "steel": "#3A4152",
    "ember": "#F0A85A",
    "text": "#3A4152",
    "muted": "#6B7280",
    "bg": "#F1F2F5",
}

ANVIL = (
    '<path d="M53.3 40.5 V20.5 M39.1 40.5 V32.8 L32.0 25.5 M67.4 40.5 V32.8 L74.5 25.5" '
    'stroke="{steel}" stroke-width="3.0" stroke-linecap="round" stroke-linejoin="round" fill="none"/>\n'
    '<circle cx="27.5" cy="20.8" r="6.1" fill="{ember}"/>\n'
    '<circle cx="53.3" cy="12.8" r="6.1" fill="{ember}"/>\n'
    '<circle cx="79.2" cy="20.8" r="6.1" fill="{ember}"/>\n'
    '<path d="M33.0 45.5 H93.5 Q95.0 45.5 95.0 47.0 V52.5 '
    'C95.0 54.0 89.5 55.2 85.7 55.7 C79.5 56.8 73.2 60.5 70.4 64.3 '
    'C68.2 67.5 67.4 70.5 67.4 73.0 V76.5 '
    'C67.4 80.8 73.5 84.5 81.3 86.5 V90.7 Q81.3 92.5 79.5 92.5 H66.1 '
    'Q53.3 84.5 40.9 92.5 H27.0 Q25.2 92.5 25.2 90.7 V86.5 '
    'C33.0 84.5 38.7 80.8 38.7 76.5 V73.0 '
    'C38.7 69.5 36.8 66.8 32.0 65.5 C23.5 63.2 15.5 60.5 10.5 56.5 '
    'C6.8 53.5 4.5 51.5 4.5 50.2 Q4.5 48.2 6.5 48.2 H31.5 V47.0 Q31.5 45.5 33.0 45.5 Z" fill="{steel}"/>'
)

ANVIL_16 = (
    '<path d="M8.5 6.5 V3.3 M6.3 6.5 V5.2 L5.1 4.1 M10.8 6.5 V5.2 L11.9 4.1" '
    'stroke="{steel}" stroke-width="0.8" stroke-linecap="round" stroke-linejoin="round" fill="none"/>\n'
    '<circle cx="4.4" cy="3.3" r="1.15" fill="{ember}"/>\n'
    '<circle cx="8.5" cy="2.0" r="1.15" fill="{ember}"/>\n'
    '<circle cx="12.7" cy="3.3" r="1.15" fill="{ember}"/>\n'
    '<path d="M5.3 7.3 H14.9 Q15.2 7.3 15.2 7.6 V8.4 '
    'C15.2 8.7 14.3 8.9 13.7 9.0 C12.7 9.2 11.7 9.7 11.3 10.3 '
    'C10.9 10.8 10.8 11.3 10.8 11.7 V12.2 '
    'C10.8 12.9 11.8 13.5 13.0 13.8 V14.5 Q13.0 14.8 12.7 14.8 H10.6 '
    'Q8.5 13.5 6.5 14.8 H4.3 Q4.0 14.8 4.0 14.5 V13.8 '
    'C5.3 13.5 6.2 12.9 6.2 12.2 V11.7 '
    'C6.2 11.1 5.9 10.7 5.1 10.5 C3.8 10.1 2.5 9.7 1.7 9.0 '
    'C1.1 8.6 0.7 8.2 0.7 8.0 Q0.7 7.7 1.1 7.7 H5.0 V7.6 Q5.0 7.3 5.3 7.3 Z" fill="{steel}"/>'
)

FORGE = (
    '<path d="M19.7 10.5 H80.3 A11 11 0 0 1 91.3 21.5 V65.0 A11 11 0 0 1 80.3 76.0 '
    'H44.5 L25.6 89.5 V76.0 H19.7 A11 11 0 0 1 8.7 65.0 V21.5 A11 11 0 0 1 19.7 10.5 Z" '
    'stroke="{steel}" stroke-width="4.4" stroke-linejoin="round" stroke-linecap="round" fill="none"/>\n'
    '<path d="M33.5 57.5 L54.5 36.5" stroke="{ember}" stroke-width="8.0" stroke-linecap="round"/>\n'
    '<path d="M46.8 25.0 H56.2 Q57.8 25.0 59.0 26.2 L70.3 37.5 Q71.5 38.7 70.3 39.9 '
    'L64.7 45.7 Q63.5 46.9 62.3 45.7 L43.7 29.7 Q42.5 28.5 43.7 27.3 L45.3 25.7 Q46.0 25.0 46.8 25.0 Z" fill="{ember}"/>'
)

FORGE_16 = (
    '<path d="M3.2 1.7 H12.8 A1.8 1.8 0 0 1 14.6 3.5 V10.4 A1.8 1.8 0 0 1 12.8 12.2 '
    'H7.1 L4.1 14.4 V12.2 H3.2 A1.8 1.8 0 0 1 1.4 10.4 V3.5 A1.8 1.8 0 0 1 3.2 1.7 Z" '
    'stroke="{steel}" stroke-width="1.1" stroke-linejoin="round" stroke-linecap="round" fill="none"/>\n'
    '<path d="M5.4 9.2 L8.7 5.9" stroke="{ember}" stroke-width="1.4" stroke-linecap="round"/>\n'
    '<path d="M7.5 4.0 H9.0 Q9.3 4.0 9.5 4.2 L11.3 6.0 Q11.5 6.2 11.3 6.4 '
    'L10.4 7.3 Q10.2 7.5 10.0 7.3 L7.0 4.8 Q6.8 4.6 7.0 4.4 L7.3 4.1 Q7.4 4.0 7.5 4.0 Z" fill="{ember}"/>'
)

LOGOS = {
    "anvil_mcp": (ANVIL, ANVIL_16, "Anvil", "Mcp", 55.5, 3.0),
    "forge_agent": (FORGE, FORGE_16, "Forge", "Agent", 29.0, 2.5),
}

FONT_FAMILY = "'Space Grotesk', 'Inter', 'DejaVu Sans', sans-serif"


def svg(width: int, height: int, body: str, view: str = "") -> str:
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="%s">\n'
        "%s\n"
        "</svg>\n"
    ) % (width, height, view or "0 0 %d %d" % (width, height), body)


def wordmark(first: str, second: str, x: int, y: int, size: int, colors: dict) -> str:
    return (
        '<text x="%d" y="%d" font-family="%s" font-size="%d" font-weight="700" '
        'letter-spacing="-0.02em" fill="%s">%s'
        '<tspan font-weight="400" fill="%s">%s</tspan></text>'
    ) % (x, y, FONT_FAMILY, size, colors["text"], first, colors["muted"], second)


def lockup_body(symbol: str, first: str, second: str, colors: dict, dx: float = 0.0, dy: float = 0.0) -> str:
    text = wordmark(first, second, 108 + dx, 74 + dy, 52, colors)
    return '<g transform="translate(%.1f %.1f) scale(0.84)">\n%s\n</g>\n%s' % (
        8 + dx,
        16 + dy,
        symbol.format(**colors),
        text,
    )


def lockup(symbol: str, first: str, second: str, colors: dict, dx: float = 0.0, dy: float = 0.0) -> str:
    body = '<rect width="460" height="120" fill="%s"/>\n%s' % (
        colors["bg"],
        lockup_body(symbol, first, second, colors, dx, dy),
    )
    return svg(460, 120, body)


def tile(symbol: str) -> str:
    body = '<rect width="128" height="128" rx="22" fill="%s"/>\n<g transform="translate(16 16) scale(0.96)">\n%s\n</g>' % (
        DARK["tile"],
        symbol.format(**DARK),
    )
    return svg(128, 128, body)


def logo_sheet() -> str:
    parts = [
        '<rect width="1200" height="900" fill="%s"/>' % DARK["bg"],
        # Top row: two 296x296 rounded square tiles (#262B38) side by side
        '<g transform="translate(172 108)">',
        '<rect width="296" height="296" rx="52" fill="%s"/>' % DARK["tile"],
        '<g transform="translate(38 38) scale(2.2)">\n%s\n</g>' % ANVIL.format(**DARK),
        "</g>",
        '<g transform="translate(732 108)">',
        '<rect width="296" height="296" rx="52" fill="%s"/>' % DARK["tile"],
        '<g transform="translate(38 38) scale(2.2)">\n%s\n</g>' % FORGE.format(**DARK),
        "</g>",
        # Middle row: horizontal lockups on #1D212B (centered under tiles at x=320, x=880; y=532)
        '<g transform="translate(90 472)">\n%s\n</g>' % lockup_body(ANVIL, "Anvil", "Mcp", DARK, 55.5, 3.0),
        '<g transform="translate(650 472)">\n%s\n</g>' % lockup_body(FORGE, "Forge", "Agent", DARK, 29.0, 2.5),
        # Bottom row: full-width #F1F2F5 band with dark-on-light lockups (centered at x=320, x=880; y=780)
        '<rect y="660" width="1200" height="240" fill="%s"/>' % LIGHT["bg"],
        '<g transform="translate(90 720)">\n%s\n</g>' % lockup_body(ANVIL, "Anvil", "Mcp", LIGHT, 55.5, 3.0),
        '<g transform="translate(650 720)">\n%s\n</g>' % lockup_body(FORGE, "Forge", "Agent", LIGHT, 29.0, 2.5),
    ]
    return svg(1200, 900, "\n".join(parts))


def main() -> None:
    OUT.mkdir(exist_ok=True)
    for name, (symbol, small, first, second, dx, dy) in LOGOS.items():
        (OUT / ("%s.svg" % name)).write_text(svg(100, 100, symbol.format(**DARK)))
        (OUT / ("%s_light.svg" % name)).write_text(svg(100, 100, symbol.format(**LIGHT)))
        (OUT / ("%s_16.svg" % name)).write_text(svg(16, 16, small.format(**DARK)))
        (OUT / ("%s_tile.svg" % name)).write_text(tile(symbol))
        for suffix, colors in (("dark", DARK), ("light", LIGHT)):
            (OUT / ("%s_lockup_%s.svg" % (name, suffix))).write_text(lockup(symbol, first, second, colors, dx, dy))
    (OUT / "logo_sheet.svg").write_text(logo_sheet())
    print("logos: %d archivos en %s" % (len(list(OUT.glob("*.svg"))), OUT))


if __name__ == "__main__":
    main()
