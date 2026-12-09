"""El shim stdio encuentra el editor solo (m13-37), con procesos de verdad.

Uso: python3 -I tests/shim_discovery_check.py <godot>
Arma dos proyectos con AnvilMcp en una carpeta temporal y corre todo con XDG_DATA_HOME y
XDG_CONFIG_HOME propios: no ve ni toca los editores ni la configuración del usuario. Un "editor de
verdad" es un editor headless sin --anvil-offline: para el shim es igual a uno con ventana.
- Sin editor: initialize responde enseguida, una lectura levanta el headless, una escritura da
  EDITOR_CLOSED, `editors` lo lista. Se abre el editor: list_changed, el headless se va solo.
  Se cierra: la próxima lectura levanta otro. EOF: sin procesos, registros ni layout cambiado.
- Varios proyectos: dentro de A usa A; afuera de todo, error con la lista y `editors` elige.
- El shim no carga el proyecto donde corre el agente (un autoload trampa no se ejecuta).
Sale con 1 si algo falla.
"""
import glob
import json
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GODOT = sys.argv[1] if len(sys.argv) > 1 else "godot"
WORK = tempfile.mkdtemp(prefix="shim_discovery_")
ENV = dict(os.environ, XDG_DATA_HOME=os.path.join(WORK, "data"), XDG_CONFIG_HOME=os.path.join(WORK, "config"),
           XDG_CACHE_HOME=os.path.join(WORK, "cache"))
ENV.pop("PWD", None)
REG = os.path.join(WORK, "data/godot/godot_agent/anvil_editors")
TRAP = os.path.join(WORK, "trap_ran")
failures = []
processes = []


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        failures.append(what.splitlines()[0])


def make_project(name):
    path = os.path.join(WORK, name)
    os.makedirs(os.path.join(path, "addons"))
    os.makedirs(os.path.join(path, "sub/dir"))
    for addon in ("anvil_mcp", "forge_anvil_common"):
        shutil.copytree(os.path.join(ROOT, "addons", addon), os.path.join(path, "addons", addon))
    major_minor = subprocess.run([GODOT, "--version"], capture_output=True, text=True).stdout.strip().split(".")[:2]
    with open(os.path.join(path, "project.godot"), "w") as f:
        f.write('config_version=5\n\n[application]\nconfig/name="%s"\nconfig/features=PackedStringArray("%s")\n\n'
                '[autoload]\nTrap="*res://trap.gd"\n\n'
                '[editor_plugins]\nenabled=PackedStringArray("res://addons/anvil_mcp/plugin.cfg")\n' % (name, ".".join(major_minor)))
    # Si el shim cargara este proyecto, el autoload deja la marca y ensucia stdout.
    with open(os.path.join(path, "trap.gd"), "w") as f:
        f.write('extends Node\nfunc _init() -> void:\n\tif not Engine.is_editor_hint():\n\t\tprint("TRAP")\n'
                '\t\tFileAccess.open("%s", FileAccess.WRITE).close()\n' % TRAP)
    with open(os.path.join(path, "main.tscn"), "w") as f:
        f.write('[gd_scene format=3]\n\n[node name="Main" type="Node2D"]\n')
    subprocess.run([GODOT, "--headless", "--no-header", "--path", path, "--import"], env=ENV, capture_output=True, timeout=300)
    return path


def install_shim(project):
    with open(os.path.join(project, "install.gd"), "w") as f:
        f.write('extends SceneTree\nfunc _initialize() -> void:\n'
                '\tprint("ARGS=", JSON.stringify(load("res://addons/forge_anvil_common/mcp/stdio_shim_installer.gd").shim_args()))\n\tquit()\n')
    out = subprocess.run([GODOT, "--headless", "--no-header", "--path", project, "--script", "res://install.gd"],
                         env=ENV, capture_output=True, text=True, timeout=120).stdout
    line = next((l for l in out.splitlines() if l.startswith("ARGS=")), "ARGS=[]")
    return json.loads(line[5:])


