#!/usr/bin/env bash
# Run a build and show two short stages for it instead of a wall of compiler output (#353):
#
#   ✓ Packages ready · 0:21
#   Building Daytrace ▕███████░░░▏ 68% · about 40 s left
#
# Packages come first: everything SwiftPM prints before "Building for …" or its first `[n/m]`
# count is fetching and resolving. Then the compile, whose bar is measured in time, not in steps:
# SwiftPM's own count races to 15 of 17 early and then sits there while the big modules compile,
# so it says little about what is left. The time is the last successful compile's, remembered in
# the --estimate file, or a first-build guess. Every line the command prints goes to the log, with
# colour codes removed, and nowhere else.
#
# On a terminal the line is redrawn in place once a second, so the clock keeps moving through a
# long link step that prints nothing. Anywhere else — a pipe, a file, CI — the output is plain
# lines with no carriage returns: one when the build starts, one when the packages are ready, and
# one at every tenth of SwiftPM's count (`Building Daytrace · 212 of 480 · 1:42`; the total grows
# while SwiftPM plans, so the second number can rise, and the first one never goes backwards).
#
# --step N/T numbers the two stages for an install that counts its steps: packages are N, the
# compile N+1, so setup.sh's "[5/9] Fetching packages" is followed by "[6/9] Building Daytrace".
#
# --state FILE keeps one line in FILE for an app to read: `packages` while they are fetched, then
# `compiling 62` once a second through the compile, the same percentage the bar shows. It is
# written in plain mode too, where nothing is drawn: Settings' "Update and restart…" runs
# scripts/update.sh into a log, and the app reads this file for its progress (H5).
#
# When the command fails, this prints any warnings from scripts/doctor.sh, the last error lines
# from the log (paths made relative to --repo), the log's path, and the section of docs/user/troubleshooting.md that matches what
# went wrong, then exits with the command's status. The command's own exit status is always
# what this exits with.
#
# usage: scripts/build-progress.sh --log FILE [--repo DIR] [--plain] [--step N/T] [--estimate FILE] [--state FILE] -- COMMAND [ARG...]
#   --log FILE       where the whole output goes; replaced on every run, its folder created
#   --repo DIR       shorten paths under DIR in the error lines (the checkout being built)
#   --plain          plain lines even on a terminal
#   --step N/T       number the stages: packages are step N of T, the compile N+1
#   --estimate FILE  the compile's seconds last time, read for the bar and rewritten on success
#   --state FILE     one line for an app to read: `packages`, then `compiling N` (percent)
#
# scripts/build-progress-test.sh checks it against captured output of real builds.
set -uo pipefail
shopt -s extglob

LABEL="Building Daytrace"
DONE_LABEL="Built Daytrace"
PACKAGES_LABEL="Fetching packages"
PACKAGES_DONE="Packages ready"
# A first compile's guess, in seconds, before there is a remembered one: the captured release
# builds took 76-81 s with packages cached, and a cold Mac is slower.
DEFAULT_ESTIMATE=150
TROUBLESHOOTING="https://github.com/Matheus-F-Scatolin/daytrace/blob/main/docs/user/troubleshooting.md"

