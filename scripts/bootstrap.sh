#!/usr/bin/env bash
# One pasteable line for a Mac that has never seen Daytrace (#243):
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/bootstrap.sh)"
#
# It checks the toolchain, asks once — naming every write before the first one happens — makes the
# signing certificate (so every password and macOS dialog comes in the first minute), installs
# Apple's command line tools when they are missing (Apple's own dialog asks the person, and this
# waits for it), clones the source into one fixed path, and hands over to scripts/setup.sh, which
# does the rest.
#
# The path is fixed on purpose: ~/Library/Application Support/Daytrace/src. An installed Daytrace
# finds the checkout it was built from by the absolute path stamped into the bundle, so a checkout
# that moves can never update the app again. A folder nobody has a reason to drag somewhere else
# is the cheapest way to make "Update and restart…" keep working forever.
#
# The data directory stays where the app puts it, beside that folder and never inside it:
# bootstrap never runs `make install-env`, which would pin DATA_DIR into a git checkout this
# script later pulls into.
#
# No sudo, anywhere. Nothing is downloaded on your behalf except the source itself, and Apple's
# command line tools through Apple's own installer when they are missing. Safe to re-run: an
# existing checkout is updated, never replaced.
#
# It shows one numbered line per step ("[6/9] Building Daytrace"), each closed by a ✓ line with
# its time, and ends on a short "What is left for you". Everything else goes to the data folder's
# logs, whose paths it prints; --verbose shows it all instead.
#
# usage: bash scripts/bootstrap.sh [--dry-run] [--yes] [--verbose] [--clone-only]
#   --dry-run     print the plan, ask nothing, change nothing
#   --yes         the person has already read the plan and said yes (an agent asks them in chat)
#   --verbose     every line setup prints, instead of one per step
#   --clone-only  clone or update the source and stop, without building or installing
set -euo pipefail

REPO_URL="https://github.com/Matheus-F-Scatolin/daytrace.git"
# A Mac set up before the rename keeps its folder: its data and its checkout are in there. The same
# rule as scripts/app-identity.sh, repeated because this script runs with no checkout beside it.
SUPPORT="$HOME/Library/Application Support/Worklens"
if [[ ! -e "$SUPPORT" && ! -L "$SUPPORT" ]]; then
  SUPPORT="$HOME/Library/Application Support/Daytrace"
fi
SRC="$SUPPORT/src"
# The certificate script, for a run with no checkout yet: the same place this script came from.
CERT_URL="https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/make-dev-cert.sh"
CERT_NAME="Daytrace Dev"
LEGACY_CERT_NAME="Worklens Dev"  # before the rename; a Mac that has it keeps using it

DRY_RUN=0
ASSUME_YES=0
CLONE_ONLY=0
VERBOSE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--dry-run) DRY_RUN=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    -c|--clone-only) CLONE_ONLY=1 ;;
    -v|--verbose) VERBOSE=1 ;;
    -h|--help) sed -n '/^# usage:/,/^#   --clone-only/p' "$0"; exit 0 ;;
    *) echo "error: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done

BOLD=$'\033[1m'; DIM=$'\033[2m'; PLAIN=$'\033[0m'; GREEN=$'\033[32m'
TTY=1
[[ -t 1 ]] || { BOLD=""; DIM=""; PLAIN=""; GREEN=""; TTY=0; }

# The install's steps, counted once across this script and setup.sh, which carries on from step 5
# (--first-step 5 --steps 9): 1 this Mac, 2 the certificate, 3 Apple's tools, 4 the source, then
# setup.sh's 5 packages, 6 the build, 7 configuring, 8 installing, 9 opening. A row per step,
# "[4/9] Downloading the source", closed by "✓ Downloaded the source · 0:04". On a terminal the
# row is replaced in place; anywhere else (an agent, a pipe) both lines stay, with no carriage
# returns. setup.sh has the same three helpers; keep the two in step.
STEP_N=0
STEP_TOTAL=9
(( CLONE_ONLY )) && STEP_TOTAL=3
STEP_T0=0
STEP_OPEN=0
qstep() {
  STEP_N=$((STEP_N + 1)); STEP_T0=$SECONDS
  if (( TTY )); then printf '%s %s…' "${DIM}[$STEP_N/$STEP_TOTAL]${PLAIN}" "$1"; STEP_OPEN=1
  else echo "[$STEP_N/$STEP_TOTAL] $1"; fi
}
qbreak() { if (( STEP_OPEN )); then echo; STEP_OPEN=0; fi; }
qdone() {
  if (( STEP_OPEN )); then printf '\r\033[K'; STEP_OPEN=0; fi
  echo "${GREEN}✓${PLAIN} $1 ${DIM}· $(clock $((SECONDS - STEP_T0)))${PLAIN}"
}

