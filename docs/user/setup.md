# Setting Daytrace up

Daytrace is built from source: there is no signed download, because this project has no Apple
Developer ID and an unsigned zip would be stopped by Gatekeeper and would lose its Screen
Recording grant on every rebuild anyway. Building it is one command.

## Requirements

- macOS 14 or later (Apple silicon or Intel)
- A Swift 6.1+ toolchain: Xcode, or Apple's command line tools. The one-line install below
  installs the tools when they are missing, which can take up to 20 minutes
- One way to summarize: a Claude or ChatGPT plan you are signed in to, or a Gemini API key —
  [summaries](#summaries)

## Things only you can do

Seven steps in a Daytrace setup cannot be done for you — they are grants, accounts and keychain
entries that belong to your Mac and your provider accounts. None of them can be automated.

| Step | Why it is yours | When |
|---|---|---|
| Run `make dev-cert` once and answer both prompts (your login password, then one macOS authentication for the trust setting) | it writes to your login keychain and changes a certificate's trust settings | before the first build, so Screen Recording and Accessibility survive rebuilds — [signing.md](../contributing/signing.md) |
| Grant **Screen Recording** and **Accessibility** again after the first certificate-signed build, and after `make install` | the signature changed, so macOS sees a new app; the first grant only reaches a copy that starts afterwards | once, then relaunch |
| Approve the monthly "continue to allow screen recording" dialog | only you can answer a macOS dialog, and missing it stops capture silently | roughly monthly — [permissions.md](permissions.md) |
| Sign in to `claude` (`claude auth login`) or `codex` (`codex login`) in Terminal, if you summarize with a plan | it is your account, and Daytrace never runs a sign-in or reads one | before you press **Connect** — [summaries](#summaries) |
| Put the Gemini key on a **paid, billing-enabled** project | on the free tier Google may train on your prompts and images | when you create the key, if you use one — [summaries](#summaries) |
| Approve the Google consent screen (**Connect** in Settings → Connections) and keep yourself on the OAuth client's **test users** list while the screen is in testing | it is your Google account and your OAuth client | only if you connect Calendar — [integrations](integrations.md) |
| Confirm your Granola plan allows personal API keys (Business plan) | Granola issues the key to you, and encrypts its own on-disk cache, so there is no fallback | only if you connect Granola — [integrations](integrations.md) |

## Install

One line, on a Mac that has never seen Daytrace. It takes a few minutes, or up to 20 when
Apple's tools have to download first:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/bootstrap.sh)"
```

It checks macOS and the Swift toolchain first, without changing anything. Then it names every
write in one block and waits for a single yes. On a Mac without Apple's command line tools (most
new Macs), that block starts with installing them:

```
Daytrace will:
  • create a certificate in your login keychain, so macOS remembers your permissions
  • install Apple's command line tools (about a gigabyte), through Apple's own dialog
  • download its source to its folder in Application Support
  • build it (a few minutes the first time, shown as a bar with the time left)
  • install Daytrace to /Applications
  • put a `daytrace` command on your PATH
  • open Daytrace, which starts on its welcome window, with a switch there to open it
    each time you log in

You will see 3 things to answer in the first minute, then you can walk away:
  1. your login password, typed here, so builds can use the certificate
  2. macOS: your password, to trust Daytrace's signing certificate
  3. Apple: Install for its command line tools, then its license
How long: a few minutes, plus up to 20 for Apple's tools to download, in 9 steps.
Continue? [y/N]
```

`-- --dry-run` at the end of the line prints the same plan and stops, changing nothing. That is what
an agent shows you before it asks: the plan, what you will see and how long it takes, in one
message, so one yes covers all of it.

Everything that needs you comes straight after your yes: the certificate is made first, so its
password and macOS's trust dialog arrive before the long download rather than ten minutes into
it. Run by an agent, with no terminal to type in, the password line becomes a keychain dialog
instead: click **Always Allow** there. After Apple's license nothing needs you until Daytrace
opens on its welcome window.

When the tools are missing, or are there but Swift will not run from them, your yes starts
`xcode-select --install`. macOS shows its own dialog: click **Install** and agree to Apple's
license. The line waits for the tools, up to an hour, prints a line every minute while it does,
and carries on by itself when they arrive. If you close the dialog, or the hour runs out, it
stops and has changed nothing else; run the line again when you are ready. When macOS says the
tools are already installed but they still do not work, see
[the command line tools are broken](troubleshooting.md#the-command-line-tools-are-broken).

From there the whole install is nine numbered steps, one line each, and every step that finishes
leaves a ✓ line with how long it took:

```
✓ Checked this Mac: macOS 15.3, Apple Swift version 6.1 · 0:01
✓ Trusted the signing certificate · 0:24
✓ Command line tools are ready · 0:00
✓ Downloaded the source · 0:09
✓ Packages ready · 0:31
[6/9] Building Daytrace ▕██████░░░░▏ 64% · about 55 s left
```

The build, the long part, is a bar with the time left, timed from your Mac's last build (the
first one guesses two and a half minutes, and says "still going" with a clock if it runs over).
Everything the compiler prints goes to the data folder's `logs/build.log`
(`~/Library/Application Support/Daytrace/data/logs/build.log` unless you set `DATA_DIR`; setup
prints the exact path) instead of your terminal, and that file is replaced on every run. If the build stops, setup stops with it and prints the last error
lines, the log's path and the section of [troubleshooting](troubleshooting.md) for what went
wrong; fix that and run the line again. Every other step's output goes to `logs/setup.log` beside
it, and `-- --verbose` at the end of the install line shows all of it instead. Piped into a file or
run by another program, each step prints its line and its ✓ line, and the bar becomes plain
lines, one at every tenth of the way.

It ends by opening Daytrace on its welcome window and printing the two things only you can do:
allow Screen Recording, then connect one way to summarize: your Claude plan, your ChatGPT plan or
a Gemini key. Or look around first: **Show me around** on the last page runs the tour over a
sample week, nothing to connect.

Two things worth knowing about that path:

- **The source folder is fixed, and moving it breaks updating.** An installed Daytrace finds the
  checkout it was built from by the absolute path stamped into the bundle at build time, so a
  folder that is renamed, moved or deleted leaves the app with no **Update and restart…** item
  ever again — [troubleshooting](troubleshooting.md#daytrace-cannot-update-itself-after-i-moved-the-source-folder).
  `~/Library/Application Support/Daytrace/src` is chosen because nobody has a reason to drag it
  somewhere else.
- **Your data never moves into it.** The app keeps its `.env`, its database and its screenshots in
  `~/Library/Application Support/Daytrace`, beside that folder and not inside it. The unattended
  path deliberately declines `make install-env`, the step that would pin `DATA_DIR` to the
  checkout — see [Configuration](#configuration).

Re-running the line is supported and is how you recover from a failure: an existing checkout at
that path is updated with `git pull --ff-only`, never replaced, and every step below it checks
whether it has already happened. A directory that is there but is not a Daytrace checkout stops
the script with a sentence and is left alone. To read the plan before any of it happens, add
`-- --dry-run` to the same line — it prints every step, asks nothing and changes nothing:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/bootstrap.sh)" -- --dry-run
```

### Install with Claude Code

Paste the repository link into [Claude Code](https://claude.com/claude-code) and ask it to set
Daytrace up:

```text
Set up Daytrace on this Mac: https://github.com/Matheus-F-Scatolin/daytrace
Follow the "If someone asks you to install Daytrace" section of its CLAUDE.md.
```

That section of [CLAUDE.md](../../CLAUDE.md) tells it what to run and what not to do. It runs the
dry run and shows you the plan, and runs the line itself with `--yes` only after you say yes in
the chat, since it has no terminal to ask you on. It never asks for your Gemini key or puts one in
a file, and it does not answer macOS dialogs or grant permissions: Apple's command line tools
dialog, the certificate's authentication prompt, Screen Recording and the key stay yours, as they
are on the line above.

### A checkout of your own

Already have a checkout of your own, or planning to change Daytrace? Clone where you like and
run setup there instead — the one-line path leaves your checkout untouched, and only the app
built from the fixed path updates from it:

```bash
git clone https://github.com/Matheus-F-Scatolin/daytrace.git
cd daytrace
make setup
```

`make setup` checks the toolchain, offers the self-signed certificate that keeps macOS
permissions across rebuilds, builds and signs the app, copies it to `/Applications` with a
`daytrace` command on your `PATH`, and launches it. Every step says what it is about to do and
waits for an answer, every step is also its own make target, and re-running it after a failure or
a `git pull` is the supported way to use it. `make setup SETUP_ARGS=--dry-run` prints the whole
sequence and changes nothing.

By hand, that is:

```bash
make dev-cert             # once per Mac — see ../contributing/signing.md
make build bundle sign
make install              # /Applications/Daytrace.app, plus `daytrace` on PATH
make run
```

`make install` symlinks `daytrace`, and `worklens`, its name before the rename, to the installed
app's own binary, so the command and the menu bar are the same signed release build reading the
same database. What it does **not** do is share permissions: macOS attributes a process launched
from a shell to the shell's application, so `daytrace capture-once` asks for Screen Recording on its own account even though the bytes are
identical. That is a macOS rule, not a Daytrace one.

Running it out of the checkout instead — `make build bundle sign && open build/Daytrace.app` — is
[in the contributor notes](../contributing/from-source.md), along with what to do if you are
working on Daytrace rather than only running it.

## The first launch

The first time Daytrace starts it opens a welcome window and captures nothing until you finish
it. Five pages:

1. **Welcome to Daytrace.** A small drawing of the sample week, a **Light**, **Dark** and
   **System** control (System follows your Mac; a new install starts in Light, and a pick
   applies at once), and what Daytrace records, where it stays and what you get, in three lines,
   with the whole of what it records and never records one disclosure away. Settings → General →
   **Appearance** changes the look later.
2. **Screen Recording**, which macOS only hands to a copy of Daytrace that starts *after* you
   allow it. One button walks you through: **Allow Screen Recording** asks macOS, waits while
   you are in System Settings, and when you come back counts three seconds down to a relaunch
   that picks the grant up (**I haven't turned it on yet** goes back to waiting). **Trouble?** has **Open System Settings** and
   **Check again**. **Skip for now** leaves it for later; the menu keeps offering the grant.
3. **How Daytrace summarizes.** Three tiles: **Claude**, **ChatGPT** and **Gemini**, each with
   one line and a pill with the same words Settings → Connections uses (**Connected**, **Not
   connected**, **Needs reconnecting**, **Not installed**). The line is the price until the tile
   is signed in, then the plan ("Signed in with your Claude Max plan" beside **Not connected**:
   signed in on this Mac, not yet used by Daytrace). A plan already signed in is ringed and open,
   and the footer's button says **Use my Claude plan**: one press connects it and moves on. Click
   another tile to open it: a plan not signed in shows its sign-in command and **Copy and
   open Terminal**: you paste it and sign in there, and when you come back the plan whose command
   you copied connects by itself, which starts sending it your screenshots. Gemini opens
   straight to its key field, so pasting the key is the whole step. **I'll pick one later** skips
   the page.
4. **Your calendar**, which is optional and puts your meetings beside what you worked on. It is
   two steps: **Allow calendar access…**, which macOS asks about once, then the accounts Daytrace
   found on this Mac. If your Google account is not among them, **Open Internet Accounts** is where
   you add it, and it shows up on the page by itself. **Not now** skips the page; Settings →
   Connections → Calendar has the same steps, and [Google Calendar](integrations/google.md) has the
   whole story.
5. **Ready.** Its first line says what is still off ("You're set", or one or two things still
   off), and a checklist shows which: **Screen Recording**, **Summaries** (with the way Daytrace
   tries first) and, optionally, **Calendar** (with the accounts it reads) and **Claude Desktop**, which **Connect** adds Daytrace to in one
   click (while Claude Desktop is open, it waits until you quit it). **Show me around** closes the window and runs the tour over a week of made-up days;
   **Skip tour** opens your own Today instead. Either one is what starts capture: until you press one, nothing
   is recorded. Accessibility and browser access are optional and live in
   Settings → Capture → Access. **Open Daytrace when you log in** is on unless you turn it off, so
   a restart does not quietly stop capture. Either button applies it; macOS usually lists a
   self-signed app under Login Items switched off, so a short sheet offers **Open Login Items…**,
   where you switch Daytrace on yourself.

A pill at the top right of every page says whether Daytrace is capturing: **Not capturing yet**
while it waits for you, and **Capturing** if you press **Start capturing** in the menu while the
window is open (finishing the window then keeps it running). Point at it for the whole sentence. On the third page each
tile's ⓘ button has what that way costs, the sign-in note and the training terms.

The menu offers **Finish setting up Daytrace** while Screen Recording, a way to summarize or the
window itself is outstanding — three things. Settings
→ General → Getting started → **Show welcome again** re-opens the window whenever you like. An install that was
already running is never shown it.

**Skip tour** fades the window out over the Daytrace window, open on your Today, which waits for
your first summary with a breathing dot. The first screenshot of a new install is summarized as
soon as it is taken rather than in a batch, so that takes about a minute. That first summary is
the proof that capture, Screen Recording and the way you summarize all work: on screen, your
first bar rises and "Your day has started." shows above it. With the window closed, one
notification says so in its own words: "Your day has started." with that first summary quoted
underneath, for example *Daytrace summarized
your first screenshot: "Edits setup.sh in VS Code." Click to open the Today page.* Clicking it
opens the Today page. It is posted once per install and only if notifications are on. The
quote is the summary stored on your timeline, never read from the window's title or address,
and a summary that names a web address, or one the model marked sensitive, is not quoted. An install that was already running never
gets it. If the first summary fails instead (a rejected key, the day's budget, no Screen
Recording), there is no notification: the menu's status line says what is wrong, as it always
does.

## Summaries

Each screenshot gets a one-line summary, and that is what makes a day searchable. Daytrace has
no server and no account of its own: it summarizes through something you already have. Any one
of these three is enough, and you can connect more than one.

| Way | What it uses | What you do |
|---|---|---|
| **Claude subscription** | your Claude plan (Pro, Max, Team), through the `claude` command of [Claude Code](https://code.claude.com/docs/en/setup) | install Claude Code, run `claude auth login` in Terminal, then come back (**Connect** if you did not copy the command from Daytrace) |
| **ChatGPT subscription** | your ChatGPT plan, through the `codex` command of [Codex](https://openai.com/codex/) | install Codex, run `codex login` in Terminal, then come back (**Connect** if you did not copy the command from Daytrace) |
| **Gemini API key** | `GEMINI_API_KEY`, billed to you by Google per screenshot | <https://aistudio.google.com/apikey> → create a key **in a billing-enabled project**, then paste it |

**You sign in yourself.** Daytrace never runs `claude auth login` or `codex login`, never reads
their credentials, and **Disconnect** only stops Daytrace using a command: it never signs you
out. To see what each command says, `daytrace summaries check`.

**The order.** With more than one connected, Daytrace tries them in the order Settings →
Connections → **Summaries** lists them (the arrows change it; it is `SUMMARY_PROVIDERS`). One
that is signed out or at its plan's limit is skipped and the next one summarizes; a notice says
so, and the first goes back to the front once it works again.

**Privacy.** With a Claude or ChatGPT plan, that company's own terms for your plan apply, and
whether it may train on your screenshots is your own setting with it: Claude's **Model
Improvement** in [Privacy settings](https://claude.ai/settings/data-privacy-controls), ChatGPT's
**Improve the model for everyone** in [Data controls](https://chatgpt.com/#settings/DataControls).

> **Use a billing-enabled Gemini project.** On Google's free tier your prompts and images may be
> used to improve their models. On a paid project they are not.

The Gemini key goes in the welcome window or Settings → Connections, or in
`~/Library/Application Support/Daytrace/.env` followed by **Reload configuration**. What each way
costs is in [cost.md](cost.md).

If anything does not behave, [troubleshooting.md](troubleshooting.md#start-here) says where to
look first.

## Configuration

The Gemini key can be typed in the app, and everything else comes from `.env` and the settings
file, resolved one key at a time through six layers. The order, the CLI that reads and writes
them, and why `DATA_DIR` is the one key Daytrace never writes for itself, are in
[configuration.md](configuration.md).

## Uninstall

From the app: Settings → Advanced → **Uninstall Daytrace…**. The sheet lists what goes before
anything is removed, with **Also delete your data** unticked; ticking it says what goes for good,
and the button then reads **Uninstall and delete data**. **Cancel** or Esc always just closes the
sheet. **Uninstall** quits Daytrace, removes the list and ends with a window
saying how it went and what, if anything, is left for you. It runs the copy of the script inside
the app, so it does not need the source folder.

From Terminal, one line undoes the install. It lists everything it found, asks once, and keeps
your data:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/uninstall.sh)"
```

Add `-- --dry-run` to the same line to read the list and change nothing. From a checkout,
`make uninstall` runs the same script (`UNINSTALL_ARGS=--dry-run` for the list).

Quit Claude Desktop first: while it is open it puts its old settings back, so the script leaves
that file alone and says to run it again once Claude Desktop is closed. Then it removes, in this
order, whatever of these it finds:

- the running menu bar app
- the `daytrace` server (or `worklens`, from an older build) in Claude Desktop's, Claude Code's and Codex's MCP settings, and only
  that one, with a copy of the old file kept beside it
- the Screen Recording, Accessibility and Automation answers macOS keeps for Daytrace
  (`tccutil reset`, no sudo)
- the Google Calendar token in your keychain
- the **Daytrace Dev** signing certificate, its key and its trust setting; macOS may ask for your
  password for the trust setting, and Cancel keeps the certificate
- `Daytrace.app` in `/Applications` or `~/Applications`, and its preferences and caches
- the `daytrace` and `worklens` commands on your `PATH`, when they point at a Daytrace.app
- the source in `~/Library/Application Support/Daytrace/src`, unless something in it is yours:
  changes, files git ignores or commits that are not on GitHub (never deleted here), or a `.env`
  or your data (deleted only with your data)

**Your data stays.** The database, the screenshots, `settings.json` and the `.env` with your
Gemini key stay in `~/Library/Application Support/Daytrace`, and the script ends by saying so.
To delete them as well, type `delete` when it asks, or run it with `-- --delete-data`; `--yes`
on its own never deletes them. A `DATA_DIR` outside that folder is never deleted; the script
names it instead.

What it leaves to you: reopening Claude Desktop, Claude Code and Codex, checking System
Settings → General → Login Items, removing Daytrace at
[myaccount.google.com/permissions](https://myaccount.google.com/permissions) if you connected
Calendar, and deleting your Gemini key if nothing else uses it. Running it again is safe.
