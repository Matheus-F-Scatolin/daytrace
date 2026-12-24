#!/usr/bin/env bash
# One command for a fresh clone: check the toolchain, make a .env, sign the app with a
# certificate that keeps its permissions, install it, and say what is left for a person to do
# (#119).
#
# Before this, an installed Daytrace took seven steps spread across the README, two of them
# GUI-only. Every one of those steps is still its own make target — nothing here is magic, and
# each is printed before it runs — this just puts them in order and says plainly what is left
# that only you can do: pasting your API keys, and answering macOS's permission dialogs.
#
# It never blocks on either. Since #116 a Daytrace with no configuration writes its own and asks
# for the keys in the menu, so a setup that refused to finish without them would be inventing a
# requirement the app does not have.
#
# Idempotent. Re-running after a failure, or after `git pull`, is the supported way to use it:
# every step checks whether it has already happened.
#
# Consent first, and no exceptions: each step that writes outside this checkout — the login
# keychain, ~/Library/Application Support, /Applications, your PATH — says what it is about to do
# and waits for an answer. Declining one is a supported outcome, not an error; the script says
# what you lose and carries on.
#
# usage: scripts/setup.sh [--dry-run] [--yes] [--no-link-checkout] [--rehearsal] [--quiet [--first-step N --steps T]]
#   --dry-run            print every command this would run and change nothing at all
#   --yes                answer yes to every prompt except "Point the installed app at this
#                        checkout?", which stays at its N default (see step 5)
#   --no-link-checkout   leave that one question at N even on an interactive run
#   --rehearsal          the install rehearsal (docs/rehearsal.md): the same steps for
#                        "Daytrace Rehearsal", a second app with its own bundle identifier,
#                        folder, keychain item and command, built from this checkout. The
#                        download and the command line tools install are simulated; it refuses
#                        to go on if any step would touch the real Daytrace
#   --quiet              one numbered line per step and a short last block; everything else goes
#                        to the data folder's logs/setup.log. scripts/bootstrap.sh passes it with
#                        --first-step and --steps, so the two scripts count one install together.
#                        Ignored by --dry-run and --rehearsal, whose point is to show every step
set -euo pipefail

cd "$(dirname "$0")/.."
REPO="$PWD"
# shellcheck source=scripts/app-identity.sh
source scripts/app-identity.sh

DRY_RUN=0
ASSUME_YES=0
# Step 5 is the one question --yes must not answer: it runs `make install-env`, which pins
# DATA_DIR to this checkout's absolute path in the file that outranks every other layer. That is
# right while working on Daytrace and wrong for an unattended install — scripts/bootstrap.sh
# clones into a directory it later pulls into, and a database inside a git checkout is not a
# thing to arrange behind someone's back. So --yes leaves it at N.
LINK_CHECKOUT=1
REHEARSAL=0
QUIET=0
FIRST_STEP=1
STEPS=5
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--dry-run) DRY_RUN=1 ;;
    -y|--yes) ASSUME_YES=1; LINK_CHECKOUT=0 ;;
    --no-link-checkout) LINK_CHECKOUT=0 ;;
    # The rehearsal never points anything at this checkout: that is step 5, and it would write
    # the real app's .env.
    --rehearsal) REHEARSAL=1; LINK_CHECKOUT=0 ;;
    --quiet) QUIET=1 ;;
    --first-step) [[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "error: --first-step needs a number" >&2; exit 2; }; FIRST_STEP="$2"; shift ;;
    --steps) [[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "error: --steps needs a number" >&2; exit 2; }; STEPS="$2"; shift ;;
    -h|--help) sed -n '/^# usage:/,/^#                        Ignored by/p' "$0"; exit 0 ;;
    *) echo "error: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done

# Every name below that ties the install to this Mac comes from the identity: the real app's, or
# the rehearsal's (scripts/app-identity.sh). VARIANT is the flag the helper scripts take.
VARIANT=()
if (( REHEARSAL )); then
  wl_identity rehearsal
  VARIANT=(--rehearsal)
else
  wl_identity main
fi

(( DRY_RUN || REHEARSAL )) && QUIET=0

BOLD=$'\033[1m'; DIM=$'\033[2m'; PLAIN=$'\033[0m'; GREEN=$'\033[32m'
[[ -t 1 ]] || { BOLD=""; DIM=""; PLAIN=""; GREEN=""; }

