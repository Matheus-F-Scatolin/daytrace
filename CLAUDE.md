# Daytrace — notes for AI coding agents

Daytrace is a macOS menu-bar app (Swift, SwiftPM, no Xcode project) that screenshots the
user's own screen, describes frames with Gemini 3.5 Flash-Lite, and lays each day out as a
timeline. It is a personal optimization tool, not surveillance.
Each GitHub issue is the spec for one unit of work.

**Read [CONTRIBUTING.md](CONTRIBUTING.md) once, at the start of a session that will touch code.**
It has the toolchain, the make targets, the Command Line Tools traps, the two-target rule and the
privacy and voice conventions — everything a human contributor needs, which is everything you
need too. This file is only the part that is specific to working through an agent session.

## If someone asks you to install Daytrace

They pasted the repository link and said *set it up*, or something like it. You may be reading
this from GitHub before any clone exists; that is expected. Installing touches no code, so skip
CONTRIBUTING.md and the rest of this file.

**What to run.** Pick one, then follow the steps below for it.

- No checkout yet (the usual case): the one-line install. It clones into
  `~/Library/Application Support/Worklens/src`, the folder the app updates itself from.
  ```bash
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/bootstrap.sh)" -- --dry-run
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/bootstrap.sh)" -- --yes
  ```
- Already inside a Daytrace checkout (there is a `Package.swift` and `scripts/setup.sh`):
  `make setup SETUP_ARGS="--dry-run --yes"`, then `make setup SETUP_ARGS=--yes`. Its dry run
  lists commands rather than dialogs, so name the dialogs from step 1 yourself.

**The steps.**

1. Run the dry run, then send the person **one message** that has all of it, and ask once. The
   dry run ends with the three parts that message needs: the plan (*What this will do*: what is
   downloaded, built, put in their login keychain, copied to `/Applications` and put on their
   `PATH`), *You will see* (the dialogs that will be theirs to answer, all in the first minute:
   Apple's **Install** and its license when the tools are missing, about a gigabyte; a macOS
   password to trust the signing certificate; a keychain **Always Allow**) and *How long*. Keep
   it short: the plan as a few bullets, the dialogs as a list, the time on one line, then the
   question. Do not send the dialogs as a second message after the yes. Run the real command
   only after they say yes in chat. `--yes` stands in for the one question the script would
   have asked them on a terminal, so it is their answer, not yours.
2. Run the real command in the background and read its output as it goes. A first install
   clones, resolves packages, builds from clean and waits on the dialogs above, which can take
   longer than a 10-minute foreground timeout on a slower Mac or while the person reads a
   dialog. Off a terminal every step prints a `[k/9]` line when it starts and a `✓` line with its
   time when it ends, and the build adds a line at every tenth of the way. Report those as stages
   (the tools, the source, the build, installing, opening), keeping one short progress message
   current where you can, rather than pasting the raw lines. If the tools dialog was closed or
   the hour ran out, the script stops having changed nothing else; say so, and that running the
   same command again is safe. If you can only run it in the foreground and it times out, run
   the same command again: it picks up where the last one stopped.
3. If it fails, the script prints the last error lines, the path of the whole build log and a
   `docs/user/troubleshooting.md` section. Read those, say what went wrong in a sentence, and
   offer to run it again. Re-running is safe: every step checks whether it already happened.
4. When it finishes, Daytrace is open on its welcome window and the script's last block,
   *What is left for you*, is three lines. Pass it on in one sentence (the two steps there are
   theirs: Screen Recording, then one way to summarize), and stop there. When you are Claude
   Code, they are likely signed in to a Claude plan already, so that is the quickest way to
   summarize; say so, and leave **Connect** to them.

**Never do these.**

- Never ask for, echo or paste an API key in chat. The Gemini key goes into the welcome window
  (or Settings → Connections) by the person's own hand, never through you.
- Never run `claude auth login` or `codex login` for the person, and never read their
  credentials (keychain items, `~/.claude`, `~/.codex` or any token file). Signing in is their own
  step in Terminal; at most, say which command to run.
- Never write a real key into any `.env`, and do not edit `.env` files at all for an install.
- Never grant a permission, answer a macOS dialog or click anything in System Settings for the
  person: Screen Recording, Accessibility, Automation, the keychain and the certificate trust
  prompt are all theirs.
