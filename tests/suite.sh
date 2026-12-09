#!/bin/sh
# La suite de checks en un solo lugar (m16-12): lo que corre el CI y todo lo que no gasta tokens ni red.
#   tests/suite.sh ci|full [godot]   corre el perfil entero, sigue aunque falle uno, imprime una tabla
#                                    PASS/FAIL con los segundos y sale con 1 si algo falló.
#   tests/suite.sh run <check> [godot]   uno solo (los steps de .github/workflows/ci.yml).
#   tests/suite.sh list ci|full      los nombres del perfil.
#   tests/suite.sh check-ci          ci.yml tiene un step `suite.sh run <check>` por cada check de ci.
# ci: antes de mergear a sm/next2. full: antes de un release, en 4.7.2 y en la beta.
# Los checks del editor van por tests/run_in_xvfb.sh (Xvfb, OpenGL por software): hace falta xvfb-run.
# SUITE_LOGS=<carpeta> guarda la salida de cada check (por defecto, una carpeta temporal).
# Afuera a propósito: los que gastan tokens (claude-*, *_session_check, claude_smoke_check,
# stream_json_probe), los que usan red o el CLI real (asset_check.sh, first_run_check.sh,
# extensions_cli_check.gd, skills_check.sh) y los que solo sacan capturas (*-shots, ux_tour.sh).
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

# nombre:perfil:tope en segundos (de los Xvfb; ~3 veces lo que tardan en 4.7.2)
CHECKS="
run_all:ci:600
acp:ci:300
oneshot_loop:ci:300
regressions:ci:300
export:ci:300
plugin_cycle:ci:500
run:ci:280
review:ci:200
run-error:ci:150
debug:ci:150
external:ci:120
edit:ci:150
mcp:ci:120
alone-forge:ci:150
alone-anvil:ci:150
shim-discovery:ci:600
plan:ci:150
checks:ci:150
ask-menu:ci:120
hooks:ci:120
turn-marks:ci:120
ui-modes:ci:150
second-opinion:ci:120
instances:ci:150
bake:ci:150
playtest-loop:ci:150
restart:ci:150
resume:ci:150
quit:ci:150
sync:full:120
oneshot:full:150
long:full:120
completion:full:120
login:full:120
queue:full:120
auto:full:120
remote:full:120
pending:full:120
profile:full:120
bake-lightmaps:full:300
cycle:full:450
i18n:full:120
history:full:120
sessions:full:120
ui-basic:full:120
variants:full:480
ui-crash:full:120
ui-markdown:full:120
ui-long-permission:full:120
ui-quota:full:120
ui-quota-busy:full:120
ui-harness-prompt:full:120
ui-handoff:full:120
ui-memory:full:120
ui-recipe:full:120
ui-path-rules:full:120
ui-plan-criteria:full:150
ui-tooltips:ci:150
crash:full:400
"

usage() {
	echo "uso: $0 ci|full [godot] · run <check> [godot] · list ci|full · check-ci" >&2
	exit 2
}

# Los nombres de un perfil: ci son los de ci; full, todos.
names() {
	echo "$CHECKS" | while IFS=: read -r name profile _; do
		[ -n "$name" ] || continue
		if [ "$1" = full ] || [ "$profile" = "$1" ]; then echo "$name"; fi
	done
}

timeout_of() {
	echo "$CHECKS" | while IFS=: read -r name _ seconds; do
		if [ "$name" = "$1" ]; then echo "$seconds"; fi
	done
}

# Corre el comando y además falla si Godot avisó fugas al salir: objetos, RIDs o recursos que
# quedaron vivos (m16-14). run_all terminaba con 46 objetos y 11 recursos sin que nada fallara, y un
# ciclo de referencias nuevo pasaba desapercibido. Con --verbose, Godot dice cuáles son.
without_leaks() {
	out="$(mktemp "${TMPDIR:-/tmp}/suite_leaks.XXXXXX")"
	"$@" > "$out" 2>&1
	code=$?
	cat "$out"
	leaks="$(grep -E "leaked at exit|were leaked|resources still in use at exit" "$out")"
	rm -f "$out"
	if [ -n "$leaks" ]; then
		echo "suite: quedaron fugas al salir (correlo con --verbose para ver cuáles):"
		echo "$leaks"
		[ "$code" = 0 ] && code=1
	fi
	return "$code"
}

# Corre un check con el binario $G; el código de salida es el del check.
run_check() {
	name="$1"
	limit="$(timeout_of "$name")"
	if [ -z "$limit" ]; then
		echo "suite: no hay un check \"$name\" (tests/suite.sh list full)" >&2
		return 2
	fi
	xvfb() { XRUN_TIMEOUT="$limit" tests/run_in_xvfb.sh "$G" "$@"; }
	headless() { timeout "$limit" "$G" --headless --path . --script "$@"; }
	shots="${SUITE_LOGS:-${TMPDIR:-/tmp}}"
	case "$name" in
		run_all) without_leaks headless tests/run_all.gd ;;
		acp) headless tests/acp_session_check.gd ;;
		oneshot_loop) headless tests/oneshot_check.gd ;;
		regressions) timeout "$limit" sh tests/regressions_cli_check.sh "$G" ;;
		export) headless tests/export_check.gd ;;
		plugin_cycle) headless tests/plugin_cycle_check.gd ;;
		i18n) GODOT_AGENT_LANGUAGE=es xvfb --godot-agent-i18n-test ;;
		history) xvfb "--godot-agent-history-test=$shots/history.png" ;;
		sessions) xvfb "--godot-agent-sessions-test=$shots/sessions" ;;
		ui-*)
			scenario="$(echo "${name#ui-}" | tr - _)"
			case "$scenario" in basic|crash) ;; *) scenario="ui_$scenario" ;; esac
			xvfb "--godot-agent-ui-test=$scenario" ;;
		instances)
			# m11-50: otro editor con el puerto del debugger (6007, el de siempre). Este escucha en el
			# siguiente, y las instancias extra tienen que ir ahí y no a remote_port. Si ya está tomado
			# (el editor del usuario, otro check), mejor: es el mismo caso.
			python3 -c 'import socket, sys, time