# The headers of the full output, numbered: eight steps, with assembling, signing and checking
# the result folded into the step they belong to. Under --quiet they go to the log, which keeps
# the whole story readable there.
STEP_V=0
VERBOSE_STEPS=8
step()    { STEP_V=$((STEP_V + 1)); echo; echo "${BOLD}==> [$STEP_V/$VERBOSE_STEPS] $*${PLAIN}"; }
substep() { echo; echo "${BOLD}==> $*${PLAIN}"; }
detail()  { echo "${DIM}    $*${PLAIN}"; }

# --quiet's lines go to fd 3, the terminal this was started on, while stdout goes to the log.
# One row per step, "[6/9] Building Daytrace", closed by a "✓ Built Daytrace · 1:58" line: on a
# terminal the row is replaced in place, anywhere else (an agent, a pipe) both lines stay, with no
# carriage returns. Nothing here prints when --quiet is off.
Q_N=$((FIRST_STEP - 1))
Q_T0=0
Q_OPEN=0
Q_TTY=0
clock() { printf '%d:%02d' $(($1 / 60)) $(($1 % 60)); }
qstep() {
  (( QUIET )) || return 0
  Q_N=$((Q_N + 1)); Q_T0=$SECONDS
  if (( Q_TTY )); then printf '%s %s…' "${QDIM}[$Q_N/$STEPS]${QPLAIN}" "$1" >&3; Q_OPEN=1
  else echo "[$Q_N/$STEPS] $1" >&3; fi
}
qdone() {
  (( QUIET )) || return 0
  if (( Q_OPEN )); then printf '\r\033[K' >&3; Q_OPEN=0; fi
  echo "${QGREEN}✓${QPLAIN} $1 ${QDIM}· $(clock $((SECONDS - Q_T0)))${QPLAIN}" >&3
}
# A line of its own for --quiet, after closing an open row.
qsay() {
  (( QUIET )) || return 0
  if (( Q_OPEN )); then echo >&3; Q_OPEN=0; fi
  echo "$*" >&3
}

SUPPORT="$WL_SUPPORT"
wl_guard "$SUPPORT" "$REPO/$WL_BUILD_APP" "$WL_BUNDLE_ID"