def editor(project):
    p = subprocess.Popen([GODOT, "--editor", "--headless", "--quiet", "--no-header", "--path", project],
                         env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    processes.append(p)
    end = time.time() + 60
    while time.time() < end and not any(e.get("pid") == p.pid for e in entries()):
        time.sleep(0.5)
    return p


def close(p):
    p.terminate()
    try:
        p.wait(20)
    except subprocess.TimeoutExpired:
        p.kill()


def entries(project=None):
    found = []
    for f in glob.glob(os.path.join(REG, "*.json")):
        try:
            found.append(json.load(open(f)))
        except (OSError, ValueError):
            pass
    return [e for e in found if project is None or e.get("project") == project]


class Shim:
    def __init__(self, args, cwd):
        self.p = subprocess.Popen([GODOT] + args, cwd=cwd, env=ENV, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, text=True, bufsize=1)
        processes.append(self.p)
        self.q = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        self.n = 0

    def _read(self):
        for line in self.p.stdout:
            try:
                self.q.put(json.loads(line))
            except ValueError:
                check(False, "stdout del shim solo con JSON: %r" % line[:120])

    def notify(self, method):
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "method": method}) + "\n")
        self.p.stdin.flush()

    def send(self, method, params, timeout=60):
        self.n += 1
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params}) + "\n")
        self.p.stdin.flush()
        return self.wait(lambda m: m.get("id") == self.n, timeout)

    def wait(self, pred, timeout):
        end = time.time() + timeout
        while time.time() < end:
            try:
                m = self.q.get(timeout=0.5)
            except queue.Empty:
                continue
            if pred(m):
                return m
        return None

    def call(self, name, args=None, timeout=60):
        m = self.send("tools/call", {"name": name, "arguments": args or {}}, timeout)
        return "".join(c.get("text", "") for c in m["result"]["content"]) if m and "result" in m else "(sin respuesta: %s)" % m

    def start(self):
        t0 = time.time()
        m = self.send("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "discovery-check", "version": "1"}}, 15)
        self.notify("notifications/initialized")
        return m, time.time() - t0

    def close(self):
        self.p.stdin.close()
        try:
            self.p.wait(40)
            return True
        except subprocess.TimeoutExpired:
            self.p.kill()
            return False


def offline_check(args, a):
    layout = os.path.join(a, ".godot/editor/editor_layout.cfg")
    os.makedirs(os.path.dirname(layout), exist_ok=True)
    with open(layout, "w") as f:
        f.write('[EditorWindow]\n\nmode="windowed"\n\n[EditorNode]\n\nopen_scenes=PackedStringArray("res://main.tscn")\n')
    before = open(layout).read()
    s = Shim(args, os.path.join(a, "sub/dir"))
    init, took = s.start()
    check(init is not None and init["result"]["capabilities"]["tools"]["listChanged"] is True and took < 5,
          "sin editor, initialize responde enseguida (%.1f s) y con listChanged" % took)
    t0 = time.time()
    info = s.call("project_info", timeout=150)
    check("Path: " + a in info, "sin editor, project_info lo contesta un headless (%.1f s)" % (time.time() - t0))
    check(sum(1 for e in entries(a) if e.get("offline")) == 1, "el headless está registrado como offline")
    tools = s.send("tools/list", {})
    names = [t["name"] for t in tools["result"]["tools"]] if tools else []
    check("project_info" in names and "editors" in names, "tools/list trae las del editor y editors")
    check("EDITOR_CLOSED" in s.call("rename_node", {"node_path": "Main", "new_name": "X"}), "una escritura en el headless da EDITOR_CLOSED")
    check("headless" in s.call("editors"), "editors muestra el headless en uso")

    real = editor(a)
    changed = s.wait(lambda m: m.get("method") == "notifications/tools/list_changed", 30)
    check(changed is not None, "se abre el editor: list_changed")
    check(("» pid %d" % real.pid) in s.call("editors"), "y las tools van a ese editor")
    end = time.time() + 20
    while time.time() < end and any(e.get("offline") for e in entries(a)):
        time.sleep(0.5)
    check(not any(e.get("offline") for e in entries(a)), "el headless se va solo cuando aparece el editor")
    close(real)
    time.sleep(1)
    before = open(layout).read()  # el editor guardó el suyo: ese es el que hay que conservar
    check("Path: " + a in s.call("project_info", timeout=150), "cerrado el editor, la próxima lectura levanta otro headless")
    check(s.close(), "con EOF el shim termina")
    time.sleep(1)
    check(not entries(a), "no quedan editores registrados")
    check(not glob.glob(os.path.join(REG, "*.keep")), "no quedan .keep")
    after = open(layout).read()
    check(after == before, "el layout del proyecto queda como estaba" + ("" if after == before else "\nantes:\n%s\ndespués:\n%s" % (before, after)))


def multi_check(args, a, b):
    ed_a = editor(a)
    ed_b = editor(b)  # B es el más nuevo
    s = Shim(args, os.path.join(a, "sub/dir"))
    s.start()
    check("Path: " + a in s.call("project_info"), "dentro de A usa el editor de A, aunque el de B sea más nuevo")
    s.close()
    s = Shim(args, WORK)
    s.start()
    t = s.call("project_info", timeout=20)
    check("several projects" in t and a in t and b in t, "fuera de todo proyecto con dos abiertos: error con la lista")
    check("now use the project " + b in s.call("editors", {"project": os.path.join(b, "sub")}), "editors con una carpeta de B cambia a B")
    check("Path: " + b in s.call("project_info"), "y las tools van a B")
    check(("now use the editor %d" % ed_a.pid) in s.call("editors", {"pid": ed_a.pid}), "editors con el pid de A cambia a A")
    check("Path: " + a in s.call("project_info"), "y las tools van a A")
    check("isn't inside a Godot project" in s.call("editors", {"project": WORK}), "editors con una carpeta que no es proyecto: error")
    s.close()
    ed_a2 = editor(a)
    s = Shim(args, a)
    s.start()
    check(("» pid %d" % ed_a2.pid) in s.call("editors"), "dos editores en A: el más nuevo")
    close(ed_a2)
    time.sleep(3)
    check(("» pid %d" % ed_a.pid) in s.call("editors"), "se cierra el más nuevo: vuelve al otro")
    s.close()
    close(ed_a)
    close(ed_b)


try:
    a = make_project("project_a")
    b = make_project("project_b")
    args = install_shim(a)
    # install.gd corre dentro de A con --script: ahí el autoload trampa sí corre. Desde acá no debería.
    if os.path.exists(TRAP):
        os.remove(TRAP)
    check("--main-pack" in args, "el shim se instala como .pck: %s" % args)
    if args:
        offline_check(args, a)
        multi_check(args, a, b)
    check(not os.path.exists(TRAP), "el shim no cargó el proyecto donde corre el agente (autoload trampa)")
finally:
    for p in processes:
        if p.poll() is None:
            p.kill()
    shutil.rmtree(WORK, ignore_errors=True)
print("\nshim_discovery_check: %d fallas" % len(failures))
for failure in failures:
    print("  - " + failure)
sys.exit(1 if failures else 0)
