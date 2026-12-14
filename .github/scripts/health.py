"""Salud del código del addon: las reglas de CONSTRAINTS.md que se pueden medir.

Funciona como un trinquete: lo que ya estaba mal cuando se escribió la regla queda en
.github/health_baseline.json y no puede crecer; lo nuevo no puede entrar. Cuando algo se arregla,
la línea base tiene que bajar en el mismo commit (--update), así nadie vuelve a subirla sin verlo.

Reglas (los números, en CONSTRAINTS.md):
  file-size     un .gd del addon de más de FILE_MAX líneas
  func-size     una función de más de FUNC_MAX líneas
  nesting       una función con más de DEPTH_MAX niveles de indentación
  dead          una func/const/signal/var del addon que no se nombra en ningún otro lugar
  duplicate     dos archivos (o dos lugares de uno) con DUP_LINES líneas iguales seguidas
  layers        un preload que cruza una capa hacia arriba (LAYER_RULES)
  process-wait  esperar un proceso a mano en vez de TurnChecks.run_process
  dispatch      un _on_dock_action sin rama `_:` (una acción que no conoce se pierde en silencio)

Uso:
  python3 .github/scripts/health.py --check    falla si algo es nuevo, creció o ya se arregló sin bajar la base
  python3 .github/scripts/health.py --update   reescribe la línea base con lo que hay hoy
  python3 .github/scripts/health.py --report   lista todo lo que hay hoy, sin comparar
"""
import hashlib
import json
import os
import pathlib
import re
import sys

# ForgeAgent (el agente), AnvilMcp (el server MCP) y la librería común (dentro de AnvilMcp): ninguno hace
# preload de otro, salvo los dos plugins de la librería (ADDON_DEPENDS). La librería va antes que AnvilMcp:
# gana la carpeta más específica.
ADDONS = [pathlib.Path("addons/forge_agent"), pathlib.Path("addons/anvil_mcp/common"), pathlib.Path("addons/anvil_mcp")]
ADDON_DEPENDS = {"forge_agent": ["common"], "anvil_mcp": ["common"], "common": []}
BASELINE = pathlib.Path(".github/health_baseline.json")
FILE_MAX = 1000
FUNC_MAX = 80
DEPTH_MAX = 5
DUP_LINES = 8
# Una línea corta (`else:`, `return result`) no alcanza para decir que dos bloques son el mismo.
DUP_MIN_CHARS = 220

# Capas: de qué carpetas no puede hacer preload cada una (una flecha hacia arriba o un ciclo).
LAYER_RULES = {
    "core": ["session", "mcp", "oneshot", "ui", "completion", "acp", "editor", "review", "standalone"],
    "transport": ["session", "mcp", "oneshot", "ui", "completion", "acp", "editor", "review", "core"],
    "config": ["session", "mcp", "oneshot", "ui", "acp", "editor", "review"],
    "acp": ["session", "mcp", "oneshot", "ui", "editor", "review"],
    "session": ["ui", "standalone"],
    "mcp": ["ui", "standalone", "session", "acp", "oneshot"],
    "review": ["ui", "standalone"],
    "editor": ["ui", "standalone"],
    "oneshot": ["ui", "standalone"],
    "completion": ["ui", "session", "standalone"],
    "playtest": ["ui", "standalone"],
}
# El único lugar que espera un proceso a mano (los demás lo llaman).
PROCESS_WAIT_OWNER = "addons/anvil_mcp/common/core/turn_checks.gd"
PROCESS_WAIT = re.compile(r'"exited":\s*false,\s*"code"|state\s*:?=\s*\{"exited":\s*false')
# Funciones que llama el motor por su nombre, o que son la interfaz de una tool o un proveedor.
ENGINE_VIRTUAL = re.compile(
    r"^_(ready|process|physics_process|enter_tree|exit_tree|init|input|unhandled_input|unhandled_key_input"
    r"|gui_input|notification|draw|shortcut_input|initialize|finalize|run|build|clear|edit|handles"
    r"|make_visible|apply_changes|save_external_data|disable_plugin|enable_plugin|to_string"
    r"|validate_property|set|get|property_can_revert|property_get_revert|drop_data|can_drop_data"
    r"|structured_text_parser|recognize|recognize_path|setup_session|capture|has_capture|breakpoint_set_in_tree"
    r"|get_.*|has_.*|can_.*|is_.*|export_.*|begin_.*|end_.*|forward_.*|parse_.*|iter_.*|make_custom_tooltip"
    r"|supports_.*|filter_.*|on_.*|update_.*|create_.*|description|input_schema|execute|title|name|annotations"
    r"|output_schema|kind|path|category)$"
)