heading() { qbreak; echo; echo "${BOLD}$*${PLAIN}"; }
detail()  { qbreak; echo "${DIM}    $*${PLAIN}"; }
die()     { qbreak; echo "error: $*" >&2; exit 1; }
clock()   { printf '%d:%02d' $(($1 / 60)) $(($1 % 60)); }

echo "${BOLD}Daytrace setup${PLAIN}"

# ------------------------------------------------------------------ 1. can this Mac build it

qstep "Checking this Mac"

[[ "$(uname -s)" == "Darwin" ]] || die "Daytrace runs on macOS only, this is $(uname -s)"

macos_major="$(sw_vers -productVersion | cut -d. -f1)"
(( macos_major >= 14 )) || die "Daytrace needs macOS 14 or later, this is $(sw_vers -productVersion)"

# ready, missing (no developer directory at all) or broken (one is set, but Swift or git does not
# run from it). Never runs swift or git while there is no developer directory: on a Mac without
# the tools /usr/bin/swift and /usr/bin/git are stubs that open Apple's install dialog themselves,
# and that dialog belongs after the plan below, not before it.
toolchain_state() {
  local dir
  dir="$(xcode-select -p 2>/dev/null)" || { echo missing; return 0; }
  [[ -n "$dir" && -d "$dir" ]] || { echo broken; return 0; }
  if swift --version </dev/null >/dev/null 2>&1 && git --version </dev/null >/dev/null 2>&1; then
    echo ready
  else
    echo broken
  fi
}

# How long to wait for Apple's installer, in seconds: a check every CLT_POLL (short, so a dialog
# closed at once is still seen open first), a line every CLT_NOTE, a word after CLT_UNSEEN when
# no installer window ever showed up, and a stop at CLT_TIMEOUT. The overrides exist for
# scripts/bootstrap-test.sh; nobody needs to set them.
CLT_POLL="${WORKLENS_CLT_POLL:-2}"
CLT_NOTE="${WORKLENS_CLT_NOTE:-60}"
CLT_UNSEEN="${WORKLENS_CLT_UNSEEN:-60}"
CLT_TIMEOUT="${WORKLENS_CLT_TIMEOUT:-3600}"
TROUBLE_URL="https://github.com/Matheus-F-Scatolin/daytrace/blob/main/docs/user/troubleshooting.md#the-command-line-tools-are-broken"

span() { if (( $1 >= 120 && $1 % 60 == 0 )); then echo "$(($1 / 60)) minutes"; else echo "$1 seconds"; fi; }

toolchain="$(toolchain_state)"
checked="Checked this Mac: macOS $(sw_vers -productVersion)"
case "$toolchain" in
  ready)
    checked+=", $(swift --version 2>&1 | sed -n 's/.*\(Apple Swift version [0-9][0-9.]*\).*/\1/p' | head -1)" ;;
  missing)
    detail "Apple's command line tools are not installed. Daytrace needs them to build, so this"
    detail "installs them first, once you say yes." ;;
  broken)
    detail "Apple's command line tools are set up, but Swift or git does not run from them, so"
    detail "they look broken. This asks macOS to install them again, once you say yes." ;;
esac
qdone "$checked"

