#!/usr/bin/env bash
# Creates the self-signed "Daytrace Dev" code-signing certificate that `make sign` looks for.
#
# macOS ties Screen Recording and Accessibility to the code signature. An ad-hoc signature ("-")
# is a different signature every time, so without a certificate every rebuild is a brand-new app
# to TCC and both grants have to be given again — which is also why `AutoUpdatePolicy` refuses to
# auto-update an ad-hoc build. The README used to ask for an eight-step trip through Keychain
# Access; this is that trip, scripted, with the two steps the wizard leaves out.
#
# Nothing here needs an Apple Developer account: this certificate is for building from source.
# A release build would use a Developer ID, which this project does not have.
#
# Unrelated to the Keychain *partition list* decision in docs/decisions.md:95-118 — that dropped
# signing the CLI binary as a fix for the Google token prompt (solved with GOOGLE_TOKEN_STORE=file).
# This is about TCC grants and the app bundle.
#
# usage: scripts/make-dev-cert.sh [--quiet]
#   --quiet   only the prompts, the warnings and the errors: an install that shows one line per
#             step (bootstrap.sh, setup.sh --quiet) has already said what this asks for
set -euo pipefail

QUIET=0
[[ "${1:-}" == --quiet ]] && QUIET=1
# Says something unless --quiet; prompts, warnings and errors are never quiet.
say() { (( QUIET )) || echo "$@"; }

cd "$(dirname "$0")/.."

NAME="${SIGN_IDENTITY:-Daytrace Dev}"
# A Mac set up before the rename keeps its certificate: a second one would reset its grants.
if [[ -z "${SIGN_IDENTITY:-}" ]] \
    && security find-identity -v -p codesigning | grep -F '"Worklens Dev"' >/dev/null; then
  NAME="Worklens Dev"
fi
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# LibreSSL, deliberately: OpenSSL 3 from Homebrew writes a PKCS#12 with PBKDF2/AES that
# `security import` rejects, and $PATH may well have one.
OPENSSL=/usr/bin/openssl

if [[ ! -f "$KEYCHAIN" ]]; then
  echo "error: no login keychain at $KEYCHAIN" >&2
  exit 1
fi

# Idempotent: `find-identity -v` lists only identities codesign will actually accept, so this is
# the same question `sign.sh` asks, and re-running after a success is a no-op.
if security find-identity -v -p codesigning | grep -Fq "\"$NAME\""; then
  say "\"$NAME\" is already installed and trusted — nothing to do."
  (( QUIET )) || security find-identity -v -p codesigning | grep -F "\"$NAME\""
  exit 0
fi

(( QUIET )) || cat <<EOF
This creates a self-signed code-signing certificate called "$NAME" in your login keychain,
so Daytrace keeps its Screen Recording and Accessibility grants across rebuilds.

You will be asked for:
EOF
# The list matches the path this run is on: a terminal types the partition-list password, and a
# run with no terminal (an agent's) gets a keychain Always Allow at the test signature below.
if (( QUIET )); then
  :
elif [[ -t 0 ]]; then
  cat <<'EOF'
  • your login password, typed here, for the key's partition list (without it codesign
    raises a keychain dialog on every build, which would also wedge unattended auto-updates)
  • an authentication prompt from macOS, to mark the certificate as trusted for code signing

EOF
else
  cat <<'EOF'
  • an authentication prompt from macOS, to mark the certificate as trusted for code signing
  • a keychain dialog asking whether codesign may use the key: click "Always Allow"

EOF
fi

WORK=$(mktemp -d)
# The private key is on disk for a few seconds. It leaves with the shell, whatever happens.
trap 'rm -rf "$WORK"' EXIT
chmod 700 "$WORK"

# A config file rather than -addext: LibreSSL's support for -addext has varied, and [req]'s
# x509_extensions is understood by every version macOS has shipped.
cat > "$WORK/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
prompt = no
x509_extensions = codesign

[ dn ]
CN = $NAME

[ codesign ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF

say "==> generating the key and certificate"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# The passphrase only has to survive the next command.
P12PASS=$("$OPENSSL" rand -hex 16)
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$NAME" -out "$WORK/cert.p12" -passout "pass:$P12PASS"

say "==> importing into the login keychain"
security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$P12PASS" \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null

# `-T` alone is not enough on modern macOS: the new key's partition list still stops codesign,
# and the dialog it raises is the one #36 spent a day on in another guise. Scoped to this key by
# label, so no other item's partitions move.
PARTITION_SET=0
if [[ -t 0 ]]; then
  say
  read -rsp "login password (for the key's partition list, not shown): " LOGIN_PASSWORD
  echo >&2
  if security set-key-partition-list -S apple-tool:,apple:,codesign: -s -l "$NAME" \
      -k "$LOGIN_PASSWORD" "$KEYCHAIN" >/dev/null 2>&1; then
    say "partition list set"
    PARTITION_SET=1
  else
    echo "warning: could not set the key's partition list — the first 'make sign' will raise a" >&2
    echo "         keychain dialog; click \"Always Allow\" there and it will not come back." >&2
  fi
  unset LOGIN_PASSWORD
else
  say "not a terminal, so the partition list was left alone: the keychain asks once instead, below"
fi

say "==> trusting it for code signing (macOS will ask you to authenticate)"
# User trust domain: no -d, so this needs no admin rights and touches nothing system-wide.
# codeSign only — the certificate has no business being trusted for anything else.
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

say
if security find-identity -v -p codesigning | grep -Fq "\"$NAME\""; then
  (( QUIET )) || security find-identity -v -p codesigning | grep -F "\"$NAME\""

  # One throwaway signature now, so any keychain dialog for the key comes while the person is
  # still here, not at the first build minutes later. With the partition list set it passes
  # silently; without it (no terminal, or the password did not take) macOS asks once, and
  # "Always Allow" there is what the build and later updates rely on.
  # Without the partition list the keychain dialog is coming now, so that line is a prompt and
  # shows even under --quiet (on stderr, which setup.sh --quiet leaves on the terminal).
  if (( PARTITION_SET )); then
    say "==> signing a test file with it"
  else
    echo "==> signing a test file with it: click \"Always Allow\" when the keychain asks" >&2
  fi
  cp /usr/bin/true "$WORK/probe"
  if codesign --force --sign "$NAME" "$WORK/probe" >/dev/null 2>&1; then
    say "codesign can use it"
  else
    echo "warning: codesign could not use the key yet, so the first 'make sign' will ask again;" >&2
    echo "         click \"Always Allow\" there." >&2
  fi
  (( QUIET )) || cat <<EOF

Done. Now: make bundle sign run

macOS sees a signature it has never seen before, so it will ask for Screen Recording and
Accessibility one more time. That is the last time — from here the signature stops changing.
EOF
else
  echo "error: the certificate was created but codesign will not accept it yet." >&2
  echo "       'security find-identity -v -p codesigning' should list \"$NAME\";" >&2
  echo "       if it does not, the trust step was cancelled. Re-run this script." >&2
  exit 1
fi
