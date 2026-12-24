#!/usr/bin/env bash
# Checks scripts/bootstrap.sh's toolchain step against stand-in tools: a Mac with no command line
# tools, one whose tools are broken, and an install that finishes, is cancelled or never ends.
#
# Nothing real is touched. xcode-select, swift, git and pgrep are small scripts first on PATH that
# keep their state in a temporary folder, HOME points into that folder too, and every run that
# gets past the consent uses --clone-only with a git that only writes down what it was asked.
#
# usage: scripts/bootstrap-test.sh    (exits 1 on the first failed check)
set -uo pipefail

cd "$(dirname "$0")/.."
SCRIPT="scripts/bootstrap.sh"
fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { passed=$((passed + 1)); echo "ok    $*"; }
passed=0

# Every path below hangs off TMP, HOME included, so no TMP means no run at all.
TMP="$(mktemp -d "${TMPDIR:-/tmp}/bootstrap-test.XXXXXX")" && [[ -d "$TMP" ]] || fail "mktemp failed"
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"
STATE="$TMP/state"
mkdir -p "$BIN" || fail "could not make $BIN"

# ---------------------------------------------------------------- the stand-in tools

# $STATE/dev is the developer directory once it exists; $STATE/installed means the tools work;
# $STATE/requested means bootstrap ran `xcode-select --install`. STUB_INSTALL says how the install
# goes, counted in bootstrap's own checks rather than in seconds, so a slow machine sees the same
# sequence: `finish` brings the tools on the third check with the installer window still open,
# `cancel` shows the window for two checks and then closes it, `hang` keeps it open forever,
# `nowindow` never shows one, `already` and `fail` refuse to start.
cat > "$BIN/xcode-select" <<'EOF'
#!/bin/bash
S="$STUB_STATE"
case "$1" in
  -p)
    if [[ -e "$S/requested" && "$STUB_INSTALL" == finish ]]; then
      echo x >> "$S/checks"
      if (( $(wc -l < "$S/checks") >= 3 )); then
        mkdir -p "$S/dev"; rm -f "$S/broken" "$S/swift-ok"; touch "$S/installed"
      fi
    fi
    if [[ -e "$S/installed" || -e "$S/broken" ]]; then echo "$S/dev"; exit 0; fi
    echo "xcode-select: error: unable to get active developer directory" >&2
    exit 2 ;;
  --install)
    echo install >> "$S/calls"
    case "$STUB_INSTALL" in
      already)
        echo 'xcode-select: error: command line tools are already installed, use "Software Update" in System Settings to install updates' >&2
        exit 1 ;;
      fail)
        echo 'xcode-select: error: the install could not be requested (stand-in)' >&2
        exit 1 ;;
    esac
    echo "xcode-select: note: install requested for command line developer tools"
    touch "$S/requested" ;;
esac
EOF
cat > "$BIN/swift" <<'EOF'
#!/bin/bash
echo swift >> "$STUB_STATE/calls"
[[ -e "$STUB_STATE/installed" || -e "$STUB_STATE/swift-ok" ]] || { echo "xcrun: error: unable to find utility \"swift\"" >&2; exit 72; }
echo "swift-driver version: 1.0 Apple Swift version 6.4 (stand-in)"
EOF
cat > "$BIN/git" <<'EOF'
#!/bin/bash
echo "git $1" >> "$STUB_STATE/calls"
[[ -e "$STUB_STATE/installed" ]] || exit 72
if [[ "$1" == clone ]]; then
  dest="${!#}"
  echo "clone $dest" >> "$STUB_STATE/calls"
  if [[ -n "${STUB_SETUP:-}" ]]; then
    mkdir -p "$dest/scripts"
    printf '#!/bin/bash\necho "setup $*" >> "$STUB_STATE/calls"\n' > "$dest/scripts/setup.sh"
    chmod +x "$dest/scripts/setup.sh"
  fi
fi
exit 0
EOF
cat > "$BIN/pgrep" <<'EOF'
#!/bin/bash
S="$STUB_STATE"
[[ -e "$S/requested" ]] || exit 1
case "$STUB_INSTALL" in
  cancel) echo x >> "$S/looks"; (( $(wc -l < "$S/looks") <= 2 )) ;;
  nowindow) exit 1 ;;
  *) exit 0 ;;
