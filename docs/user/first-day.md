# Your first day with Daytrace

What actually happens, in the order it happens. Nothing here needs watching: the interesting part
is the day itself, which fills in on its own while you work.

## Minute 0 — the welcome window

`make setup` finishes by launching the app: a small lens ring appears in the menu bar, and on a
first launch a welcome window opens in front of it. Daytrace shows up in the Dock and in ⌘-Tab while one of its
windows is open, and lives only in the menu bar once you close the last one. Clicking the ring opens the menu,
whose first line says what Daytrace is doing.

Find the ring now, while the menu bar is the only thing you are looking at. macOS stops drawing
status items when the bar is full, and on a laptop with a notch the items that do not fit simply
disappear — so hold ⌘ and drag the ring along the menu bar to somewhere you will find it again,
to the left of the crowd. If it does go missing, press ⌥⇧W or open Daytrace again — either
brings its window to the front — and
[troubleshooting.md](troubleshooting.md#i-cannot-find-the-menu-bar-icon) has the other two ways
back in.

The window is five pages in the order they happen: welcome, Screen Recording, how Daytrace
summarizes, your calendar (optional), and where your days show up. The first page draws a small sample week, says what
Daytrace records and where it stays, and has a **Light**, **Dark** and **System** control (System
follows your Mac). A new install starts in Light, and a pick applies at once; Settings → General →
**Appearance** changes it any time. The last page offers [the tour](#the-tour): **Show me around**
closes the window and opens Daytrace over a week of made-up days, and **Skip tour** only closes
it. The tour is not one of the things setup counts, so the menu's count below stays the same
three steps. Daytrace does not start capturing on its own: nothing is recorded until you press
one of those two buttons on the last page, and the rest of this page is what happens after you
do.

While the window is unfinished the menu carries **Finish setting up Daytrace (2 of 3)**, which
re-opens it; afterwards, Settings → General → Getting started → **Show welcome again** does. The three are Screen
Recording, a way to summarize and finishing the window. An install that was already running
before this version was never shown the window and kept capturing as it was.

The third page, **How Daytrace summarizes**, has three tiles: **Claude** (your Claude plan
through Claude Code), **ChatGPT** (your ChatGPT plan through Codex) and **Gemini** (Google bills
you per screenshot, about $3 a month). A plan already signed in on this Mac is ringed, and the
footer's **Use my Claude plan** connects it and moves on in one press. A plan not signed in shows
its sign-in command and **Copy and open Terminal**: you sign in there yourself, and when you come
back to the window, the plan whose command you copied connects by itself and starts getting your
screenshots. Gemini opens straight to its key field. Any one
connected is enough; [setup.md](setup.md#summaries) compares them. If you skip the page, the menu
says **Pick how Daytrace summarizes to get started** once setup is finished, and
Settings → Connections → **Summaries** has the same three.

## Minute 1 — granting Screen Recording

Daytrace never asks for Screen Recording on its own. The welcome window's second page has one
button for it, **Allow Screen Recording**, and it walks you through: macOS shows its own dialog
and System Settings opens (the menu and Settings → Capture → Access have **Ask macOS for Screen
Recording…** too). Asking is also what puts Daytrace *into* the System Settings list — macOS
lists an app there once it has requested the permission, not before. While you are there the
button reads **Waiting for you in System Settings…**.

The grant reaches a copy of Daytrace that starts afterwards, so when you come back to Daytrace
the button counts down, **Relaunching in 3…**, and Daytrace relaunches itself; press it to go at
once, or **I haven't turned it on yet** to go back to waiting, with
**Open System Settings** beside the line that says what to do. The welcome window comes back to the
page you were on: with the grant, the button has become **Screen Recording is on.** beside a
check that draws itself, and **Continue** lights up; if the answer did not take, one line at the
top says *Screen Recording is still off.* and the button starts over. **Trouble?** under the button has **Open System Settings** and **Check again**.
Anything you had already typed, a key included, is still there. Settings → General → Getting started →
**Show welcome again** is the other way in, and that one starts from the first page.

Daytrace never asks for Notifications on its own here. The last page has one switch, **Tell me
when my first summary arrives**, off by default: turning it on is you asking, so macOS shows its
Notifications dialog right then, and you answer it. With **Allow** the line under the switch says
you get one notification when it arrives; with **Don't Allow**, or a no you gave before, the switch
goes back off and **Open System Settings** under it opens System Settings → Notifications. Where
notifications are already allowed the switch is simply on, and turning it off keeps that one
notification from being posted. Otherwise Daytrace offers notifications the first time one would
be worth reading — the first time Screen Recording goes, say — and Settings → Capture → Access has
**Ask macOS for notifications…** if you would rather answer now.

Once you have reached the last page and pressed **Show me around** or **Skip tour**, the menu's top two lines start saying
so:

```
Capturing · every 60 s
2h 05m active · 45m in meetings · $0.02 of $1.50
```

Those two lines are the whole status. The first says what Daytrace is doing and how often; the
second is today so far — time on screen, time in meetings, and today's spend against
`DAILY_BUDGET_USD`. Settings → General's status line says what, if anything, needs you.
[glossary.md](glossary.md) defines each of those words.

Two optional things are worth doing now: **Ask macOS for <browser>…** in Settings → Capture →
Access, so the timeline
can say *which* page rather than "Chrome", and Settings → General → **Shortcuts**, where the two
shortcuts live. **Pause or resume** is `⌥⇧P` and **Open Daytrace** is `⌥⇧W` out of
the box — both shown with the letters your own keyboard layout puts on those keys, both work from
any app, and either can be re-recorded. A combination another app already owns is said so in its
own row rather than failing quietly. Nothing is captured while paused, and Daytrace comes back
from a restart or an update *still paused*.

### The sample week, until your first summary arrives

Until Daytrace has summarized a screenshot of yours, the Daytrace window opens on a **sample
week**: all of last week (five full workdays and a light weekend) and this week up to today,
all invented, drawn by the same Today and Weeks pages your own days use. A **Sample** pill sits
beside the date, and a ribbon across the top says "You are looking at a sample week." Its second
line says what happens next: "Waiting for your first summary. It shows up in about a minute."
beside a breathing dot, or the one thing in the way (Screen Recording, a way to summarize, a
pause, capture stopped, the day's budget). While a welcome step is still off, the ribbon also
has **Continue setting up**, which opens the welcome window on that step. **Leave sample week**
goes back to your own days, and the sample does not come back on its own after that.

**Show me around** runs the tour over the sample and leaves it up when the tour ends, so you can
look around for as long as you like. **Skip tour** goes straight to your own Today instead,
which waits for your first summary: "Waiting for your first summary" with a breathing dot,
whether Screen Recording and a way to summarize are on, and **Look at the sample week again**.
Settings → General → Getting started → **Show sample week** brings it back too.

The sample lives in its own file under `sample-week/` in the data directory, and nothing but
that window reads it: Claude over MCP, the `daytrace` commands, search, spend, retention, deletes
and exports only ever see your own ledger. The first screenshot of a new install is sent to be
summarized as soon as it is taken, rather than waiting for the usual batch, so the first summary
lands about a minute after you finish the welcome window. What happens then depends on what is
on screen:

- **You are reading the sample** (or the tour is running over it). It stays where it is. The
  ribbon turns green, says "Your first summary is in." with that summary quoted, and offers
  **Show my day** (or **Stay here**, which keeps the offer as one button).
- **Your own Today is open, waiting.** The waiting line gives way to your first bar rising, and
  "Your day has started." shows above it.
- **The window is closed, or the sample is open behind another app.** The sample is put away, so
  the next time you open the window it is on your own Today.

Unless your own Today was in front of you, one notification also says "Your day has started."
and quotes that first summary (only if notifications are on, and not if you turned **Tell me when
my first summary arrives** off on the last page; nothing else reminds you). Clicking it opens the
Today page.

That happens once ever. Settings → General → Getting started → **Show sample week** opens the
sample again
whenever you want to look around; it is rebuilt for today each time and stays until you leave it.

## During the day — states you may see

The menu is one line of status, one tally, and at most one row asking to be fixed:

- **Capturing.** The two lines above, and nothing else. This is the normal state.
- **Paused.** You pressed the shortcut or the menu item. A banner said so, and Daytrace reminds
  you every `PAUSE_REMINDER_HOURS` (4) that it is still paused, and the menu's first row becomes
  **Resume**. A pause with an end draws its own icon and counts down —
  `Paused · 12 minutes left` — so a pause that comes back by itself never looks like one that
  stays off until you say otherwise. While paused, **Pause for longer** offers only the choices
  that end later than the pause you are in.
- **Working.** A thin arc joins whatever the icon was already showing while anything you set
  going — a sync, a reload, a deletion — is still running, and leaves when it finishes. It is a
  treatment over the state, not a state of its own: a paused Daytrace that is syncing still reads
  as paused. Nothing in the menu bar animates.
- **Needs attention.** A single row such as "Screen Recording is off — Fix…", which does the fix
  when you click it. macOS re-asks for Screen Recording roughly monthly and capture stops
  *silently* if you miss it, so Daytrace notices within a tick, posts one notification, and
  retries every five minutes until it is capturing again. A configuration or data-folder fault
  takes the same slot as a submenu, with the two or three answers that fault has.
- **Over budget.** The status line says `Budget reached — screenshots on hold`. Screenshots are
  still being taken, they are just not being described until the budget is raised
  ([cost.md](cost.md#the-hard-stop)).

**Open Daytrace** (⌘O in the menu, or `⌥⇧W` from any app, or a click on the Dock tile while it is
there) opens the window where you read your days. It has two pages, one icon each down its left
edge. **Today** is the day so far as one chart: the time each app had on screen, the time in
meetings, and what that adds up to. **Weeks** is the week as a grid of what you worked on, half
an hour at a time. ← and → (or ⌘← and ⌘→) step to the day or the week before and after, and so does
a two-finger swipe sideways. Click the date to pick from a month, or press ⌘F to find a moment by a word. Nothing in this window
calls a model, and an open page keeps itself up to date about once a minute.

## The tour

The tour is five cards over the Daytrace window, each beside the one thing it explains, with the
rest of the window dimmed: the day's chart on Today with one app bar opened up beside it, the
**Weeks** button on the left (a calendar), the Weeks page, asking Claude about your day, and the
ring in the menu bar, where pause and delete live (the pause shortcut you actually have is drawn
as key caps). The tour never changes page for you: the second card cuts out the
**Weeks** button, draws a terracotta ring round it that pulses until you click it (it stays still
under Reduce Motion), and goes on by itself once your week shows (if the
button cannot be found, the card has **Next** instead). Early in the week the Weeks card shows
last week, so it always lands on a week with at least four whole days. The last card hangs under
the ring itself;
if macOS is not drawing the ring (the notch, or a full menu bar), it says how to get back in
instead and links
[troubleshooting.md](troubleshooting.md#i-cannot-find-the-menu-bar-icon).

→ or Return goes on, ← goes back, and **Skip** or Esc ends it; VoiceOver reads each card as it
arrives. Settings → General → Getting started →
**Take the tour** runs it whenever you like. Daytrace
remembers that you finished it (or closed its window part-way), and never starts it on its own.

## Tomorrow — a whole day behind you

Today and Weeks draw yesterday as a chart and a grid, and the MCP `timeline` tool hands it to
Claude as plain Markdown. From there on nothing needs doing. If you want to ask about
a specific day, that happens in Claude Desktop over `daytrace mcp`
([claude-desktop.md](claude-desktop.md)).
