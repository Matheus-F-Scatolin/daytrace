# Daytrace

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform: macOS 14+](https://img.shields.io/badge/Platform-macOS%2014%2B-lightgrey.svg)
![Status: personal project](https://img.shields.io/badge/Status-personal%20project-orange.svg)

**A menu-bar app that watches your own screen and shows you, as a timeline you can read, where
your day actually went.**

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/today.png">
    <img src="docs/media/hero.webp" width="760"
         alt="Daytrace's Today page: the day's bars rise and one opens up to say what you did there; then the Weeks page fills in and one of its blocks opens up.">
  </picture>
  <br>
  <sub>The built-in sample week. Invented days, not a real one.
  <a href="https://youtu.be/PJJjGA2aiMo">Watch the demo on YouTube</a></sub>
</p>

<p align="center">
  <img src="docs/media/today.png" width="760"
       alt="The Today page: a waterfall of the day's active time by app, ending in the day's total.">
</p>

<p align="center">
  <img src="docs/media/week.png" width="760"
       alt="The Weeks page: one column per day, each block of work colored by app, meetings in white.">
</p>

<sub>Today and Weeks on Monday, 5 October, the same day the loop plays.</sub>

## Install

<sub>A few minutes · up to 20 without Apple's tools</sub>

macOS 14 or later. The script installs Apple's developer tools if they are missing, which can
take up to 20 minutes; otherwise it takes a few minutes. Daytrace builds from source, so its
signature, and the permissions macOS ties to it, survive updates.

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Matheus-F-Scatolin/daytrace/main/scripts/bootstrap.sh)"
```

It opens on a sample week you can look around before connecting anything.

It names every step and asks once, then builds and installs Daytrace into
`~/Library/Application Support/Worklens/src`¹ and opens it. Safe to re-run. Leave that folder
where it is, or the app can no longer update itself.

To remove it, open Settings → Advanced → **Uninstall Daytrace…**: it shows what goes before
anything is removed and keeps your data unless you say so. The same line with `uninstall.sh` in
place of `bootstrap.sh` does it from Terminal ([Uninstall](docs/user/setup.md#uninstall)).

Or paste this into [Claude Code](https://claude.com/claude-code). It shows you the plan, the
dialogs you will answer and how long it takes in one message, waits for your yes, and never signs
you in or asks for a key:

```text
Set up Daytrace on this Mac: https://github.com/Matheus-F-Scatolin/daytrace
Follow the "If someone asks you to install Daytrace" section of its CLAUDE.md.
```

Or from a checkout of your own ([docs/user/setup.md](docs/user/setup.md)):

```bash
git clone https://github.com/Matheus-F-Scatolin/daytrace.git
cd daytrace
make setup
```

<sub>¹ Daytrace was called Worklens until December 2026; its data folder keeps that name,
`worklens` still runs the `daytrace` command, and an update replaces an installed `Worklens.app`
with `Daytrace.app`.</sub>

## First run

Daytrace opens on a welcome window and captures nothing until you finish it; its last page offers
a tour of the sample week. Allow Screen Recording when macOS asks, then connect one way to
summarize screenshots. Any one is enough:

- **Your Claude plan.** Run `claude auth login` in Terminal, then press **Connect**.
- **Your ChatGPT plan.** Run `codex login` in Terminal, then press **Connect**.
- **A Gemini API key** from <https://aistudio.google.com/apikey>, pasted in. Use a
  billing-enabled project: on Google's free tier your prompts and images may be used to train
  their models.

You sign in yourself; Daytrace never reads those credentials
([Summaries](docs/user/setup.md#summaries)).

## Cost

Daytrace never bills you. With a Claude or ChatGPT plan there is nothing per screenshot: the
summaries count against your plan's usage limits. With a Gemini key it is about $0.10 a day,
roughly $2 a month at the defaults, paid to Google, with a hard daily cap
([docs/user/cost.md](docs/user/cost.md)).

## Privacy

Everything stays in one folder on your Mac, apart from what the service you connect
(Anthropic, OpenAI or Google) needs to summarize a screenshot, and the update check or
integrations you turn on. No analytics, no account, no server.
[PRIVACY.md](PRIVACY.md) lists every host the code can reach and how to delete anything.

## Docs

- [docs/user/index.md](docs/user/index.md): every page for someone running Daytrace
- [CONTRIBUTING.md](CONTRIBUTING.md): toolchain, make targets and conventions
- [SECURITY.md](SECURITY.md): how to report something privately

## License

MIT, see [LICENSE](LICENSE). Copyright © 2026 Matheus F. Scatolin.
