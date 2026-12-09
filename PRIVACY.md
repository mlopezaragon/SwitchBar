# Privacy

SwitchBar runs entirely on your Mac. This document describes exactly what
it reads, what it stores, and what it sends.

## What it reads

- `~/.claude.json` — only the `oauthAccount` block (account id, e-mail,
  display name), to know which account is active in Claude Code, and the
  `approvedAccountMoves` list, where SwitchBar adds the moves between your
  saved accounts (account and organization ids only) so open Claude Code
  sessions are not stopped by a switch.
- The "Claude Code-credentials" Keychain entry — only when you switch or
  capture an account, through `/usr/bin/security`.
- Claude Code's transcripts in `~/.claude/projects` — only the usage fields
  of each model response (model, token counts, time, session) and the
  account id Claude Code records for each session. Conversation content is
  never stored or sent.
- If Codex is installed (and "Show Codex" is on): Codex's transcripts in
  `~/.codex/sessions` and `~/.codex/archived_sessions` (or under
  `CODEX_HOME`) — only the usage events (token counts, plan limits, credit
  balance, time), the model of each turn and the ChatGPT account id of each
  thread — and the public claims of the `id_token` in `~/.codex/auth.json`
  (e-mail, account id, plan), to label the Codex card. Codex's access and
  refresh tokens are never used, stored or sent, and SwitchBar never
  contacts OpenAI.

## What it stores, locally only

- One private Keychain entry with the OAuth tokens of the accounts you
  saved. Access is tied to the app's code signature.
- `~/Library/Application Support/ClaudeSwitch/profiles.json` — non-secret
  metadata (e-mail, account id, preferences), file mode 0600. The folder
  keeps the project's historical name so upgrades keep existing data.
- `usage-cache.json` and `usage-history.json` in the same folder, file mode
  0600 — the last usage reading of each account and a week of past readings
  (percentages and reset times only), used to show the panel at launch and
  to measure how fast each account is spent. Nothing leaves your Mac.
- `token-usage.json` and `token-usage-keys.bin` in the same folder, file
  mode 0600 — daily token totals per account and model, how far each
  transcript has been read, and hashes of recent response ids (to avoid
  counting a response twice). No conversation content.
- `codex-usage.json` and `codex-usage-keys.bin` in the same folder, file
  mode 0600 — the same for Codex, plus the current model and last token
  total of each recent Codex thread.
- App preferences (thresholds, polling interval) in standard macOS user
  defaults.

## What it sends, and to whom

| Destination | Purpose | Credentials |
|---|---|---|
| `api.anthropic.com` | Read-only usage query | The account's own OAuth token |
| `platform.claude.com` | Standard OAuth token refresh for inactive profiles | The account's own refresh token |
| `status.claude.com` | Public service status | None |

There is no telemetry, no analytics, no crash reporting, and no server of
ours. SwitchBar never transmits your tokens, e-mail, or usage data to any
third party.

## What it never does

- It never sees or asks for your Claude password: login always happens in
  the official Claude Code flow.
- It never widens Keychain ACLs or exports secrets.
- It never phones home.