- Never run `make install-env` or set `DATA_DIR`; the installed app keeps its data in
  `~/Library/Application Support/Worklens` on its own.
- Do not create an `AGENTS.md` or any other file in the checkout. An untracked file there makes
  the app's **Update and restart…** skip its `git pull`.
- No `sudo`. Nothing in the install needs it; if a step seems to, stop and say so.

**The person's own steps**, which you name and leave to them:

- Allowing **Screen Recording** when macOS asks. Coming back to Daytrace, the welcome window
  counts three seconds down and relaunches it, so the grant takes; **Not now** holds that.
- Connecting one way to summarize screenshots on the welcome window's *How Daytrace summarizes*
  page; any one is enough, in this order: their Claude plan (they run `claude auth login` in
  Terminal themselves, then press **Connect**), their ChatGPT plan (`codex login`, then
  **Connect**), or a Gemini key created at <https://aistudio.google.com/apikey> on a paid,
  billing-enabled project and pasted in. Or looking around first: **Show me around** on the last
  page runs the tour over a sample week, with nothing connected.
- Leaving **Open Daytrace when you log in** on, on the last page. macOS usually lists a self-signed
  app under Login Items switched off, so a short sheet offers **Open Login Items…**, where they
  switch Daytrace on themselves.
- Optionally, adding Daytrace to Claude Desktop: quit Claude Desktop first (while it is open it
  puts its old settings back), then **Connect** on the welcome window's last page, then open
  Claude Desktop again. If this session runs inside Claude Desktop, quitting it ends the session,
  so leave this step for last and say so.

## Where things are documented (open only the one you need)

| You need | Read |
|---|---|
| Toolchain, make targets, conventions, privacy and voice rules | `CONTRIBUTING.md` |
| Principles, stack, build order | `docs/PLAN.md` (a short index) |
| The words a user reads: vocabulary, copy shapes, how numbers and dates are formatted | `docs/copy.md` |
| Where a type, table or config key lives; wiring; CLI convention | `docs/architecture.md` |
| The exact Gemini request and response shapes | `docs/api-shapes.md` |
| Why a decision was made; cost model; milestones; user-only steps | `docs/decisions.md` |
| How the app shell wires a stack together | `docs/wiring/*.md` |
| What a *user* needs: install, permissions, configuration, cost, integrations | `docs/user/index.md` (the index), then the one page it names |
| A symptom the app or the CLI is showing | `docs/user/troubleshooting.md`, whose anchors `HelpLink` names |

## Keep the session small

Sessions in this repo have bloated on whole-file dumps, raw screenshots and re-reading the
plan. `python3 scripts/session-audit.py` shows where a session's context went.

- Orient with `scripts/outline.sh <file>` (declarations with line numbers, ~2 k chars) or
  `Grep`, then `Read` with `offset`/`limit`. Never `cat` a whole `.swift` file, and never
  several files in one Bash call. `Sources/Worklens/App/AppModel.swift` (148 k chars) is the
  worst offender.
- Filter build output: `swift build 2>&1 | grep -E 'error|warning:' | head -40`; tests:
  `make test 2>&1 | tail -30`.
- Screenshots: `scripts/shot-small.sh <in.png>` first (800 px JPEG, ~50 KB instead of
  ~500 KB), then `Read` the small file once.
- Config keys: grep `Sources/WorklensCore/Config/ConfigKeys.swift`, the one registry every key
  list derives from; do not re-read `.env.example` or `Package.swift` to remember them.
- One session per issue (worktrees already do this); `/compact` after a milestone.

## The three facts worth repeating

Everything else is in `CONTRIBUTING.md`; these are the ones that quietly ruin a session.

- **`make test`, never bare `swift test`.** On this machine `swift test` prints "Build complete!",
  runs nothing and exits **0**. A run that does not end in a test count did not happen.
- **`WorklensCore` holds the logic, `Worklens` holds SwiftUI and the CLI.** If something is hard
  to test, it is probably on the wrong side of that line.
- **Never log screenshot contents, window titles, URLs or API keys at `info` or above**, and keep
  everything written about the day in the second person with no scores or comparisons.

## Verified external API shapes

Do not re-derive these from memory; they were checked live on 2026-09-07 and are quoted in
`docs/api-shapes.md`: Gemini `generateContent` (camelCase `generationConfig`, `thinkingConfig.thinkingLevel`,
`mediaResolution`, `responseJsonSchema`).