esac
EOF
# The signing certificate: `security find-identity` lists it once $STATE/cert exists, and the
# stand-in make-dev-cert.sh (WORKLENS_DEV_CERT_SCRIPT) makes it, or fails with STUB_CERT=fail.
# Neither writes to calls unless it is asked to make something, so the runs above stay silent.
cat > "$BIN/security" <<'EOF'
#!/bin/bash
[[ "$1" == find-identity && -e "$STUB_STATE/cert" ]] && echo '  1) 3F9A0C1E "Daytrace Dev"'
exit 0
EOF
cat > "$TMP/make-dev-cert.sh" <<'EOF'
#!/bin/bash
echo cert >> "$STUB_STATE/calls"
[[ "${STUB_CERT:-ok}" == fail ]] && { echo "error: the trust step was cancelled (stand-in)" >&2; exit 1; }
touch "$STUB_STATE/cert"
EOF
chmod +x "$BIN"/* "$TMP/make-dev-cert.sh" || fail "could not make the stand-in tools executable"
for tool in xcode-select swift git pgrep security; do
  [[ "$(PATH="$BIN:/usr/bin:/bin" command -v "$tool")" == "$BIN/$tool" ]] || fail "the stand-in $tool is not first on PATH"
done

# Runs bootstrap from a fresh state; $1 is the starting toolchain: missing, ready, broken (a
# developer directory that runs neither), broken-git (Swift runs, git does not) or gone (a
# developer directory that no longer exists).
# Sets out, err, calls and status.
run() {
  local start="$1"; shift
  rm -rf "$STATE" "$TMP/home"; mkdir -p "$STATE" "$TMP/home"; : > "$STATE/calls"
  # OLD_FOLDER=dir or link: a Mac set up before the rename, or one whose folder is on an absent disk.
  local base="$TMP/home/Library/Application Support"
  case "${OLD_FOLDER:-}" in
    dir) mkdir -p "$base/Worklens" "$base/Daytrace" ;;
    link) mkdir -p "$base"; ln -s "$TMP/absent-disk" "$base/Worklens" ;;
  esac
  case "$start" in
    ready) mkdir -p "$STATE/dev"; touch "$STATE/installed" ;;
    ready-cert) mkdir -p "$STATE/dev"; touch "$STATE/installed" "$STATE/cert" ;;
    broken) mkdir -p "$STATE/dev"; touch "$STATE/broken" ;;
    broken-git) mkdir -p "$STATE/dev"; touch "$STATE/broken" "$STATE/swift-ok" ;;
    gone) touch "$STATE/installed" ;;  # xcode-select names a folder that is not there
  esac
  env HOME="$TMP/home" PATH="$BIN:/usr/bin:/bin" STUB_STATE="$STATE" \
    WORKLENS_DEV_CERT_SCRIPT="$TMP/make-dev-cert.sh" \
    STUB_INSTALL="${STUB_INSTALL:-finish}" WORKLENS_CLT_POLL=0.1 WORKLENS_CLT_NOTE=0 \
    WORKLENS_CLT_UNSEEN="${UNSEEN:-600}" WORKLENS_CLT_TIMEOUT="${TIMEOUT:-60}" \
    bash "$SCRIPT" "$@" > "$TMP/out" 2> "$TMP/err" < /dev/null
  status=$?
  out="$(cat "$TMP/out")"
  err="$(cat "$TMP/err")"
  calls="$(cat "$STATE/calls")"
}

# No em or en dash in what a person reads (docs/copy.md).
no_dashes() {
  [[ "$out$err" != *"—"* && "$out$err" != *"–"* ]] || fail "$1: printed a dash"$'\n'"$out$err"
}

bash -n "$SCRIPT" || fail "$SCRIPT does not parse"
pass "$SCRIPT parses"

run ready --help
[[ "$out" == *"--dry-run"* && "$out" == *"--clone-only"* ]] || fail "--help: no usage"$'\n'"$out"
pass "--help prints the usage"

# ---------------------------------------------------------------- the plan, before any write

run missing --dry-run
(( status == 0 )) || fail "missing, dry run: exit $status"$'\n'"$err"
[[ "$out" == *"install Apple's command line tools"* ]] || fail "missing, dry run: the plan does not name the tools"$'\n'"$out"
[[ "$out" == *"would run 'xcode-select --install'"* ]] || fail "missing, dry run: does not say it would install them"$'\n'"$out"
[[ -z "$calls" ]] || fail "missing, dry run: ran $calls"
[[ ! -e "$TMP/home/Library" ]] || fail "missing, dry run: wrote under HOME"
pass "missing tools, dry run: named in the plan, nothing run, swift and git never touched"

run ready --dry-run
(( status == 0 )) || fail "ready, dry run: exit $status"
[[ "$out" != *"command line tools"* ]] || fail "ready, dry run: mentions the tools"$'\n'"$out"
[[ "$out" == *"Apple Swift version 6.4"* ]] || fail "ready, dry run: no Swift version"$'\n'"$out"
[[ "$calls" != *install* ]] || fail "ready, dry run: asked for an install"
pass "tools present, dry run: the plan is unchanged"

run missing
(( status == 0 )) || fail "missing, declined: exit $status"
[[ "$out" == *"Nothing was changed."* ]] || fail "missing, declined: $out"
[[ -z "$calls" ]] || fail "missing, declined: ran $calls"
pass "missing tools, no answer: nothing is installed"

# ---------------------------------------------------------------- the install

STUB_INSTALL=finish run missing --yes --clone-only
(( status == 0 )) || fail "missing, install: exit $status"$'\n'"$out"$'\n'"$err"
[[ "$out" == *"Installing Apple's command line tools"* ]] || fail "missing, install: no step"$'\n'"$out"
[[ "$out" == *"A macOS dialog is waiting for you"* ]] || fail "missing, install: off a terminal, does not say a dialog is waiting"$'\n'"$out"
[[ "$out" == *"Waiting for the command line tools · 0:0"* ]] || fail "missing, install: no progress line"$'\n'"$out"
[[ "$out" == *"✓ Installed Apple's command line tools: Apple Swift version 6.4 · 0:0"* ]] || fail "missing, install: never said the tools arrived"$'\n'"$out"
[[ "$calls" == *"clone $TMP/home/Library/Application Support/Daytrace/src"* ]] || fail "missing, install: did not go on to the clone"$'\n'"$calls"
[[ "$(head -1 "$STATE/calls")" == install ]] || fail "missing, install: ran something before the install: $calls"
no_dashes "missing, install"
pass "missing tools, --yes: installed through Apple's dialog, waited, then carried on to the clone"

for old in dir link; do
  OLD_FOLDER=$old run ready-cert --dry-run
  (( status == 0 )) || fail "older install ($old): exit $status"$'\n'"$out"$'\n'"$err"
  [[ "$out" == *"Application Support/Worklens/src"* && "$out" != *"Application Support/Daytrace"* ]] \
    || fail "older install ($old): does not use its own folder"$'\n'"$out"
done
pass "a Mac set up before the rename keeps its Worklens folder"

STUB_INSTALL=cancel run missing --yes --clone-only
(( status == 1 )) || fail "missing, cancelled: exit $status"
[[ "$err" == *"Apple's dialog closed"* && "$err" == *"safe"* ]] || fail "missing, cancelled: $err"
[[ "$calls" != *clone* ]] || fail "missing, cancelled: cloned anyway"
no_dashes "missing, cancelled"
pass "missing tools, dialog cancelled: stops, says re-running is safe"

TIMEOUT=2 STUB_INSTALL=hang run missing --yes --clone-only
(( status == 1 )) || fail "missing, timeout: exit $status"
[[ "$err" == *"did not appear within 2 seconds"* && "$err" == *"safe"* ]] || fail "missing, timeout: $err"
[[ "$calls" != *clone* ]] || fail "missing, timeout: cloned anyway"
no_dashes "missing, timeout"
pass "missing tools, no tools by the ceiling: stops, says re-running is safe"

UNSEEN=0 TIMEOUT=1 STUB_INSTALL=nowindow run missing --yes --clone-only
(( status == 1 )) || fail "missing, no window: exit $status"
[[ "$out" == *"installer window has not shown up"* ]] || fail "missing, no window: never said so"$'\n'"$out"
[[ "$(grep -c 'has not shown up' "$TMP/out")" -eq 1 ]] || fail "missing, no window: said it more than once"
[[ "$err" == *"did not appear within"* ]] || fail "missing, no window: did not wait to the ceiling: $err"
pass "missing tools, no installer window ever seen: says so once, keeps waiting"

STUB_INSTALL=fail run missing --yes --clone-only
(( status == 1 )) || fail "missing, install refused: exit $status"
[[ "$err" == *"could not start installing"* && "$err" == *"(stand-in)"* && "$err" == *"safe"* ]] || fail "missing, install refused: $err"
[[ "$calls" != *clone* ]] || fail "missing, install refused: cloned anyway"
no_dashes "missing, install refused"
pass "missing tools, xcode-select refuses: stops with what macOS said"

# ---------------------------------------------------------------- every dialog in the first minute

run missing --dry-run
[[ "$out" == *"3 things to answer in the first minute, then you can walk away:"* ]] \
  || fail "dialogs, dry run: no list of what needs you"$'\n'"$out"
[[ "$out" == *"1. macOS: your password, to trust Daytrace's signing certificate"* \
  && "$out" == *"2. your keychain: Always Allow"* && "$out" == *"3. Apple: Install for its command line tools"* ]] \
  || fail "dialogs, dry run: the list is not certificate, keychain, then Apple's tools"$'\n'"$out"
[[ "$out" != *"typed here"* ]] || fail "dialogs, dry run: promised a typed password with no terminal"$'\n'"$out"
[[ "$out" == *"would make the signing certificate first"* ]] || fail "dialogs, dry run: no word on the certificate"$'\n'"$out"
[[ "$calls" != *cert* ]] || fail "dialogs, dry run: made the certificate"
pass "no terminal, dry run: the certificate, Always Allow and Apple's dialog are listed up front"

# H7: the plan, what the person will see and how long it takes are the end of the dry run, so an
# agent can show all three in one message and ask once.
tail_block="$(printf '%s\n' "$out" | sed -n '/^You will see /,$p')"
[[ "$tail_block" == *"1. macOS: your password"* && "$tail_block" == *"3. Apple: Install"* ]] \
  || fail "one message, dry run: the dialogs are not after the dry run's details"$'\n'"$out"
[[ "$tail_block" == *"How long: a few minutes, plus up to 20 for Apple's tools to download, in 9 steps."* ]] \
  || fail "one message, dry run: no time range after the dialogs"$'\n'"$out"
[[ "$tail_block" != *"would "* ]] || fail "one message, dry run: details come after the dialogs"$'\n'"$out"
[[ "$(printf '%s\n' "$out" | tail -2 | head -1)" == "Nothing has changed. To go ahead, "* ]] \
  || fail "one message, dry run: does not end by saying nothing changed"$'\n'"$out"
no_dashes "one message, dry run"
pass "dry run ends with what you will see and how long, after its own details"

run ready-cert --dry-run
[[ "$out" == *"Nothing will need you after your yes"* ]] || fail "certificate present, dry run: $out"
[[ "$out" == *"How long: a few minutes, in 9 steps."* ]] || fail "certificate present, dry run: no time"$'\n'"$out"
[[ "$out" != *"create a certificate"* ]] || fail "certificate present, dry run: plans to make one again"
pass "certificate and tools already here: nothing to answer"

STUB_SETUP=1 STUB_INSTALL=finish run missing --yes
(( status == 0 )) || fail "full run: exit $status"$'\n'"$out"$'\n'"$err"
order="$(grep -E '^(cert|install|clone .*|setup .*)$' "$STATE/calls" | sed 's/ .*//' | tr '\n' ' ')"
[[ "$order" == "cert install clone setup " ]] || fail "full run: ran '$order', wanted the certificate before the tools"
[[ "$out" == *"macOS will ask for your password to trust Daytrace's signing certificate."* ]] \
  || fail "full run: no sentence before the trust dialog"$'\n'"$out"