def addon_files() -> list:
    return sorted({p for addon in ADDONS for p in addon.rglob("*.gd")})


def addon_of(path: pathlib.Path) -> pathlib.Path:
    return next(addon for addon in ADDONS if path.is_relative_to(addon))


def functions(lines: list) -> list:
    """(nombre, primera línea 1-based, largo, profundidad) de cada func de primer nivel."""
    result = []
    i = 0
    while i < len(lines):
        m = re.match(r"(?:static )?func ([A-Za-z_0-9]+)", lines[i])
        if not m:
            i += 1
            continue
        j = i + 1
        depth = 0
        while j < len(lines) and (lines[j].startswith("\t") or not lines[j].strip() or lines[j].startswith("#")):
            text = lines[j]
            if text.strip() and not text.strip().startswith("#"):
                depth = max(depth, len(text) - len(text.lstrip("\t")))
            j += 1
        end = j
        while end > i and not lines[end - 1].strip():
            end -= 1
        result.append((m.group(1), i + 1, end - i, depth))
        i = j
    return result


def measure() -> dict:
    files = {p: p.read_text(encoding="utf-8").split("\n") for p in addon_files()}
    found = {k: {} for k in ["file-size", "func-size", "nesting", "dead", "duplicate", "layers", "process-wait", "dispatch"]}

    for path, lines in files.items():
        name = str(path)
        if len(lines) > FILE_MAX:
            found["file-size"][name] = len(lines)
        for func, _start, length, depth in functions(lines):
            if length > FUNC_MAX:
                found["func-size"][f"{name}::{func}"] = length
            if depth > DEPTH_MAX:
                found["nesting"][f"{name}::{func}"] = depth
        text = "\n".join(lines)
        addon = addon_of(path)
        layer = path.relative_to(addon).parts[0] if len(path.relative_to(addon).parts) > 1 else ""
        for target in re.findall(r'preload\("([^"]+)"\)', text):
            absolute = pathlib.Path(target[6:]) if target.startswith("res://") else pathlib.Path(os.path.normpath(path.parent / target))
            other = next((a for a in ADDONS if absolute.is_relative_to(a)), None)
            if other is not None and other != addon and other.name not in ADDON_DEPENDS[addon.name]:
                found["layers"][f"{name} -> {absolute}"] = 1
                continue
            resolved = str(absolute.relative_to(other)) if other is not None else ""
            top = resolved.split("/")[0] if "/" in resolved and other == addon else ""
            if top in LAYER_RULES.get(layer, []):
                found["layers"][f"{name} -> {resolved}"] = 1
        if name != PROCESS_WAIT_OWNER and PROCESS_WAIT.search(text):
            found["process-wait"][name] = len(PROCESS_WAIT.findall(text))
        if re.search(r"^func _on_dock_action\(", text, re.M):
            body = text[text.index("func _on_dock_action("):]
            next_func = re.search(r"\n(?:static )?func ", body[5:])
            body = body[: next_func.start() + 5] if next_func else body
            if not re.search(r"^\t\t_:", body, re.M):
                found["dispatch"][name] = 1

    # Código muerto: un nombre que aparece una sola vez en todo el repo (la declaración).
    corpus = []
    for base in ["addons", "tests"]:
        for p in pathlib.Path(base).rglob("*"):
            if p.suffix in {".gd", ".tscn", ".tres", ".cfg", ".json", ".sh"} and "tests/tmp" not in str(p) and p.is_file():
                corpus.append(p.read_text(encoding="utf-8", errors="ignore"))
    corpus.append(pathlib.Path("project.godot").read_text(encoding="utf-8"))
    counts = {}
    for word in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", "\n".join(corpus)):
        counts[word] = counts.get(word, 0) + 1
    for path, lines in files.items():
        text = "\n".join(lines)
        for kind, ident in re.findall(r"^(?:static )?(func|const|signal|var) ([A-Za-z_0-9]+)", text, re.M):
            if counts.get(ident, 0) <= 1 and not (kind == "func" and ENGINE_VIRTUAL.match(ident)):
                found["dead"][f"{path}::{kind} {ident}"] = 1

    # Duplicados: ventanas de DUP_LINES líneas (sin vacías ni comentarios) iguales en dos lugares.
    windows = {}
    for path, lines in files.items():
        code = [(i, l.strip()) for i, l in enumerate(lines) if l.strip() and not l.strip().startswith("#")]
        for k in range(len(code) - DUP_LINES + 1):
            block = [l for _, l in code[k : k + DUP_LINES]]
            if sum(len(l) for l in block) < DUP_MIN_CHARS or block[0].startswith(("@tool", "extends", "const ")):
                continue
            key = hashlib.sha1("\n".join(block).encode()).hexdigest()
            windows.setdefault(key, []).append((str(path), code[k][0]))
    for places in windows.values():
        if len(places) < 2:
            continue
        for a in range(len(places)):
            for b in range(a + 1, len(places)):
                (fa, la), (fb, lb) = sorted([places[a], places[b]])
                if fa == fb and abs(la - lb) < DUP_LINES:
                    continue
                found["duplicate"][f"{fa} | {fb}"] = found["duplicate"].get(f"{fa} | {fb}", 0) + 1
    return found


