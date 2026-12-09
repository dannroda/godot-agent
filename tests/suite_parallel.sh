#!/bin/bash
# El perfil de tests/suite.sh repartido entre N clones del repo que corren a la vez: en serie, full
# tarda ~30 min por versión de Godot porque cada check abre un editor en el mismo proyecto.
#   tests/suite_parallel.sh ci|full <carpeta> [jobs] [godot...]
# <carpeta> guarda los clones (se reusan) y los logs; conviene en un disco con espacio. Los clones
# quedan en el HEAD de este checkout: lo que no está commiteado no se prueba.
# Aislado por clon, porque se pisaban:
# - el repo: clones y no worktrees, que comparten las ramas (variants y sessions crean agent/copy-<hora>).
# - XDG_DATA_HOME/CONFIG/CACHE: user:// sale de ~/.local/share/godot/app_userdata/<nombre del proyecto>,
#   igual en todos. Arrancan con una copia de tus editor_settings y del cache de docs (search_api lo lee).
# - el display de Xvfb: uno fijo por clon (XRUN_DISPLAY); con xvfb-run -a dos caían en el mismo.
# - /tmp/packtmp, donde Godot arma el zip al exportar (no mira TMPDIR): export y crash no corren a la vez.
# Lo que falla se reintenta al final de a uno, sin carga: los checks de tiempos y memoria (long,
# resume) no aguantan 8 editores a la vez. La tabla dice cuáles pasaron recién al reintentar.
# Con varios binarios de godot, cada check corre con cada uno.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE="${1:-}"; BASE="${2:-}"
{ [ "$PROFILE" = ci ] || [ "$PROFILE" = full ]; } && [ -n "$BASE" ] || { echo "uso: $0 ci|full <carpeta> [jobs] [godot...]" >&2; exit 2; }
JOBS="${3:-6}"
shift $(( $# < 3 ? $# : 3 ))
GODOTS=("$@"); [ ${#GODOTS[@]} -gt 0 ] || GODOTS=(godot)
mkdir -p "$BASE" || exit 2
BASE="$(cd "$BASE" && pwd)"
LOGS="$BASE/logs/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$LOGS"
HEAD="$(git -C "$ROOT" rev-parse HEAD)"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"; CACHE="${XDG_CACHE_HOME:-$HOME/.cache}"
for i in $(seq 1 "$JOBS"); do
	tree="$BASE/w$i"; xdg="$BASE/xdg$i"
	if [ -f "$tree/.git" ]; then  # un worktree de una versión anterior de este script
		git -C "$ROOT" worktree remove --force "$tree" || exit 2
	fi
	if [ -d "$tree/.git" ]; then
		git -C "$tree" fetch -q "$ROOT" "$HEAD" && git -C "$tree" checkout -q --detach --force "$HEAD" \
			&& git -C "$tree" clean -qfdx -e .godot || exit 2
	else
		git clone -q --no-checkout "$ROOT" "$tree" && git -C "$tree" checkout -q --detach "$HEAD" || exit 2
	fi
	[ -d "$tree/.godot" ] || cp -r "$ROOT/.godot" "$tree/.godot"  # sin reimportar todo la primera vez
	mkdir -p "$xdg/data/godot" "$xdg/config/godot" "$xdg/cache/godot"
	ln -sfn "$DATA/godot/export_templates" "$xdg/data/godot/export_templates"
	cp "$CONFIG"/godot/editor_settings-*.tres "$xdg/config/godot/" 2>/dev/null
	cp "$CACHE"/godot/editor_doc_cache-*.res "$xdg/cache/godot/" 2>/dev/null
done

# La cola: los más largos primero (el tope de suite.sh es ~3 veces lo que tardan).
QUEUE="$BASE/queue"
for g in "${GODOTS[@]}"; do
	for name in $("$ROOT/tests/suite.sh" list "$PROFILE"); do
		limit="$(sed -n "s/^$name:[a-z]*:\([0-9]*\)$/\1/p" "$ROOT/tests/suite.sh")"
		echo "$limit $name $g"
	done
done | sort -rn | cut -d' ' -f2- > "$QUEUE"
: > "$BASE/queue.taken"

# Saca la siguiente línea de la cola (con flock, la comparten todos los workers).
next() {
	flock "$BASE/queue.lock" sh -c 'n=$(wc -l < "$1"); sed -n "$((n + 1))p" "$2"; echo x >> "$1"' _ "$BASE/queue.taken" "$QUEUE"
}

DISPLAY_BASE=${SUITE_DISPLAY_BASE:-200}
EXPORTS=" export crash "

# Corre un check en el clon $1; imprime su fila de la tabla.
run_one() {
	i="$1"; name="$2"; g="$3"; note="${4:-}"
	tag="$name@$(basename "$g")"
	start=$(date +%s)
	lock="$BASE/xdg$i/lock"; case "$EXPORTS" in *" $name "*) lock="$BASE/export.lock" ;; esac
	( flock 9; cd "$BASE/w$i" && XDG_DATA_HOME="$BASE/xdg$i/data" XDG_CONFIG_HOME="$BASE/xdg$i/config" \
		XDG_CACHE_HOME="$BASE/xdg$i/cache" XRUN_DISPLAY=$((DISPLAY_BASE + i)) SUITE_LOGS="$LOGS/$tag" \
		tests/suite.sh run "$name" "$g" ) 9>>"$lock" > "$LOGS/$tag$note.log" 2>&1
	code=$?
	result=PASS; [ "$code" = 0 ] || result="FAIL ($code)"
	printf '%-20s %-9s %4ss  %s%s\n' "$name" "$result" "$(( $(date +%s) - start ))" "$g" "$note"
}

worker() {
	while :; do
		job="$(next)"
		[ -n "$job" ] || break
		run_one "$1" "${job%% *}" "${job#* }" | tee -a "$LOGS/table"
	done
}

started=$(date +%s)
for i in $(seq 1 "$JOBS"); do worker "$i" & done
wait
grep FAIL "$LOGS/table" | while read -r name _ _ _ g; do
	echo "reintento sin carga: $name $g"
	run_one 1 "$name" "$g" " (reintento)" >> "$LOGS/retries"
done
echo
echo "suite $PROFILE en $JOBS clones, $(( ($(date +%s) - started) / 60 )) min, salida en $LOGS:"
sort "$LOGS/table"
failed=0
if [ -s "$LOGS/retries" ]; then
	echo; echo "reintentos:"; cat "$LOGS/retries"
	grep -q FAIL "$LOGS/retries" && failed=1
fi
if [ "$failed" = 1 ]; then
	echo "FALLARON (también al reintentar):"; grep FAIL "$LOGS/retries" | awk '{print "  " $1 " " $(NF-1)}'
	exit 1
fi
echo "todo PASS"