[[ "$out" == *"you can walk away"* ]] || fail "full run: never said the person can walk away"$'\n'"$out"
grep -qx 'setup --yes --quiet --first-step 5 --steps 9' "$STATE/calls" || fail "full run: setup.sh was not told to carry on from step 5 of 9: $(cat "$STATE/calls")"
for row in "[1/9] Checking this Mac" "[2/9] Trusting the signing certificate" "✓ Trusted the signing certificate · " \
    "[3/9] Installing Apple's command line tools" "[4/9] Downloading the source" "✓ Downloaded the source · "; do
  [[ "$out" == *"$row"* ]] || fail "full run: no '$row' line"$'\n'"$out"
done
[[ "$out" != *"==>"* ]] || fail "full run: still prints '==>' headers"$'\n'"$out"
no_dashes "full run"
pass "a full run makes the certificate before the tools install, numbers its steps, and hands setup.sh step 5 of 9"

STUB_SETUP=1 run ready --yes --verbose
grep -qx 'setup --yes' "$STATE/calls" || fail "--verbose: setup.sh was still told to be quiet: $(cat "$STATE/calls")"
[[ "$(grep -E '^(cert|clone .*|setup .*)$' "$STATE/calls" | sed 's/ .*//' | tr '\n' ' ')" == "cert clone setup " ]] \
  || fail "tools present: $(cat "$STATE/calls")"