# Asks macOS to install the tools, then waits for them. Apple's own dialog asks the person first
# and its download is about a gigabyte, so the wait is long and its end is theirs: Install, or
# Cancel. A closed installer with no tools is a cancel; no tools by the ceiling is a stop. Either
# way nothing else has happened yet, and running the line again starts from here.
install_toolchain() {
  local out started elapsed last_note=0 seen=0 gone=0 unseen_said=0 waiting_note=""

  qstep "Installing Apple's command line tools"
  if ! out="$(xcode-select --install 2>&1)"; then
    if [[ "$out" == *"already installed"* ]]; then
      cat >&2 <<EOF

macOS says its command line tools are already installed, but Swift or git does not run from
them, so this cannot install them again. Look in System Settings > General > Software Update
for a Command Line Tools update first. The section "The command line tools are broken" says
what to do when there is none:
  $TROUBLE_URL
Nothing was changed. Run this line again afterwards; that is safe.
EOF
    else
      cat >&2 <<EOF

macOS could not start installing its command line tools. It said:
  $out
Nothing was changed. Run this line again to retry; that is safe. More in the section "The
command line tools are broken":
  $TROUBLE_URL
EOF
    fi
    exit 1
  fi

  detail "macOS is showing its own dialog for this. Click Install there and agree to Apple's"
  detail "license; the download is about a gigabyte and can take a while."
  if (( ! CLONE_ONLY )); then
    detail "Once you have agreed, you can walk away. Nothing else needs you until Daytrace opens"
    detail "on its welcome window."
  fi
  detail "This waits up to $(span "$CLT_TIMEOUT") for the tools, then carries on by itself."
  if [[ -t 1 ]]; then
    detail "Press Control-C to stop waiting; running this line again is safe."
  else
    echo "A macOS dialog is waiting for you on this Mac's screen: \"Install Command Line Developer"
    echo "Tools\". It is yours to answer; nothing here can click it for you."
    waiting_note=" · the macOS dialog on your screen is yours to answer"
  fi

  started=$SECONDS
  while true; do
    sleep "$CLT_POLL"
    [[ "$(toolchain_state)" == ready ]] && break
    elapsed=$((SECONDS - started))

    # Apple's installer is a process of its own. Once it has been seen, and then missing for two
    # checks running with still no tools, the dialog was cancelled or the install failed. The
    # [s] keeps the pattern from matching this script's own text, which is in bash's argv when
    # it runs from the one pasteable line.
    if pgrep -f 'CoreServices/Install Command Line Developer Tool[s]' >/dev/null 2>&1; then
      seen=1; gone=0
    elif (( seen )); then
      gone=$((gone + 1))
      if (( gone >= 2 )); then
        cat >&2 <<EOF

The command line tools were not installed: Apple's dialog closed before they finished.
Nothing else was changed. Run this line again when you are ready; that is safe.
EOF
        exit 1
      fi
    elif (( ! unseen_said && elapsed >= CLT_UNSEEN )); then
      # Never seen: closed before the first check, or an installer by another name. Waiting on
      # is still right for the second, so say what to do about the first and keep going.
      detail "Apple's installer window has not shown up here. If you closed it, stop this and run"
      detail "the line again when you are ready; otherwise this keeps waiting."
      unseen_said=1
    fi

    if (( elapsed >= CLT_TIMEOUT )); then
      cat >&2 <<EOF

The command line tools did not appear within $(span "$CLT_TIMEOUT"). Nothing else was changed.
If Apple's installer is still working, let it finish, then run this line again; that is safe,
and it goes on from the tools.
EOF
      exit 1
    fi
    if (( elapsed - last_note >= CLT_NOTE )); then
      detail "Waiting for the command line tools · $(clock "$elapsed")$waiting_note"
      last_note=$elapsed
    fi
  done

  qdone "Installed Apple's command line tools: $(swift --version 2>&1 | sed -n 's/.*\(Apple Swift version [0-9][0-9.]*\).*/\1/p' | head -1)"
}

# ------------------------------------------------------------------ the certificate, up front

# The certificate used to be made by setup.sh, after the tools download and the clone, so its
# password prompt and trust dialog landed ten minutes in, when the person had walked away. It is
# made here instead, right after the one yes and before anything slow: security, codesign and
# /usr/bin/openssl come with macOS, so it needs no developer tools. setup.sh's own certificate
# step then finds it there and does nothing.
cert_ready() {
  security find-identity -v -p codesigning 2>/dev/null \
    | grep -Fq -e "\"$CERT_NAME\"" -e "\"$LEGACY_CERT_NAME\""
}

needs_cert=0
if (( ! CLONE_ONLY )) && ! cert_ready; then needs_cert=1; fi

