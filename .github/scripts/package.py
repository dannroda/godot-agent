"""Arma un zip del release: el de ForgeAgent (addons/forge_agent/) o el de AnvilMcp (addons/anvil_mcp/), cada uno
con la librería común (addons/forge_anvil_common/), que es la misma en los dos.

Toma lo que está en git de esas carpetas (nada de la config local ni del plugin de dev) y le
suma README.md, README.es.md, CHANGELOG.md y LICENSE dentro de la carpeta del plugin. Los links
relativos de los READMEs (wiki, capturas, CONTRIBUTING…) apuntan a archivos que no viajan en el zip:
pasan a URLs de GitHub fijadas al tag (las imágenes, a raw.githubusercontent.com).

Con `bridge` arma el zip del puente desde la 0.4.2 (m13-34): solo addons/godot_agent/, con
release/godot_agent/plugin.gd y un plugin.cfg con la versión. El release lo sube último, porque el
updater de la 0.4.2 elige el último .zip y extrae de él addons/godot_agent.

Uso: python3 .github/scripts/package.py <versión> <zip de salida> [forge|anvil|bridge]
"""

import io
import re
import subprocess
import sys
import tarfile
import zipfile

REPO = "dannroda/godot-agent"
PLUGINS = {"forge": "addons/forge_agent/", "anvil": "addons/anvil_mcp/"}
COMMON = "addons/forge_anvil_common/"
EXTRA = ["README.md", "README.es.md", "CHANGELOG.md", "LICENSE"]
IMAGE_EXTENSIONS = (".png", ".jpg", ".jpeg", ".gif", ".svg", ".webp")
# Markdown [texto](destino) y HTML src="destino".
LINK = re.compile(r'(\]\(|src=")([^)"#][^)"]*)')


def absolute_links(text: str, tag: str) -> str:
    def fix(match: re.Match) -> str:
        prefix, target = match.group(1), match.group(2)
        path = target.split("#")[0]
        if re.match(r"^[a-z]+:", target) or path in EXTRA:
            return match.group(0)
        if path.lower().endswith(IMAGE_EXTENSIONS):
            return f"{prefix}https://raw.githubusercontent.com/{REPO}/{tag}/{target}"
        return f"{prefix}https://github.com/{REPO}/blob/{tag}/{target}"

    return LINK.sub(fix, text)


def tracked_addon_files(*folders: str) -> dict[str, bytes]:
    archive = subprocess.run(["git", "archive", "--format=tar", "HEAD", *folders], check=True, capture_output=True).stdout
    files = {}
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        for member in tar.getmembers():
            if member.isfile():
                files[member.name] = tar.extractfile(member).read()
    return files


BRIDGE = "addons/godot_agent/"
BRIDGE_CFG = """[plugin]

name="ForgeAgent (update)"
description="Moves an update from 0.4.2 to ForgeAgent and AnvilMcp, then removes itself."
author="DTO"
version="%s"
script="plugin.gd"
"""


def bridge(version: str, out: str) -> None:
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr(BRIDGE + "plugin.cfg", BRIDGE_CFG % version)
        archive.writestr(BRIDGE + "plugin.gd", open("release/godot_agent/plugin.gd", "rb").read())
    print(f"{out}: puente, en {BRIDGE}")


def main() -> None:
    version, out = sys.argv[1], sys.argv[2]
    kind = sys.argv[3] if len(sys.argv) > 3 else "forge"
    if kind == "bridge":
        bridge(version, out)
        return
    addon = PLUGINS[kind]
    tag = f"v{version}"
    files = tracked_addon_files(addon, COMMON)
    for name in EXTRA:
        data = open(name, "rb").read()
        if name.startswith("README"):
            data = absolute_links(data.decode("utf-8"), tag).encode("utf-8")
        files[addon + name] = data
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in sorted(files):
            archive.writestr(name, files[name])
    outside = [name for name in files if not name.startswith((addon, COMMON))]
    if outside:
        sys.exit(f"archivos fuera de {addon} y {COMMON}: {outside}")
    if not any(name.startswith(COMMON) for name in files):
        sys.exit(f"falta {COMMON} en el zip")
    print(f"{out}: {len(files)} archivos, en {addon} y {COMMON}")


if __name__ == "__main__":
    main()