def compare(baseline: dict, now: dict) -> tuple:
    worse, better = [], []
    for rule, items in now.items():
        base = baseline.get(rule, {})
        for key, value in sorted(items.items()):
            if key not in base:
                worse.append(f"[{rule}] nuevo: {key} ({value})")
            elif value > base[key]:
                worse.append(f"[{rule}] creció: {key} ({base[key]} -> {value})")
        for key, value in sorted(base.items()):
            if key not in items:
                better.append(f"[{rule}] ya no está: {key}")
            elif items[key] < value:
                better.append(f"[{rule}] bajó: {key} ({value} -> {items[key]})")
    return worse, better


def main() -> int:
    mode = sys.argv[1] if len(sys.argv) > 1 else "--check"
    now = measure()
    if mode == "--report":
        for rule, items in now.items():
            print(f"## {rule}: {len(items)}")
            for key, value in sorted(items.items(), key=lambda kv: -kv[1]):
                print(f"  {value:>5}  {key}")
        return 0
    if mode == "--update":
        BASELINE.write_text(json.dumps(now, indent=1, sort_keys=True, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"{BASELINE}: " + ", ".join(f"{rule} {len(items)}" for rule, items in now.items()))
        return 0
    baseline = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else {}
    worse, better = compare(baseline, now)
    for line in worse:
        print(line)
    if worse:
        print("\nEsto rompe una regla de CONSTRAINTS.md. Arreglalo; si es una excepción justificada, explicala en el commit y corré --update.")
    for line in better:
        print(line)
    if better:
        print(f"\nMejoró: bajá la línea base en este mismo commit con `python3 {sys.argv[0]} --update`.")
    if not worse and not better:
        print("health: sin cambios respecto de la línea base (" + ", ".join(f"{r} {len(i)}" for r, i in now.items()) + ")")
    return 1 if worse or better else 0


if __name__ == "__main__":
    sys.exit(main())