LOG=""
REPO=""
PLAIN=0
STEP=""
ESTIMATE_FILE=""
STATE_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --log) [[ $# -ge 2 ]] || { echo "error: --log needs a file" >&2; exit 2; }; LOG="$2"; shift 2 ;;
    --repo) [[ $# -ge 2 ]] || { echo "error: --repo needs a folder" >&2; exit 2; }; REPO="${2%/}"; shift 2 ;;
    --plain) PLAIN=1; shift ;;
    --step) [[ $# -ge 2 && "$2" =~ ^[0-9]+/[0-9]+$ ]] || { echo "error: --step needs N/T" >&2; exit 2; }; STEP="$2"; shift 2 ;;
    --estimate) [[ $# -ge 2 ]] || { echo "error: --estimate needs a file" >&2; exit 2; }; ESTIMATE_FILE="$2"; shift 2 ;;
    --state) [[ $# -ge 2 ]] || { echo "error: --state needs a file" >&2; exit 2; }; STATE_FILE="$2"; shift 2 ;;
    -h|--help) sed -n '/^# usage:/,/^#   --state/p' "$0"; exit 0 ;;
    --) shift; break ;;
    *) echo "error: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ -n "$LOG" ]] || { echo "error: --log is required" >&2; exit 2; }
[[ $# -gt 0 ]] || { echo "error: no command to run after --" >&2; exit 2; }
[[ -t 1 ]] || PLAIN=1

mkdir -p "$(dirname "$LOG")" || exit 1
: > "$LOG" || exit 1

# "[5/9] " and "[6/9] ", or nothing without --step.
PKG_PREFIX=""
BUILD_PREFIX=""
if [[ -n "$STEP" ]]; then
  PKG_PREFIX="[$STEP] "
  BUILD_PREFIX="[$(( ${STEP%/*} + 1 ))/${STEP#*/}] "
fi

EXPECTED=$DEFAULT_ESTIMATE
if [[ -n "$ESTIMATE_FILE" && -f "$ESTIMATE_FILE" ]]; then
  remembered="$(head -1 "$ESTIMATE_FILE" 2>/dev/null)"
  if [[ "$remembered" =~ ^[0-9]+$ ]] && (( remembered > 0 )); then EXPECTED=$remembered; fi
fi

ESC=$'\033'
CR=$'\r'
# Whatever sits around the slash: swift-build pads it with thin spaces (U+2009), not spaces.
COUNT_RE='^\[([0-9]+)[^]0-9/]{0,8}/[^]0-9]{0,8}([0-9]+)\]'

# Sets `clean` to $1 without colour codes, and without anything a carriage return was going to
# draw over. Parameter expansion rather than sed: this runs once per line of a long build.
strip_line() {
  clean="${1//${ESC}\[*([0-9;])[A-Za-z]/}"
  clean="${clean##*${CR}}"
}

# Sets `clock` to $1 seconds as m:ss.
format_clock() {
  printf -v clock '%d:%02d' $(( $1 / 60 )) $(( $1 % 60 ))
}

# Sets `pct` to how far the compile is after $1 seconds of it, against the estimate: it stops at 99
# until the build says it is done.
compile_pct() {
  pct=$(( $1 * 100 / EXPECTED ))
  (( pct > 99 )) && pct=99
}

# Replaces --state's one line. Written beside it and moved, so a reader never sees half a line.
write_state() {
  [[ -n "$STATE_FILE" ]] || return 0
  { printf '%s\n' "$1" > "$STATE_FILE.tmp" && mv -f "$STATE_FILE.tmp" "$STATE_FILE"; } 2>/dev/null || true
}

# Sets `bar` to the compile's line after $1 seconds of it: a ten-cell bar, a percentage that stops
# at 99 until the build says it is done, and what is left in words. Past the estimate the words
# give way to the clock rather than promise a time that has already gone.
format_bar() {
  local e=$1 pct cells="" i left
  compile_pct "$e"
  for (( i = 0; i < 10; i++ )); do
    if (( i < pct / 10 )); then cells+="█"; else cells+="░"; fi
  done
  left=$(( EXPECTED - e ))
  if (( left <= 0 )); then
    format_clock "$e"
    bar="▕${cells}▏ $pct% · still going · $clock"
  elif (( left < 90 )); then
    bar="▕${cells}▏ $pct% · about $(( (left + 4) / 5 * 5 )) s left"
  else
    bar="▕${cells}▏ $pct% · about $(( (left + 30) / 60 )) min left"
  fi
}

# The reader and the ticker share two files: $PHASE holds the second the compile started, once it
# has, and $ANNOUNCED says the "Packages ready" line has been printed.
STATE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/worklens-build.XXXXXX")" || exit 1
PHASE="$STATE_DIR/compile-started"
ANNOUNCED="$STATE_DIR/announced"
TICKER=""

# The terminal's line, drawn once a second from what the reader last wrote. The reader never
# draws itself, so two writers never interleave on the terminal. In plain mode it draws nothing
# and runs only to keep --state's line moving.
ticker() {
  local owner=$$ started pct
  while :; do
    # The helper is gone (killed outright, so no trap ran): stop drawing and clean up after it.
    if ! kill -0 "$owner" 2>/dev/null; then
      rm -rf "$STATE_DIR"
      exit 0
    fi
    if IFS= read -r started < "$PHASE" 2>/dev/null && [[ -n "$started" ]]; then
      compile_pct $(( SECONDS - started ))
      write_state "compiling $pct"
      if (( ! PLAIN )); then
        if [[ ! -e "$ANNOUNCED" ]]; then
          format_clock "$started"
          printf '\r\033[K✓ %s · %s\n' "$PACKAGES_DONE" "$clock"
          : > "$ANNOUNCED"
        fi
        format_bar $(( SECONDS - started ))
        printf '\r%s\033[K' "$BUILD_PREFIX$LABEL $bar"
      fi
    else
      write_state "packages"
      if (( ! PLAIN )); then
        format_clock "$SECONDS"
        printf '\r%s\033[K' "$PKG_PREFIX$PACKAGES_LABEL · $clock"
      fi
    fi
    sleep 1
  done
}

stop_ticker() {
  if [[ -n "$TICKER" ]]; then
    kill "$TICKER" 2>/dev/null
    wait "$TICKER" 2>/dev/null
    TICKER=""
    if (( ! PLAIN )); then printf '\r\033[K'; fi
  fi
}
# Re-raised rather than `exit 130`, so setup.sh sees a signal death and stops quietly instead of
# reporting a failed build. Bash runs this once the build in front of it returns, so a TERM sent
# to this helper alone waits for the build; Ctrl-C reaches the whole process group at once.
on_signal() {
  stop_ticker
  rm -rf "$STATE_DIR"
  echo
  echo "Stopped. The build so far is logged in $LOG" >&2
  trap - INT TERM
  kill -s "$1" "$$"
}
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM

# Reads the build's output: every line to the log, the stage and the counts to the screen.
read_build() {
  local line n=0 m=0 bucket shown=-1 compiling=0
  exec 3>>"$LOG"
  while IFS= read -r line || [[ -n "$line" ]]; do
    strip_line "$line"
    printf '%s\n' "$clean" >&3
    if (( ! compiling )) && [[ "$clean" =~ ^Building\ for\  || "$clean" =~ $COUNT_RE ]]; then
      compiling=1
      echo "$SECONDS" > "$PHASE"
      if (( PLAIN )); then
        format_clock "$SECONDS"
        echo "✓ $PACKAGES_DONE · $clock"
        : > "$ANNOUNCED"
      fi
    fi
    [[ "$clean" =~ $COUNT_RE ]] || continue
    local seen="${BASH_REMATCH[1]}" total="${BASH_REMATCH[2]}"
    (( total > 0 )) || continue
    m=$total
    (( seen > n )) && n=$seen
    (( n > m )) && n=$m
    if (( PLAIN )); then
      # A line per tenth of the way. The total grows while SwiftPM plans, which can move the
      # fraction back down a tenth; that is a new tenth too, and gets its line.
      bucket=$(( n * 10 / m ))
      if (( bucket != shown )); then
        shown=$bucket
        format_clock "$SECONDS"
        echo "$BUILD_PREFIX$LABEL · $n of $m · $clock"
      fi
    fi
  done
  exec 3>&-
}

# The last error lines worth reading, most specific first: compiler diagnostics with a file and
# line, then any other `error:` line SwiftPM printed, then simply the end of the log. Long lines
# are a failed command's whole command line, which says nothing a person can act on.
error_lines() {
  local found
  found="$(grep -E '^[^[:space:]].*:[0-9]+:[0-9]+: (fatal )?error: ' "$LOG" | awk 'length($0) <= 400 && !seen[$0]++' | tail -n 8)"
  if [[ -z "$found" ]]; then
    found="$(grep -E '(^|[[:space:]])error: ' "$LOG" \
      | grep -v -E '^error: (Build failed|.*failed with a nonzero exit code)' \
      | awk 'length($0) <= 400 && !seen[$0]++' | tail -n 8)"
  fi
  if [[ -z "$found" ]]; then
    found="$(grep -v -E '^[[:space:]]*$' "$LOG" | awk 'length($0) <= 400' | tail -n 12)"
  fi
  if [[ -n "$REPO" ]]; then found="${found//"$REPO"\//}"; fi
  printf '%s\n' "$found"
}

# The section of docs/user/troubleshooting.md for what the log says went wrong.
troubleshooting_anchor() {
  if grep -q -E "SwiftUIMacros|plugin for module '[A-Za-z]+Macros' not found" "$LOG"; then
    echo "swiftuimacros-not-found"
  elif grep -q -i 'no space left on device' "$LOG"; then
    echo "no-space-left-on-device"
  elif grep -q -E 'invalid active developer path|xcrun: error|unable to find utility' "$LOG"; then
    echo "the-command-line-tools-are-broken"
  elif grep -q -i -E 'failed to clone|could not resolve host|unable to access .https://|failed to fetch|network connection was lost' "$LOG"; then
    echo "swift-could-not-download-the-packages"
  else
    echo "the-build-stopped-during-setup"
  fi
}

SECONDS=0
write_state "packages"
if (( PLAIN )); then
  echo "$PKG_PREFIX$PACKAGES_LABEL"
fi
if (( ! PLAIN )) || [[ -n "$STATE_FILE" ]]; then
  ticker &
  TICKER=$!
fi

"$@" < /dev/null 2>&1 | read_build
status=${PIPESTATUS[0]}
elapsed=$SECONDS
stop_ticker
trap - INT TERM
# The compile's own time, from its first line; a build that never printed one is all compile.
started=0
if IFS= read -r started < "$PHASE" 2>/dev/null && [[ "$started" =~ ^[0-9]+$ ]]; then
  # A build quicker than the ticker's second never had its packages line drawn.
  if (( status == 0 )) && [[ ! -e "$ANNOUNCED" ]]; then
    format_clock "$started"
    echo "✓ $PACKAGES_DONE · $clock"
  fi
else
  started=0
fi
rm -rf "$STATE_DIR"
compiled=$(( elapsed - started ))
format_clock "$elapsed"

# scripts/doctor.sh runs first in `make build` and never fails it. Its warnings are for
# contributors ("use `make test`", "the Makefile pins the SDK for you"), and a Command Line Tools
# Mac, the usual one for the one-line install, always has one. So they stay in the log when the
# build works, and come back on screen only when it fails, where one of them may be the reason.
if (( status == 0 )); then
  format_clock "$compiled"
  echo "✓ $DONE_LABEL · $clock"
  if [[ -n "$ESTIMATE_FILE" ]]; then
    mkdir -p "$(dirname "$ESTIMATE_FILE")" 2>/dev/null && echo "$(( compiled > 0 ? compiled : 1 ))" > "$ESTIMATE_FILE" 2>/dev/null
  fi
  exit 0
fi

warnings="$(grep -E '^warn  ' "$LOG" || true)"
{
  echo "$LABEL stopped after $clock."
  echo
  if [[ -n "$warnings" ]]; then
    echo "    The toolchain check flagged these. They are warnings, not errors, but one may explain it:"
    printf '%s\n' "$warnings" | sed 's/^/      /'
    echo
  fi
  echo "    The last errors:"
  error_lines | sed 's/^/      /'
  echo
  echo "    The whole log: $LOG"
  echo "    What to try:   $TROUBLESHOOTING#$(troubleshooting_anchor)"
} >&2
exit "$status"