# make-dev-cert.sh from the nearest place that has it: a test's stand-in, the checkout this file
# sits in (`bash scripts/bootstrap.sh`), the fixed checkout from an earlier run, or else the same
# address the one pasteable line came from.
make_certificate() {
  local here="${BASH_SOURCE[0]:-}" script="" tmp="" status=0 quiet=(--quiet)
  (( VERBOSE )) && quiet=()
  qstep "Trusting the signing certificate"
  detail "macOS will ask for your password to trust Daytrace's signing certificate."
  if [[ -n "${WORKLENS_DEV_CERT_SCRIPT:-}" ]]; then
    script="$WORKLENS_DEV_CERT_SCRIPT"
  elif [[ "$(basename -- "$here")" == bootstrap.sh && -f "$(dirname -- "$here")/make-dev-cert.sh" ]]; then
    script="$(dirname -- "$here")/make-dev-cert.sh"
  elif [[ -f "$SRC/scripts/make-dev-cert.sh" ]]; then
    script="$SRC/scripts/make-dev-cert.sh"
  else
    tmp="$(mktemp -d)"
    if ! curl -fsSL "$CERT_URL" -o "$tmp/make-dev-cert.sh"; then
      rm -rf "$tmp"
      die "could not download the certificate script. Nothing was changed; run this line again."
    fi
    script="$tmp/make-dev-cert.sh"
  fi
  bash "$script" ${quiet[@]+"${quiet[@]}"} || status=$?
  [[ -z "$tmp" ]] || rm -rf "$tmp"
  if (( status != 0 )); then
    cat >&2 <<EOF

The signing certificate was not made, so nothing else was changed. Run this line again when you
are ready; that is safe.
EOF
    exit 1
  fi
  qdone "Trusted the signing certificate"
}

# What needs the person after their yes, in the order it comes, all of it in the first minute. A
# terminal types the key's partition-list password; a run with no terminal (an agent's) gets a
# keychain Always Allow instead, at the throwaway signature make-dev-cert.sh makes at once.
asks=()
if (( needs_cert )); then
  if [[ -t 0 ]]; then asks+=("your login password, typed here, so builds can use the certificate"); fi
  asks+=("macOS: your password, to trust Daytrace's signing certificate")
  if [[ ! -t 0 ]]; then asks+=("your keychain: Always Allow, so builds can use the certificate"); fi
fi
if [[ "$toolchain" != ready ]]; then asks+=("Apple: Install for its command line tools, then its license"); fi

# ------------------------------------------------------------------ 2. one consent

heading "What this will do"
echo "Daytrace will:"
if (( needs_cert )); then
  echo "  • create a certificate in your login keychain, so macOS remembers your permissions"
fi
if [[ "$toolchain" != ready ]]; then
  echo "  • install Apple's command line tools (about a gigabyte), through Apple's own dialog"
