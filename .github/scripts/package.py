"""Arma el zip de ForgeAgent (addons/forge_agent/). AnvilMcp, con la librería común adentro, sale en su repo
(dannroda/anvil-mcp; acá es el submódulo addons/anvil_mcp). El zip del agente no trae la librería: si la
trajera, un gestor de plugins los vería como dueños de los mismos archivos. El de nombre viejo (godot-agent-harness-vX.zip, el del release puente) lleva solo STUB, la version.cfg de la
librería en su carpeta vieja: el updater de 0.6.x extrae addons/forge_anvil_common/ del zip del agente y,
si falta, no actualiza; al instalarla borra los scripts viejos de esa carpeta, y AnvilMcp borra el resto.

Toma lo que está en git de esas carpetas (nada de la config local ni del plugin de dev) y le
suma README.md, README.es.md, CHANGELOG.md y LICENSE dentro de la carpeta del plugin. Los links
relativos de los READMEs (wiki, capturas, CONTRIBUTING…) apuntan a archivos que no viajan en el zip:
pasan a URLs de GitHub fijadas al tag (las imágenes, a raw.githubusercontent.com).

Con `bridge` arma el zip del puente desde la 0.4.2 (m13-34): solo addons/godot_agent/, con
release/godot_agent/plugin.gd y un plugin.cfg con la versión. El release lo sube último, porque el
updater de la 0.4.2 elige el último .zip y extrae de él addons/godot_agent.

Uso: python3 .github/scripts/package.py <versión> <zip de salida> [forge|bridge]
"""

import io
import re
import subprocess
import sys
import tarfile
import zipfile

REPO = "dannroda/forge-agent"
PLUGINS = {"forge": "addons/forge_agent/"}
STUB = "addons/forge_anvil_common/version.cfg"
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
    files = tracked_addon_files(addon)
    # Solo el zip con el nombre viejo, el único que busca el updater de 0.6.x.
    if kind == "forge" and out.split("/")[-1].startswith("godot-agent-harness-"):
        files[STUB] = f'[plugin]\n\nversion="{version}"\n'.encode("utf-8")
    for name in EXTRA:
        data = open(name, "rb").read()
        if name.startswith("README"):
            data = absolute_links(data.decode("utf-8"), tag).encode("utf-8")
        files[addon + name] = data
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in sorted(files):
            archive.writestr(name, files[name])
    outside = [name for name in files if not name.startswith(addon) and name != STUB]
    if outside:
        sys.exit(f"archivos fuera de {addon}: {outside}")
    print(f"{out}: {len(files)} archivos, en {addon}")


if __name__ == "__main__":
    main()