[[ "$out" == *"You can walk away now."* ]] || fail "tools present: no walk-away line"$'\n'"$out"
pass "tools already here: the certificate, then walk away"

STUB_CERT=fail STUB_SETUP=1 run missing --yes
(( status == 1 )) || fail "certificate refused: exit $status"
[[ "$err" == *"signing certificate was not made"* && "$err" == *"safe"* ]] || fail "certificate refused: $err"
[[ "$calls" != *install* && "$calls" != *clone* ]] || fail "certificate refused: carried on: $calls"
pass "a cancelled trust dialog stops before the tools and the clone"

STUB_INSTALL=finish run missing --yes --clone-only
[[ "$calls" != *cert* ]] || fail "--clone-only made the certificate"
pass "--clone-only makes no certificate"

# ---------------------------------------------------------------- the half-broken case

STUB_INSTALL=already run broken --yes --clone-only
(( status == 1 )) || fail "broken, already installed: exit $status"
[[ "$out" == *"they look broken"* ]] || fail "broken: not called broken"$'\n'"$out"
[[ "$err" == *"already installed"* && "$err" == *"#the-command-line-tools-are-broken"* ]] || fail "broken, already installed: $err"
[[ "$calls" != *clone* ]] || fail "broken, already installed: cloned anyway"
no_dashes "broken, already installed"
pass "broken tools macOS will not reinstall: stops with the troubleshooting section"