fi
cat <<EOF
  • download its source to its folder in Application Support
  • build it (a few minutes the first time, shown as a bar with the time left)
  • install Daytrace to /Applications
  • put a \`daytrace\` command on your PATH
  • open Daytrace, which starts on its welcome window, with a switch there to open it
    each time you log in
EOF
detail "Nothing here uses sudo, and your keys and database stay beside the source, never"
detail "inside it."

# The dry run's own details come before the two blocks below rather than after them, so the plan,
# what the person will see and how long it takes are the last thing printed: an agent that shows
# the dry run in chat can put all three in one message and ask once (H7).
if (( DRY_RUN )); then
  echo
  detail "dry run: that is the whole plan, and nothing above or below has happened."
  if (( needs_cert )); then
    detail "would make the signing certificate first (scripts/make-dev-cert.sh), so its password"
    detail "and dialogs come now rather than after the tools download."
  fi
  if [[ "$toolchain" != ready ]]; then
    detail "would run 'xcode-select --install', which opens Apple's dialog for you to answer,"
    detail "then wait up to $(span "$CLT_TIMEOUT") for the tools before going on."
  fi
  if [[ -d "$SRC/.git" ]]; then
    detail "would update the existing checkout at $SRC"
  else
    detail "would clone $REPO_URL into $SRC"
  fi
  detail "would then run scripts/setup.sh --yes there, which never runs 'make install-env'."
  detail "it shows one numbered line per step: 1 this Mac, 2 the signing certificate, 3 Apple's"
  detail "tools, 4 the source, 5 packages, 6 the build, 7 configuring, 8 installing, 9 opening."
  detail "off a terminal each step prints its [k/$STEP_TOTAL] line when it starts and a ✓ line when it ends."
  detail "everything else goes to the data folder's logs/setup.log and logs/build.log."
  detail "'make setup SETUP_ARGS=--dry-run' in a checkout prints each of its commands."
fi

echo
if (( ${#asks[@]} == 0 )); then
  echo "Nothing will need you after your yes: you can walk away."
else
  if (( ${#asks[@]} == 1 )); then things="1 thing"; else things="${#asks[@]} things"; fi
  echo "You will see $things to answer in the first minute, then you can walk away:"
  i=0
  for a in "${asks[@]}"; do i=$((i + 1)); echo "  $i. $a"; done
fi
if (( ! CLONE_ONLY )); then
  if [[ "$toolchain" == ready ]]; then
    echo "How long: a few minutes, in $STEP_TOTAL steps."
  else
    echo "How long: a few minutes, plus up to 20 for Apple's tools to download, in $STEP_TOTAL steps."
  fi
fi

if (( DRY_RUN )); then
  echo
  echo "Nothing has changed. To go ahead, run the line without --dry-run, or with --yes once"
  echo "you have said yes somewhere else, such as an agent's chat."
  exit 0
fi

# --yes is for a run with no terminal to answer on — Claude Code's, say — where the agent has
# shown the person this plan (from --dry-run) and they said yes in chat. It skips this one
# question and nothing else: setup.sh still leaves "Point the installed app at this checkout?"
# at N, and every macOS dialog, Apple's command line tools installer included, is still the
# person's to answer.
if (( ASSUME_YES )); then
  echo "Continue? [y/N] y (--yes)"
  reply=y
else
  read -r -p "Continue? [y/N] " reply || reply=""
fi
# Declining is a supported outcome, not an error — the same rule scripts/setup.sh states.
[[ "$reply" == [Yy]* ]] || { echo "Nothing was changed."; exit 0; }

echo
if (( CLONE_ONLY )); then
  :
elif (( needs_cert )); then
  make_certificate
else
  qstep "Checking the signing certificate"
  qdone "Signing certificate is ready"
fi
if [[ "$toolchain" != ready ]]; then
  install_toolchain
else
  qstep "Checking Apple's command line tools"
  qdone "Command line tools are ready"
  if (( needs_cert )); then
    echo "You can walk away now. Nothing else needs you until Daytrace opens on its welcome window."
  fi
fi

# ------------------------------------------------------------------ 3. the fixed checkout

qstep "Downloading the source"
if [[ -e "$SRC" ]]; then
  if [[ -d "$SRC/.git" && -f "$SRC/Package.swift" && -f "$SRC/scripts/setup.sh" ]]; then
    if ! git -C "$SRC" pull --ff-only --quiet; then
      die "$SRC could not be updated. Move or remove it and run this again; nothing was changed."
    fi
    qdone "Updated the source"
  else
    die "$SRC exists but is not a Daytrace checkout. Move or remove it and run this again; nothing was changed."
  fi
else
  mkdir -p "$(dirname "$SRC")"
  git clone --quiet "$REPO_URL" "$SRC"
  qdone "Downloaded the source"
fi
detail "Daytrace updates itself from its source folder in Application Support, so leave it there."

if (( CLONE_ONLY )); then
  echo
  detail "--clone-only: stopping here. Run 'make setup' in that folder when you are ready."
  exit 0
fi

# ------------------------------------------------------------------ 4. the rest is setup.sh

# --yes answers every question in setup.sh except one: it leaves "Point the installed app at this
# checkout?" at its N default. That question runs `make install-env`, which pins DATA_DIR to the
# checkout's absolute path — and the merged file outranks every other layer, so it would put the
# database inside a git checkout this script pulls into. The installed app keeps the standard
# data directory instead, and this folder holds only source.
#
# setup.sh ends with "What is left for you" — Screen Recording and a way to summarize, the two steps
# no script can take — so that is the last thing on screen for both paths, and this script adds
# nothing after it. A failed build stops setup.sh with the log's path and what to try, and
# running this line again picks up from there. --quiet carries the count on from step 5; the
# whole of setup.sh's own output goes to the data folder's logs/setup.log.
if (( VERBOSE )); then
  "$SRC/scripts/setup.sh" --yes
else
  "$SRC/scripts/setup.sh" --yes --quiet --first-step $((STEP_N + 1)) --steps "$STEP_TOTAL"
fi
exit 0
