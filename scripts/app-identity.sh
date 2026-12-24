# shellcheck shell=bash
# Sourced, never run: the shell side of `AppIdentity` (Sources/WorklensCore/Config/AppIdentity.swift).
#
# Daytrace has two identities. `main` is the real app; `rehearsal` is "Daytrace Rehearsal", the
# second app `make rehearse` installs so the owner can walk through a first install without
# touching the real one (docs/rehearsal.md). Every name that ties an install to this Mac comes
# from here, so bundle.sh, sign.sh, install.sh, setup.sh, rehearse.sh and rehearse-clean.sh
# cannot disagree about them, and the Swift side's test pins the same strings.
#
#   source scripts/app-identity.sh
#   wl_identity rehearsal          # or main
#   wl_guard "$path" "$link" …     # rehearsal: exit 70 if any of them is the real app's
#
# The guard is the point. A rehearsal run that would resolve to `Daytrace.app` (or the old
# `Worklens.app`), anything in
# `~/Library/Application Support/Daytrace`, the `daytrace` or `worklens` link or `dev.worklens.app` (or a
# keychain service of the real app's) stops before it does anything.

# WL_DISPLAY_NAME is the product's name, Daytrace: the bundle (WL_APP_BUNDLE), what Info.plist
# says and what every message to a person uses. WL_APP_NAME is the project's old name: the bundle
# an older build was installed as (WL_LEGACY_APP_BUNDLE), so install.sh can quit and remove it, and
# the Application Support folder of an older install. WL_SUPPORT is that folder where it exists and
# WL_SUPPORT_NAME's, the one a new install makes, where it does not.
# WL_CLI is the command install.sh links onto your PATH; WL_LEGACY_CLI, when set, is linked beside
# it under the old name. WL_MCP_NAME is the key an AI client files the server under, and
# WL_LEGACY_MCP_NAME the key older builds used, which the app moves on Connect.
wl_identity() {
  case "${1:-main}" in
    main)
      WL_IDENTITY=main
      WL_APP_NAME="Worklens"
      WL_DISPLAY_NAME="Daytrace"
      WL_SUPPORT_NAME="Daytrace"
      WL_BUNDLE_ID="dev.worklens.app"
      WL_CLI="daytrace"
      WL_LEGACY_CLI="worklens"
      WL_MCP_NAME="daytrace"
      WL_LEGACY_MCP_NAME="worklens"
      WL_KEYCHAIN_PREFIX="dev.worklens"
      ;;
    rehearsal)
      WL_IDENTITY=rehearsal
      WL_APP_NAME="Worklens Rehearsal"
      WL_DISPLAY_NAME="Daytrace Rehearsal"
      WL_SUPPORT_NAME="Worklens Rehearsal"
      WL_BUNDLE_ID="dev.worklens.rehearsal"
      WL_CLI="worklens-rehearsal"
      WL_LEGACY_CLI=""
      WL_MCP_NAME="worklens-rehearsal"
      WL_LEGACY_MCP_NAME=""
      WL_KEYCHAIN_PREFIX="dev.worklens.rehearsal"
      ;;
    *) echo "error: unknown identity '$1'" >&2; return 2 ;;
  esac
  WL_APP_BUNDLE="$WL_DISPLAY_NAME.app"
  WL_LEGACY_APP_BUNDLE="$WL_APP_NAME.app"
  WL_BUILD_APP="build/$WL_APP_BUNDLE"
  # The rule of AppIdentity.appSupportDir: the old folder wins where it exists, a link included
  # even while its disk is away, so an install keeps its data. bootstrap.sh and uninstall.sh,
  # which run with no checkout to source this from, repeat it.
  WL_SUPPORT="$HOME/Library/Application Support/$WL_APP_NAME"
  if [[ ! -e "$WL_SUPPORT" && ! -L "$WL_SUPPORT" ]]; then
    WL_SUPPORT="$HOME/Library/Application Support/$WL_SUPPORT_NAME"
  fi
  WL_GOOGLE_SERVICE="$WL_KEYCHAIN_PREFIX.google"
}

# True when one string names something of the real app's: a path to Daytrace.app or the old
# Worklens.app or into either,
# ~/Library/Application Support/Daytrace (or Worklens) or anything inside it, a file or MCP key called
# `daytrace` or `worklens`, the real bundle identifier, or a keychain service of the real app's.
wl_is_real() {
  local s="${1%/}"
  case "$s" in
    "") return 1 ;;
    */Daytrace.app|*/Daytrace.app/*|Daytrace.app) return 0 ;;
    */Worklens.app|*/Worklens.app/*|Worklens.app) return 0 ;;
    *"/Application Support/Daytrace"|*"/Application Support/Daytrace/"*) return 0 ;;
    *"/Application Support/Worklens"|*"/Application Support/Worklens/"*) return 0 ;;
    */worklens|worklens|*/daytrace|daytrace) return 0 ;;
    dev.worklens.rehearsal|dev.worklens.rehearsal.*) return 1 ;;
    dev.worklens.app|dev.worklens.app.*|dev.worklens.*) return 0 ;;
  esac
  return 1
}

# In a rehearsal, refuse (exit 70, before anything happens) when any argument is the real app's.
# A no-op for the real identity, whose scripts are allowed to touch the real app.
wl_guard() {
  [[ "${WL_IDENTITY:-main}" == rehearsal ]] || return 0
  local s
  for s in "$@"; do
    if wl_is_real "$s"; then
      echo "error: refusing to go on: this rehearsal would touch the real Daytrace ($s)." >&2
      echo "       The rehearsal only ever uses Daytrace Rehearsal.app, worklens-rehearsal," >&2
      echo "       dev.worklens.rehearsal and ~/Library/Application Support/Worklens Rehearsal." >&2
      exit 70
    fi
  done
}