# A DATA_DIR value as the app reads it (Config.fileLayer): quotes off, `~` expanded, and a
# relative path taken from `$2`, the folder of the file it came from (or the working directory,
# for the environment).
resolve_dir() {
  local dir="$1" base="$2"
  if [[ "$dir" == \"*\" ]]; then dir="${dir#\"}"; dir="${dir%\"}"; fi
  if [[ "$dir" == \'*\' ]]; then dir="${dir#\'}"; dir="${dir%\'}"; fi
  [[ -n "$dir" ]] || return 0
  if [[ "$dir" == "~" ]]; then dir="$HOME"
  elif [[ "$dir" == "~/"* ]]; then dir="$HOME/${dir:2}"
  elif [[ "$dir" != /* ]]; then dir="$base/${dir#./}"
  fi
  printf '%s\n' "${dir%/}"
}

# One .env file's DATA_DIR, resolved, or nothing.
env_file_data_dir() {
  local file="$1" dir
  [[ -f "$file" ]] || return 0
  dir="$(grep -E '^DATA_DIR=' "$file" 2>/dev/null | tail -1 | cut -d= -f2- || true)"
  resolve_dir "$dir" "$(dirname "$file")"
}

# Where the app keeps its data, worked out the way the app would before it exists: DATA_DIR from
# the environment, then from the installed .env (which outranks every checkout's), then, with no
# installed .env, this checkout's (what `make run` points the app at), then the default. Only the
# build log uses it. Like the key check below, it greps the file and never sources it.
data_dir() {
  local dir=""
  # The rehearsal reads no DATA_DIR from anywhere: its data is its own folder's, always.
  if (( REHEARSAL )); then
    dir=""
  elif [[ -n "${DATA_DIR:-}" ]]; then
    dir="$(resolve_dir "$DATA_DIR" "$PWD")"
  elif [[ -f "$SUPPORT/.env" ]]; then
    dir="$(env_file_data_dir "$SUPPORT/.env")"
  else
    dir="$(env_file_data_dir "$REPO/.env")"
  fi
  [[ -n "$dir" ]] || dir="$SUPPORT/data"
  printf '%s\n' "$dir"
}

# Every mutating line goes through run(), so --dry-run is this same script with the writes turned
# into echoes rather than a second description of it that could drift.
run() {
  if (( DRY_RUN )); then
    printf '    would run:'; printf ' %q' "$@"; printf '\n'
  else
    "$@"
  fi
}

# --dry-run answers yes to everything so it prints the whole sequence, including the steps a
# cautious person would decline.
ask() {
  local prompt="$1"
  if (( DRY_RUN || ASSUME_YES )); then
    echo "    $prompt [y/N] y"
    return 0
  fi
  local reply
  read -r -p "    $prompt [y/N] " reply || reply=""
  [[ "$reply" == [Yy]* ]]
}

# A command whose output belongs in the log under --quiet; if it fails, its last lines and the
# log's path come back to the terminal. Without --quiet it is run() as before.
SETUP_LOG=""
logged() {
  if (( ! QUIET )); then run "$@"; return; fi
  local status=0
  "$@" >>"$SETUP_LOG" 2>&1 || status=$?
  (( status == 0 )) && return 0
  qsay ""
  {
    echo "Setup stopped at '$*'. The last lines it wrote:"
    tail -n 15 "$SETUP_LOG" | sed 's/^/    /'
    echo
    echo "The whole log: $SETUP_LOG"
    echo "Once that is fixed, run the same line again: every step checks whether it already happened."
  } >&2
  exit "$status"
}

if (( QUIET )); then
  SETUP_LOG="$(data_dir)/logs/setup.log"
  mkdir -p "$(dirname "$SETUP_LOG")"
  : > "$SETUP_LOG"
  [[ -t 1 ]] && Q_TTY=1
  if (( Q_TTY )); then QDIM=$'\033[2m'; QPLAIN=$'\033[0m'; QGREEN=$'\033[32m'; else QDIM=""; QPLAIN=""; QGREEN=""; fi
  # The terminal is fd 3 from here on; stdout, and so every detail, header and command's output,
  # is the log. stderr stays on the terminal, so an error is never hidden.
  exec 3>&1 1>>"$SETUP_LOG"
  BOLD=""; DIM=""; PLAIN=""; GREEN=""
fi

echo "${BOLD}$WL_DISPLAY_NAME setup${PLAIN} — $REPO"
if (( DRY_RUN )); then echo "${DIM}dry run: nothing will be created, copied, signed or launched${PLAIN}"; fi
if (( REHEARSAL )); then
  echo "${DIM}rehearsal: every step a new person sees, for $WL_APP_BUNDLE. The download and the${PLAIN}"
  echo "${DIM}command line tools install are simulated; everything else is real and touches only${PLAIN}"
  echo "${DIM}$WL_APP_BUNDLE, $WL_CLI, $WL_BUNDLE_ID and $SUPPORT.${PLAIN}"

  # ---------------------------------------------------------------- 0. the download

  # scripts/bootstrap.sh clones into Application Support/Daytrace/src before it runs this script.
  # The rehearsal builds this checkout instead, so the real app's src is never pulled into.
  substep "Downloading Daytrace (simulated: download)"
  detail "a new person's one-line install clones the repository first; the rehearsal uses this"
  detail "checkout as it is: $REPO"
  if [[ -n "$(git -C "$REPO" status --porcelain 2>/dev/null)" ]]; then
    detail "it has changes that are not committed, and they are what gets built"
  fi
fi

# ------------------------------------------------------------------ 1. the toolchain

step "Checking the toolchain"
# A hard stop, unlike scripts/bootstrap.sh, which installs the tools itself before it gets here.
# The two say the same thing about them: missing, broken, or too old, and what to do.
if ! xcode-select -p >/dev/null 2>&1; then
  echo "error: Apple's command line tools are not installed. Run 'xcode-select --install', let it finish, then run setup again." >&2
  exit 1
fi
detail "developer directory: $(xcode-select -p)"
if (( REHEARSAL )); then
  detail "Apple's command line tools: already installed (simulated: install). A new Mac gets"
  detail "Apple's own dialog for them here, about a gigabyte, before anything else runs."
fi

if ! swift -version >/dev/null 2>&1 </dev/null || ! git --version >/dev/null 2>&1 </dev/null; then
  echo "error: Apple's command line tools are set up, but Swift or git does not run from them, so they look broken." >&2
  echo "       docs/user/troubleshooting.md, \"The command line tools are broken\", says what to do; then run setup again." >&2
  exit 1
fi
swift_version="$(swift -version 2>&1 | sed -n 's/.*Apple Swift version \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | head -1)"
if [[ -z "$swift_version" ]] || ! printf '6.1\n%s\n' "$swift_version" | sort -C -V; then
  echo "error: Package.swift needs Swift 6.1 or newer, found '${swift_version:-none}'" >&2
  exit 1
fi
detail "Swift $swift_version"

macos_major="$(sw_vers -productVersion | cut -d. -f1)"
if (( macos_major < 14 )); then
  echo "error: Daytrace needs macOS 14 or later, this is $(sw_vers -productVersion)" >&2
  exit 1
fi
detail "macOS $(sw_vers -productVersion)"

# ------------------------------------------------------------------ 2. .env and the keys

step "Configuration"
# A checkout keeps its configuration in the checkout. The app itself needs none — since #116 it
# writes ~/Library/Application Support/Daytrace/.env on its first launch and says "Add your API
# keys to get started" in the menu — so this creates the file and reports what is missing rather
# than refusing to continue. A Daytrace with no key still captures; it just describes nothing,
# and the menu says so.
#
# An unattended run (--yes, which is what scripts/bootstrap.sh passes) makes no checkout .env at
# all: that run never points the app at this checkout, the key goes into the welcome window, and
# a .env here would only tell the person to paste it in the wrong place.
checkout_env=1
if (( REHEARSAL )) || { (( LINK_CHECKOUT == 0 )) && [[ ! -f "$REPO/.env" ]]; }; then
  checkout_env=0
  detail "no checkout .env — the app writes its own on first launch, and its welcome window"
  detail "asks how Daytrace summarizes your screenshots"
elif [[ -f "$REPO/.env" ]]; then
  detail "$REPO/.env exists"
  # It holds the API key: owner-only, whatever mode an earlier copy or editor left it with.
  run chmod 600 "$REPO/.env"
else
  detail "creating $REPO/.env from .env.example"
  # 0600 from the start (`install -m`), not a copy of the example's 0644 that a key goes into.
  run install -m 600 "$REPO/.env.example" "$REPO/.env"
fi

# Read with grep rather than sourcing the file: a .env is data, and a stray backtick in a value
# is not something a setup script should execute. The values themselves are never read, printed
# or copied anywhere — only whether each key has one.
missing=()
for key in GEMINI_API_KEY; do
  value="$(grep -E "^${key}=" "$REPO/.env" 2>/dev/null | tail -1 | cut -d= -f2- || true)"
  [[ -n "$value" ]] || missing+=("$key")
done

# A Claude or ChatGPT plan summarizes without a key, through the person's own `claude` or `codex`
# command. Asked only whether each is signed in: `claude auth status --json` and `codex login
# status`. This script never runs `claude auth login` or `codex login`, never reads a keychain
# item or a credential file, and prints only "signed in" or not, never the commands' output.
# The same folders the app looks in, since a GUI app's PATH is nearly empty.
find_tool() {
  local name="$1" dir
  for dir in "$HOME/.local/bin" /opt/homebrew/bin /usr/local/bin "$HOME/.npm-global/bin"; do
    [[ -x "$dir/$name" ]] && { echo "$dir/$name"; return 0; }
  done
  command -v "$name" 2>/dev/null || true
}
plan_signed_in=0
plan_lines=()
claude_bin="$(find_tool claude)"
if [[ -n "$claude_bin" ]]; then
  # Kept in a variable, never printed: it also names the account.
  claude_status="$("$claude_bin" auth status --json 2>/dev/null | tr -d ' \n' || true)"
  if [[ "$claude_status" == *'"loggedIn":true'* && "$claude_status" == *'"authMethod":"claude.ai"'* ]]; then
    plan_signed_in=1
    plan_lines+=("claude: found, signed in with a Claude plan")
  else
    plan_lines+=("claude: found, not signed in with a Claude plan ('claude auth login' in Terminal)")
  fi
else
  plan_lines+=("claude: not found")
fi
codex_bin="$(find_tool codex)"
if [[ -n "$codex_bin" ]]; then
  codex_status="$("$codex_bin" login status 2>&1 | tr '[:upper:]' '[:lower:]' || true)"
  if [[ "$codex_status" == *'logged in using chatgpt'* ]]; then
    plan_signed_in=1
    plan_lines+=("codex: found, signed in with a ChatGPT plan")
  else
    plan_lines+=("codex: found, not signed in with a ChatGPT plan ('codex login' in Terminal)")
  fi
else
  plan_lines+=("codex: not found")
fi
for line in "${plan_lines[@]}"; do detail "$line"; done

if (( ! checkout_env )); then
  :
elif (( ${#missing[@]} )) && (( plan_signed_in )); then
  detail "GEMINI_API_KEY is not set, and does not need to be: press Connect on the plan in the"
  detail "welcome window and it summarizes your screenshots."
elif (( ${#missing[@]} )); then
  detail "not set yet: ${missing[*]}"
  detail "connect a way to summarize in the welcome window when Daytrace opens: a Claude or"
  detail "ChatGPT plan you sign in to yourself, or a Gemini key (or put the key in"
  detail "$REPO/.env, if you point the app at this checkout in step 5)."
  detail "Daytrace captures without one; it just summarizes nothing until one is there, and the"
  detail "menu says so. Setup carries on."
else
  detail "GEMINI_API_KEY is set (this script never reads its value)"
fi

# ------------------------------------------------------------------ 3. the certificate

step "Code-signing certificate"
if security find-identity -v -p codesigning 2>/dev/null | grep -Fq -e '"Daytrace Dev"' -e '"Worklens Dev"'; then
  detail "the signing certificate is already installed and trusted"
  if (( REHEARSAL )); then
    detail "the rehearsal reuses it: a new Mac creates it here, and macOS asks for your password"
  fi
else
  cat <<EOF
    macOS ties Screen Recording and Accessibility to an app's code signature. Without a stable
    certificate every rebuild looks like a brand-new app, both permissions have to be granted
    again, and auto-update refuses to run at all.

    'make dev-cert' creates a self-signed "Daytrace Dev" certificate in your login keychain and
    marks it trusted for code signing. The trust step raises the macOS password dialog — that is
    your login password, asked for by macOS, and this script never sees it. Nothing here needs an
    Apple Developer account.
EOF
  if ask "Create the certificate now?"; then
    if (( QUIET )); then
      qsay "macOS will ask for your password to trust Daytrace's signing certificate."
      run scripts/make-dev-cert.sh --quiet
    else
      run scripts/make-dev-cert.sh
    fi
  else
    detail "skipped — the app will be signed ad-hoc, so its permissions will not survive a rebuild"
  fi
fi

# ------------------------------------------------------------------ 4. build, bundle, sign

step "Building Daytrace (release)"
# Two short stages instead of the compiler's wall of output (#353): packages, then a bar timed by
# the last compile, remembered beside the log. The whole log goes beside the app's own logs,
# where it outlives a closed terminal, and is replaced on every run.
BUILD_LOG="$(data_dir)/logs/build.log"
progress=(scripts/build-progress.sh --log "$BUILD_LOG" --repo "$REPO" --estimate "$(dirname "$BUILD_LOG")/build-seconds")
detail "a few minutes the first time; the whole log goes to $BUILD_LOG"
if (( DRY_RUN )); then
  run "${progress[@]}" -- make build
else
  build_status=0
  if (( QUIET )); then
    # The packages row and the compile row are the build helper's own, numbered here.
    "${progress[@]}" --step "$((Q_N + 1))/$STEPS" -- make build >&3 || build_status=$?
    Q_N=$((Q_N + 2))
  else
    "${progress[@]}" -- make build || build_status=$?
  fi
  # Stopped by Ctrl-C or a TERM: the helper already said where the log is, and there is no
  # failure to explain.
  if (( build_status > 128 )); then exit "$build_status"; fi
  if (( build_status != 0 )); then
    echo >&2
    echo "Setup stopped at the build, and nothing after it ran. Once that is fixed, run it again:" >&2
    echo "every step before the build checks whether it already happened." >&2
    exit 1
  fi
fi

substep "Assembling and signing $WL_BUILD_APP"
if (( REHEARSAL )); then
  run scripts/bundle.sh ${VARIANT[@]+"${VARIANT[@]}"}
  run scripts/sign.sh ${VARIANT[@]+"${VARIANT[@]}"}
else
  logged make bundle
  logged make sign
fi

# ------------------------------------------------------------------ 5. the shared .env

qstep "Configuring Daytrace"
step "Installing the configuration where a bundled app can find it"
support_shown="~${SUPPORT#"$HOME"}"
cat <<EOF
    A bundled app does not inherit a shell's working directory, so it cannot see ./.env. It does
    not need to: with no configuration anywhere it writes its own
    $support_shown/.env and keeps its data beside it (#116).

    'make install-env' is the other choice — it merges this checkout's .env into that file with
    DATA_DIR rewritten to this checkout's absolute path, which is what you want while working on
    Daytrace and not what you want if you are only running it. Nothing already in that file is
    lost: a key the two set differently is printed and left alone. The merged file outranks the
    .env of every checkout on this Mac, so it decides where an app launched from Spotlight
    writes.
EOF
if (( REHEARSAL )); then
  echo "    Point the installed app at this checkout? [y/N] N"
  detail "never for the rehearsal: 'make install-env' writes the real app's .env"
elif (( LINK_CHECKOUT == 0 )); then
  echo "    Point the installed app at this checkout? [y/N] N"
  detail "declined for you — an unattended run keeps the app's own configuration and data in"
  detail "Application Support. Run this script by hand, or 'make install-env', to change that."
elif ask "Point the installed app at this checkout?"; then
  run make install-env
else
  detail "skipped — the app keeps its own configuration and data in Application Support"
fi

# ------------------------------------------------------------------ 6. the install, and does it work

qdone "Configured Daytrace"
qstep "Installing Daytrace"
step "Installing the app and the $WL_CLI command"
legacy_cli_note=""
if [[ -n "${WL_LEGACY_CLI:-}" ]]; then
  legacy_cli_note=$'\n'"    '$WL_LEGACY_CLI', the command's name before the rename, is linked beside it."
fi
cat <<EOF
    'make install' copies $WL_BUILD_APP to /Applications (or ~/Applications when that is not
    writable) so Spotlight can find it, and symlinks that copy's binary to /usr/local/bin/$WL_CLI
    when that directory already exists and is writable, or ~/.local/bin otherwise.$legacy_cli_note

    It does not carry permissions over: a command run from a terminal is attributed to the
    terminal, so '$WL_CLI capture-once' asks for Screen Recording on its own account.
EOF
installed=""
if ask "Install the app now?"; then
  if (( DRY_RUN )); then
    run scripts/install.sh ${VARIANT[@]+"${VARIANT[@]}"}
  else
    logged scripts/install.sh ${VARIANT[@]+"${VARIANT[@]}"}
    installed="$(scripts/installed-app.sh ${VARIANT[@]+"${VARIANT[@]}"} || true)"
  fi
else
  detail "skipped — the app stays at $REPO/$WL_BUILD_APP"
fi

substep "Checking the result"
worklens_bin="${installed:-$REPO/$WL_BUILD_APP}/Contents/MacOS/Worklens"
if (( REHEARSAL )); then
  # From /, with no DATA_DIR or WORKLENS_ENV_FILE inherited, the way the app itself starts: this
  # checkout's .env is the real app's developer configuration, not the rehearsal's.
  if (( DRY_RUN )); then
    run env -u DATA_DIR -u WORKLENS_ENV_FILE "$worklens_bin" config-dump
  elif [[ -x "$worklens_bin" ]]; then
    (cd / && env -u DATA_DIR -u WORKLENS_ENV_FILE "$worklens_bin" config-dump)
  fi
elif (( DRY_RUN )); then
  run "$worklens_bin" config-dump
elif [[ -x "$worklens_bin" ]]; then
  # config-dump answers the first question: which configuration file won, and what it resolved to.
  logged "$worklens_bin" config-dump
fi
if [[ -n "$installed" ]]; then qdone "Installed to $(dirname "$installed")"; else qdone "Installed Daytrace"; fi

# ------------------------------------------------------------------ 7. MCP clients

step "Claude Desktop and other MCP clients (optional)"
mcp_binary="${installed:-$REPO/$WL_BUILD_APP}/Contents/MacOS/Worklens"
cat <<EOF
    To ask Claude Desktop about your own day, add this to
    ~/Library/Application Support/Claude/claude_desktop_config.json, keeping any mcpServers you
    already have, then quit and reopen Claude Desktop:

      {
        "mcpServers": {
          "$WL_MCP_NAME": { "command": "$mcp_binary", "args": ["mcp"] }
        }
      }

    Or let the app do it: Settings -> Integrations -> Install into Claude Desktop, or
    \`$mcp_binary mcp install\`. Either one asks first, copies that file aside with a timestamp,
    merges only its own entry, and then says how many tools came up and which data directory
    they read. Quitting and reopening Claude Desktop is still yours to do.
EOF

# ------------------------------------------------------------------ 9. run it

qstep "Opening $WL_DISPLAY_NAME"
step "Opening $WL_DISPLAY_NAME"
cat <<EOF
    The first time Daytrace opens, it opens to its welcome window and captures nothing until you
    finish it. On a Mac where Daytrace is already set up, it just comes back to the menu bar.
EOF
launched=0
if ask "Open $WL_DISPLAY_NAME now?"; then
  if (( REHEARSAL )); then
    # launch.sh knows only the real app. The rehearsal starts like a first launch from Finder.
    run open "${installed:-$REPO/$WL_BUILD_APP}"
  else
    logged scripts/launch.sh
  fi
  launched=1
else
  detail "skipped — 'make run' opens it whenever you are ready"
fi
if (( launched )); then qdone "Opened $WL_DISPLAY_NAME"; else qdone "Left $WL_DISPLAY_NAME closed"; fi

# ------------------------------------------------------------------ 10. what is left for you

# The one-line install ends here too, since it runs this script: these are the steps no script
# can take for you, so they are the last thing on screen.
substep "What is left for you"
if (( launched )); then
  echo "    $WL_DISPLAY_NAME is open. Two steps in its welcome window are yours:"
else
  echo "    When you open $WL_DISPLAY_NAME, two steps in its welcome window are yours:"
fi
cat <<EOF

    1. Allow Screen Recording when macOS asks. When you come back, the welcome window counts
       three seconds down and relaunches Daytrace: macOS only hands the answer to a copy that
       starts afterwards, and a grant you gave a terminal does not count for the app.
    2. Connect a way to summarize your screenshots. Any one is enough:
       - your Claude plan: run 'claude auth login' in Terminal yourself, then press Connect;
       - your ChatGPT plan: run 'codex login' in Terminal yourself, then press Connect;
       - a Gemini key: get one at https://aistudio.google.com/apikey, on a paid,
         billing-enabled project, and paste it in.
       Or look around first: Show me around, on the last page, runs the tour over a sample
       week, nothing to connect.

    Closed the window? Finish setting up Daytrace, in the menu, brings it back.
EOF

# install.sh says this too, but mid-output, where it scrolls away: on a clean Apple-silicon Mac
# the command lands in ~/.local/bin, which no shell has on its PATH yet.
if [[ -n "$installed" ]] && ! command -v "$WL_CLI" >/dev/null 2>&1 && [[ -L "$HOME/.local/bin/$WL_CLI" ]]; then
  echo
  echo "    For the $WL_CLI command in a terminal, put ~/.local/bin on your PATH and open a new shell:"
  cat <<'EOF'
      echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
EOF
fi

echo
echo "${BOLD}Done.${PLAIN} '$WL_CLI --help' lists the commands; the lens ring in the menu bar is the app."
if (( DRY_RUN )); then echo "${DIM}(dry run — nothing above actually happened)${PLAIN}"; fi

# --quiet's last block: the two steps that are yours, and the one line about the command, short
# enough to be the thing on screen. The long form above went to the log with everything else.
if (( QUIET )); then
  {
    echo
    if (( Q_TTY )); then echo $'\033[1mWhat is left for you\033[0m'; else echo "What is left for you"; fi
    if (( launched )); then
      echo "  $WL_DISPLAY_NAME is open on its welcome window. Two steps there are yours: allow Screen"
    else
      echo "  When you open $WL_DISPLAY_NAME, two steps in its welcome window are yours: allow Screen"
    fi
    echo "  Recording, then connect your Claude plan, your ChatGPT plan or a Gemini key."
    if [[ -n "$installed" ]] && ! command -v "$WL_CLI" >/dev/null 2>&1 && [[ -L "$HOME/.local/bin/$WL_CLI" ]]; then
      echo "  For the $WL_CLI command in a new shell, add ~/.local/bin to your PATH."
    fi
    shown_log="$SETUP_LOG"
    [[ "$shown_log" == "$HOME/"* ]] && shown_log="~/${shown_log#"$HOME/"}"
    echo "Full log: $shown_log"
  } >&3
fi
exit 0
