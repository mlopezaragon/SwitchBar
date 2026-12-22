# SwitchBar

[![CI](https://github.com/mlopezaragon/SwitchBar/actions/workflows/ci.yml/badge.svg)](https://github.com/mlopezaragon/SwitchBar/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/mlopezaragon/SwitchBar?include_prereleases)](https://github.com/mlopezaragon/SwitchBar/releases)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey)

Native macOS menu bar app that shows live usage for several Claude Code
accounts and switches the active account — with one click, or automatically
when a usage window fills up.

> **Unofficial project.** SwitchBar is independent and is not affiliated
> with, endorsed by, or supported by Anthropic. "Claude" and "Claude Code"
> are trademarks of Anthropic, PBC.

[switchbar.vercel.app](https://switchbar.vercel.app) · [Versión en español](README.es.md)

![SwitchBar panel showing four Claude Code accounts with their 5-hour, weekly and Fable usage](docs/panel.png)

## Features

- Usage bars per account: 5-hour window, weekly window, and the separate
  Fable weekly quota, each with its reset time.
- The real plan of each account: Max or Ultra (formerly Max 5x and Max 20x),
  Team or Enterprise. A verified Ultra account has no 5-hour limit: its
  5-hour bar disappears, its badge gets a seal, and SwitchBar sends a
  notification the moment Anthropic verifies it.
- Limit resets granted by Anthropic, per account, with their deadline.
- One-click switching of the active Claude Code account, with undo.
- Automatic switching with independent, configurable thresholds per window.
  The quota that expires first is spent first: accounts with a weekly limit
  (Max, Ultra and, since November 2026, Team) go in order of weekly reset,
  starting with a week that could not be spent before its reset, and
  SwitchBar goes back to the account whose week resets first as soon as its
  5-hour window has room again. An account that does not report its weekly
  limit (as Team accounts did until November 2026) only spends its 5-hour
  window, which refills without costing any week, so it goes before all of
  them. A verified Ultra account is only limited by its
  week, measured at its own weekly pace. It never picks an account at a
  threshold or at its personal cap to work on, and when no account has room
  it leaves active the one that recovers first, so Claude Code resumes as
  soon as possible. While Anthropic offers a free reset, an account that has
  not used it yet is spent before the night it is best used, and SwitchBar
  tells you when to use it. In autonomous mode (on by default) it keeps the right
  account active on its own, without waiting for a limit. The panel marks the
  next account.
- Usage pace (on by default): SwitchBar measures how fast each account is
  spent, switches before the threshold when the active account would run out
  within 20 minutes, avoids destinations that would last only minutes, and
  forecasts how long your quota lasts across all accounts, with a heads-up
  before it runs out. Comparing plans' paces estimates how much each plan
  really gives, which Anthropic does not publish.
- Shared accounts: set a personal cap (for example 70 %) so the app treats
  the account as exhausted early and leaves margin for the other person.
- Anthropic public status (status.claude.com) shown during incidents, so a
  server-side outage is never confused with a local problem.
- Pauses automatic switching for 15 minutes after you pick an account by
  hand with `/login` — your explicit choice wins. An account you pick by hand
  is kept for five hours, or until it reaches a limit sooner, and one you
  leave by hand goes after every other account with room (not after nearly
  exhausted ones) until the 5-hour window it had open resets (five hours at
  most).
- Usage & cost: Claude Code tokens (cache included) and what they would
  have cost on the API, per day, per model and per account, read from
  Claude Code's local transcripts and kept beyond its 30-day cleanup.
- Codex too, if it's on your Mac: its plan limits (weekly window, 5-hour
  window if your plan has one, credits) in the panel, and its tokens and
  OpenAI API-equivalent cost in the usage window. Read from what Codex
  records locally after each reply; SwitchBar doesn't use your Codex session
  or switch Codex accounts. Can be turned off in Settings.
- Subscriptions: when each account renews, how long you have to cancel
  without paying for the next period, and what you spend and save per
  month, so you can cancel accounts for a while (a trip, a quiet month) and
  bring them back. Anthropic doesn't report Claude's billing day, so it is
  estimated from when each subscription started until you confirm it; the
  ChatGPT date is exact if you turn on its check, which asks OpenAI with
  your Codex session. A notice 3 days before each renewal, and automatic
  switching stops counting on an account once you mark it cancelled and
  its paid period ends.
- Localized in 10 languages. No telemetry of any kind.

## Requirements

- macOS 14 (Sonoma) or later, Apple Silicon or Intel (universal binary).
- [Claude Code](https://code.claude.com) with one or more Claude
  subscription accounts (Pro, Max or Ultra).

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask mlopezaragon/tap/switchbar
```

Or manually: download `SwitchBar-<version>.dmg` from
[Releases](../../releases), verify its published SHA-256
(`shasum -a 256 SwitchBar-<version>.dmg`) and drag SwitchBar to
Applications.

The app is signed with a Developer ID and notarized by Apple, so it opens
without any Gatekeeper prompt. New versions install themselves through a
signed Sparkle appcast.

Then click "Add account", sign in once with the official
`claude auth login --claudeai` flow, and repeat per account. From then on,
switching never asks for a password or another login while the session
remains valid.

## How it works — read this before relying on it

SwitchBar talks to the same private endpoints that Claude Code itself uses
(the usage endpoint and the standard OAuth refresh flow, with Claude Code's
own public client id). **These endpoints are not a documented, stable public
API.** Anthropic may change or restrict them at any time. SwitchBar is
designed to fail safely when that happens — it keeps the last known data,
never corrupts your Claude Code session, and marks accounts that need a new
login — but no permanent compatibility can be promised.

Login itself always happens through the official Claude Code flow in your
terminal and browser; SwitchBar never sees your password and never performs
an OAuth authorization on its own.

## Security model

- Claude Code keeps its official session in its own Keychain entry and
  `~/.claude.json`. SwitchBar only replaces the `claudeAiOauth` and
  `oauthAccount` blocks when switching; MCP credentials and every other key
  are preserved. It also adds the moves between your saved accounts to
  Claude Code's `approvedAccountMoves`, so open sessions continue on the new
  account instead of stopping with "This session belongs to another
  account" (Claude Code 2.1.339 and later).
- Saved profiles live in a single private Keychain entry owned by
  SwitchBar; `profiles.json` holds only non-secret metadata (mode 0600).
- Keychain access goes through `/usr/bin/security` — the same mechanism
  Claude Code uses — and never widens an entry's ACL.
- The active account's credential lifecycle is owned by Claude Code:
  SwitchBar never rotates its token, so open terminals are never
  invalidated. Only inactive profiles are refreshed, and the rotated token
  is stored back in the private vault. An older terminal still on an
  inactive account is unaffected: Claude Code re-reads its Keychain entry
  before renewing and never presents a refresh token held only in memory.

## Privacy

SwitchBar sends network requests exclusively to:

- `api.anthropic.com` — read-only usage query per account.
- `platform.claude.com` — standard OAuth token refresh for inactive
  profiles.
- `status.claude.com` — public status page (no credentials attached).

Nothing else leaves your Mac. There is no telemetry, no analytics, no
crash reporting, and no third-party server. See [PRIVACY.md](PRIVACY.md).

## Build from source

```sh
make test      # run the test suite
make app       # build and sign SwitchBar.app (universal)
make install   # copy to /Applications
make dmg       # distribution DMG with SHA-256
```

Building requires a stable signing identity (Developer ID or a local
self-signed certificate); see `scripts/build-app.sh`. The Keychain ties the
private profile vault to the code signature, so an ad-hoc signature would
re-prompt for authorization after every rebuild.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Security issues: please follow
[SECURITY.md](SECURITY.md) instead of opening a public issue.

## License

[Apache 2.0](LICENSE). Copyright 2026 Manuel Lopera.
