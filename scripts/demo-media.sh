#!/usr/bin/env bash
# Re-renders the README's pictures into docs/media: today.png, week.png and the moving hero,
# hero.webp. `make demo-media` runs this.
#
# The pictures come from the built-in sample week, drawn offscreen by the hidden
# `worklens render-demo` (no screen capture, no Screen Recording permission). Two things keep a
# re-render identical to the committed one:
#   - the date is pinned (DEMO_DATE, default 2026-10-05): the sample's days move with the clock,
#     so an unpinned render would date every picture today;
#   - it runs under a throwaway home and data folder, from a throwaway working directory, so no
#     .env, setting or data of a real install is read, and nothing of one is written.
# The hero's frames are stepped one by one from `HeroLoop` and encoded with img2webp, which
# `brew install webp` provides. Light mode only.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
DATE=${DEMO_DATE:-2026-10-05}
MEDIA="$ROOT/docs/media"

if ! command -v img2webp >/dev/null 2>&1; then
  echo "make demo-media needs img2webp to encode the hero loop: brew install webp" >&2
  exit 1
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/data" "$WORK/media" "$WORK/frames"

echo "==> Building the worklens command (release)"
# A failed build stops here: rendering with the binary an older build left would write
# pictures of code that is no longer there.
if ! swift build -c release --product Worklens >"$WORK/build.log" 2>&1; then
  grep -E 'error' "$WORK/build.log" | head -20 >&2 || tail -20 "$WORK/build.log" >&2
  echo "the build failed, so nothing was rendered" >&2
  exit 1
fi
BIN="$ROOT/.build/release/Worklens"
[ -x "$BIN" ] || { echo "no $BIN after the build" >&2; exit 1; }

echo "==> Rendering the sample week, the date pinned to $DATE"
echo "    under a throwaway home and data folder"
(
  cd "$WORK"
  # Foundation takes the home folder from CFFIXED_USER_HOME, not HOME.
  env HOME="$WORK/home" CFFIXED_USER_HOME="$WORK/home" DATA_DIR="$WORK/data" \
    "$BIN" render-demo --date "$DATE" --out "$WORK/media" --frames "$WORK/frames"
)

echo "==> Encoding the hero loop"
# 25 frames a second (HeroLoop.framesPerSecond), looping forever. Every frame is a keyframe
# (-kmax 1): a lossy difference frame skips pixels that changed only a little, so the end of a
# crossfade would leave a faint ghost of the page before it.
if ! encoded=$(img2webp -loop 0 -lossy -q 82 -m 4 -kmin 0 -kmax 1 -d 40 "$WORK"/frames/frame-*.png \
    -o "$WORK/media/hero.webp" 2>&1); then
  printf '%s\n' "$encoded" >&2
  exit 1
fi

cp "$WORK/media/today.png" "$WORK/media/week.png" "$WORK/media/hero.webp" "$MEDIA/"
for file in today.png week.png hero.webp; do
  printf '    %-10s %s\n' "$file" "$(du -h "$MEDIA/$file" | cut -f1 | tr -d ' ')"
done
bytes=$(stat -f %z "$MEDIA/hero.webp")
if [ "$bytes" -gt 5000000 ]; then
  echo "hero.webp is over 5 MB; GitHub shows it, but slowly. Lower -q above." >&2
fi
echo "    written to docs/media"