STUB_INSTALL=finish run broken --yes --clone-only
(( status == 0 )) || fail "broken, reinstalled: exit $status"$'\n'"$err"
[[ "$calls" == *clone* ]] || fail "broken, reinstalled: did not go on to the clone"
pass "broken tools macOS reinstalls: carries on"

run broken-git --dry-run
(( status == 0 )) || fail "broken git, dry run: exit $status"
[[ "$out" == *"they look broken"* && "$out" == *"install Apple's command line tools"* ]] || fail "broken git: Swift alone counted as ready"$'\n'"$out"
[[ "$calls" != *install* ]] || fail "broken git, dry run: asked for an install"
pass "Swift runs but git does not: broken, and named in the plan"

run gone --dry-run
(( status == 0 )) || fail "deleted developer folder, dry run: exit $status"
[[ "$out" == *"they look broken"* ]] || fail "deleted developer folder: not called broken"$'\n'"$out"
[[ "$calls" != *swift* && "$calls" != *git* ]] || fail "deleted developer folder: ran $calls"
pass "a developer folder that no longer exists: broken, without running swift or git"

# ---------------------------------------------------------------- the docs it points at

anchor="$(sed -n 's/^TROUBLE_URL=.*#\([a-z0-9-]*\)"$/\1/p' "$SCRIPT")"
[[ -n "$anchor" ]] || fail "no troubleshooting link in $SCRIPT"
grep -E '^#{2,3} ' docs/user/troubleshooting.md \
  | sed -E 's/^#+ //' | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9 -]//g; s/ /-/g' \
  | grep -Fxq "$anchor" || fail "docs/user/troubleshooting.md has no #$anchor section"
pass "the troubleshooting section it links to exists"

echo "$passed checks passed"