s = socket.socket()
try:
    s.bind(("127.0.0.1", 6007)); s.listen(1)
except OSError:
    sys.exit(0)
time.sleep(int(sys.argv[1]))' "$limit" &
			holder=$!
			sleep 1
			xvfb --godot-agent-instances-test
			code=$?
			kill "$holder" 2>/dev/null
			return "$code" ;;
		# Compatibility (opengl3, el de los demás checks) no hornea lightmaps: este va con Vulkan.
		bake-lightmaps) XRUN_RENDERING_DRIVER=vulkan xvfb --godot-agent-bake-test --godot-agent-bake-lightmaps ;;
		crash) timeout "$limit" sh tests/crash_check.sh "$G" ;;
		# m13-37: el shim stdio encuentra el editor solo, levanta el headless de lectura y elige entre varios.
		shim-discovery) timeout "$limit" python3 -I tests/shim_discovery_check.py "$G" ;;
		quit) XRUN_TIMEOUT="$limit" timeout "$((limit + 30))" sh tests/quit_check.sh "$G" ;;
		*) xvfb "--godot-agent-$name-test" ;;
	esac
}

G="godot"
case "$1" in
	list)
		[ "$2" = ci ] || [ "$2" = full ] || usage
		names "$2"
		;;
	check-ci)
		# ci.yml reparte los checks en grupos del matrix (unit, game, editor) que corren a la vez: cada
		# step `suite.sh run <check>` tiene un if con un grupo que existe, y cada check de ci está en
		# exactamente un step. Un grupo mal escrito haría que el step no corra nunca, sin fallar.
		steps="$(awk '
			/^        group: \[/ { gsub(/.*\[|\].*| /, ""); print "GROUPS " $0 }
			/^      - / { group = "" }
			/matrix\.group == / { match($0, /matrix\.group == \x27[^\x27]*\x27/); group = substr($0, RSTART + 17, RLENGTH - 18) }
			/tests\/suite\.sh run / { n = split($0, w, " "); for (i = 1; i < n - 1; i++) if (w[i] == "tests/suite.sh" && w[i + 1] == "run") print "STEP " w[i + 2] " " (group == "" ? "-" : group) }
		' .github/workflows/ci.yml)"
		groups=",$(echo "$steps" | awk '/^GROUPS / { print $2 }'),"
		missing=0
		for name in $(names ci); do
			count=$(echo "$steps" | awk -v n="$name" '$1 == "STEP" && $2 == n' | wc -l)
			if [ "$count" = 0 ]; then
				echo "suite: ci.yml no corre \"$name\" (falta un step con tests/suite.sh run $name)"
				missing=1
			elif [ "$count" -gt 1 ]; then
				echo "suite: ci.yml corre \"$name\" en $count steps (tiene que estar en un solo grupo)"
				missing=1
			fi
		done
		for step in $(echo "$steps" | awk '$1 == "STEP" { print $2 ":" $3 }'); do
			group="${step#*:}"
			case "$groups" in
				*",$group,"*) ;;
				*) echo "suite: el step de \"${step%%:*}\" en ci.yml no tiene un grupo del matrix ($group; hay $(echo "$groups" | sed "s/^,//; s/,$//")): no correría nunca"; missing=1 ;;
			esac
		done
		[ "$missing" = 0 ] && echo "suite: ci.yml corre los $(names ci | wc -l) checks de ci, cada uno en un grupo del matrix"
		exit "$missing"
		;;
	run)
		[ -n "$2" ] || usage
		G="${3:-godot}"
		run_check "$2"
		;;
	ci|full)
		G="${2:-godot}"
		LOGS="${SUITE_LOGS:-$(mktemp -d "${TMPDIR:-/tmp}/suite.XXXXXX")}"
		mkdir -p "$LOGS"
		export SUITE_LOGS="$LOGS"
		failed=""
		table=""
		for name in $(names "$1"); do
			start=$(date +%s)
			run_check "$name" > "$LOGS/$name.log" 2>&1
			code=$?
			seconds=$(( $(date +%s) - start ))
			if [ "$code" = 0 ]; then result=PASS; else result="FAIL ($code)"; failed="$failed $name"; fi
			line="$(printf '%-20s %-9s %4ss' "$name" "$result" "$seconds")"
			echo "$line"
			table="$table$line
"
		done
		echo
		echo "suite $1 ($("$G" --version | head -1)), salida en $LOGS:"
		printf '%s' "$table"
		if [ -n "$failed" ]; then
			echo "FALLARON:$failed"
			exit 1
		fi
		echo "todo PASS"
		;;
	*) usage ;;
esac
