# Changelog

## 1.10.1 — 2026-12-27

- An account can no longer show the limits of another one. Claude Code could
  renew the session of one account while `~/.claude.json` named a different
  one, and SwitchBar saved that session under the wrong account: an Ultra
  account then showed the 5-hour window, the percentages and the reset dates
  of a Team account. Now:
  - A renewed session is saved only in the account it belongs to. SwitchBar
    asks Anthropic who owns it, and falls back on the account that recent
    versions of Claude Code note next to the token.
  - Every saved session is checked once per launch and every 12 hours, before
    its usage is read. One that belongs to another account goes back to it,
    its readings are discarded, and SwitchBar asks you to reconnect the
    account that was left without a session.
- The time left until a reset keeps counting down. It stayed at whatever it
  was when the percentage last changed, so two limits that reset at the same
  moment could show 23 hours and 5 days. The same goes for "updated … ago"
  and the days left until a renewal.
- Once a reset time has passed, the limit shows 0% and when it was reset,
  instead of the old percentage, also for an account that cannot be read.
- The plan of an account you are not using is updated too, for example after
  moving from Max to Ultra.
- An Ultra account no longer shows a 5-hour limit before its first reading,
  nor your 5-hour cap in the shared account summary.

## 1.10.0 — 2026-12-22

- Automatic switching now counts on Anthropic's free holiday reset
  (one per paid account, to be used by December 24, 2026 at 11:59 PM PT):
  - An account that still has it is spent before that night, because the
    reset gives back what was used and nothing else; an account that has
    already used it keeps its own weekly reset. Until now only the weekly
    reset counted, so an account with its reset already used could be spent
    before others whose quota was lost sooner.
  - SwitchBar sees in its own usage history which accounts have used it (the
    week drops back to zero on the same reset date). You can correct it with
    a switch in the main window, also for an account whose plan looks newer
    than the offer. Anthropic only shows these resets in Claude Code and on
    claude.ai, and SwitchBar does not pose as either.
  - Each card says what to do with it: spend the week first, use it now, or
    save it because the week is about to reset on its own. A notice arrives
    when an account runs out of week with its reset unused, on the last
    morning with the ones to use that night, that same night, and again
    90 minutes before it expires. SwitchBar never uses it for you.
  - An exhausted account with its reset unused is read every 10 minutes
    instead of every hour, so it is back in the rotation soon after you
    use it.
- The measured pace takes the double usage promotion into account
  (December 21 to January 3): what was measured before it counts half while
  it lasts, and double when it ends.
- Accounts no longer take turns every ten minutes:
  - Whether a week can still be spent before it resets is judged by the
    account's usual pace. The pace of the last half hour depends on which
    account is active, so a Team and an Ultra account each saw the other in
    danger. The active one is kept until its 5-hour window is spent, or
    until there is clearly time to spare.
  - An account that had to be left because of its pace does not get its turn
    back until its 5-hour window resets: it only lasted a few minutes.
- Local API for other apps on this Mac, such as Cetro: a Unix socket at
  `~/Library/Application Support/ClaudeSwitch/api.sock` (mode 0600, inside
  the 0700 folder) that only answers processes of the same user. It shows
  the accounts with their limits, the forecast and the token usage. Cetro,
  signed by its developer team, can also switch, undo and turn automatic
  switching on or off, through the same paths and checks as the panel
  buttons; any other program gets `forbidden`. It never sends tokens,
  credentials or e-mail addresses, and makes no network requests.
- Local API: Cetro can also change your share of a shared account (your
  5-hour and weekly caps, or stop sharing it), with the same rules as the
  panel sliders and the same locked write, and SwitchBar applies it at
  once. The state shows each shared account's caps, as the panel does.
- Usage and cost: prices for Claude Opus 5.6 and Sonnet 5.6. Their tokens
  were recorded but counted as $0, so the days spent on them showed almost no
  cost. Past days are corrected too.

## 1.9.0 — 2026-12-14

- Subscriptions: when each account renews, so you can decide which to keep
  and which to cancel for a while (a trip, a quiet month) and bring back
  later. A new Subscriptions window (from the panel and the main window)
  lists every Claude and ChatGPT subscription by its next renewal, with:
  - the renewal date and time, and how many days are left;
  - the last moment to cancel without paying for the next period (24 hours
    before the renewal, as Anthropic asks);
  - the price, with claude.com/pricing list prices filled in (Pro $20,
    Max $100, Ultra $200, monthly, before tax) and editable, and above
    them what you spend per month and what the cancelled ones save;
  - a "Renews" switch per account to note that you cancelled it on the
    website (SwitchBar never cancels anything). From the day the paid
    period ends, automatic switching stops counting on that account.
- Every account card in the panel shows its next renewal, in orange when it
  is 3 days away or less, and a notice arrives 3 days before each renewal
  (can be turned off).
- Claude: Anthropic doesn't report the billing day, so SwitchBar estimates
  it from when the subscription started (`subscription_created_at`, read
  with the account's own token every 12 hours together with the usage
  query) and marks it with ≈. An upgrade restarts the cycle that day, so
  the date can be corrected with the one shown in claude.ai › Settings ›
  Billing; the correction is kept until the subscription changes. Team
  seats share one row per organization, with a switch per seat.
- ChatGPT (Codex): the exact renewal date comes from OpenAI if you turn on
  "Check the ChatGPT renewal" (off by default). It asks OpenAI every
  6 hours with the session Codex is signed in with on this Mac; it is
  SwitchBar's only request to OpenAI, and the session is never stored,
  renewed or sent anywhere else. See PRIVACY.md.

## 1.8.3 — 2026-12-12

- Every model Codex offers now has a price in the usage window, so none
  is left out of the cost:
  - GPT-5.6 Sol, GPT-5.6 Terra and GPT-5.6 Luna, at their Standard API
    prices (developers.openai.com, December 12, 2026), with the
    over-272K-token long-context rates.
  - Codex Auto Review (`codex-auto-review`), the reviewer subagent that
    decides whether an action may go ahead without asking you
    (`approvals_reviewer = "auto_review"`). OpenAI publishes neither its
    price nor the model it is based on, so its cost is an estimate: it is
    priced as GPT-5.6 Luna, the model it matches in everything Codex says
    about it (GPT-5 generation, context window, fast mode and reasoning
    levels).
- Codex Auto Review is named as such in the usage window instead of
  `codex-auto-review`.

## 1.8.2 — 2026-12-12

- GPT-6.3 Astra in the usage window. Codex replies made with GPT-6.3 Astra
  were recorded, but the model had no price, so they counted as $0: they
  were missing from the cost chart (the default view) and sat at the bottom
  of the model table. GPT-6.3 Astra now has its Standard API price
  (developers.openai.com, December 12, 2026: $8 input, $0.40 cached input,
  $40 output per million tokens, with the over-272K-token long-context
  rates), the same as GPT-6.2 Astra. Usage already recorded is priced
  at once; nothing is read again.

## 1.8.1 — 2026-12-09

- Switching accounts no longer stops your open Claude Code sessions. Since
  Claude Code 2.1.339, every terminal whose session began on another
  account stops with "This session belongs to another account", sends
  nothing until you answer, and its running subagents end with an error;
  an automatic switch did that in every terminal at once. Its "Continue,
  and don't ask again" option approves a single move, in one direction.
  SwitchBar now approves every move between the accounts you saved (and
  each team organization of the same person) in Claude Code's
  `approvedAccountMoves`, at launch, when an account is added and in the
  same write as each switch, so sessions continue on the new account as
  they did before 2.1.339. Moves you approved yourself are kept; accounts
  saved before 1.0.4 without an organization are left out, because Claude
  Code names every account with its organization. Nothing is written when
  all moves are already approved.

## 1.8.0 — 2026-12-07

- Codex in SwitchBar. If Codex (the CLI or the desktop app) is on this Mac,
  the panel shows a Codex card with its plan limits: the weekly window, the
  5-hour window when the plan has one, the plan, the credit balance and a
  "limit reached" badge. They come from the `token_count` events Codex
  writes to its transcripts after each reply (the end of the most recent
  file is read once a minute and whenever the panel opens), so they are as
  fresh as the last use of Codex on this Mac. A window whose reset time has
  passed shows 0 %. The card names the ChatGPT account (from the public
  claims of `~/.codex/auth.json`'s `id_token`) only if the limits came from
  that account. SwitchBar never uses Codex's tokens, never contacts OpenAI
  and doesn't switch Codex accounts; Codex takes no part in automatic
  switching.
- The usage window adds Codex: its tokens per day, model and account and
  their cost at OpenAI's Standard API prices (developers.openai.com, December
  2026: GPT-6.2 Astra, GPT-6 Astra, GPT-6.x Sol, GPT-6.1 Terra, GPT-6 Luna
  and GPT-5.3 Codex, with the over-272K-token long-context rates). Each
  response is counted from its `last_token_usage`, with cached input priced
  apart; repeated events (same thread total, which Codex writes again when a
  thread is resumed, even on a later day) and archived threads are not
  counted twice. Codex has its own record (`codex-usage.json`); a first read
  of 2.4 GB of transcripts takes about 4 s. Verified against an independent
  sum of the same transcripts: identical tokens, responses and cost.
- New "Show Codex" setting (on by default, shown only when Codex is
  installed) to hide the card and leave Codex out of the usage window.

## 1.7.1 — 2026-12-04

- SwitchBar no longer treats the Claude desktop app's account as the active
  one. The desktop app starts its own Claude Code with its account's token in
  an environment variable; that process writes its account into
  `~/.claude.json`, which it shares with the terminals, but leaves the
  Keychain alone, so the terminals keep spending the account whose
  credentials are in the Keychain. SwitchBar took that write for a `/login`:
  it showed the desktop account as active (here a shared Ultra already past
  its personal cap), paused automatic switching for 15 minutes and set the
  real account aside as left by hand. Now, when `~/.claude.json` names a
  saved account other than the one owning the Keychain credentials (matched
  by refresh-token fingerprint), SwitchBar writes the Keychain's account
  back, without pausing or marking anything. A real `/login` leaves a new
  refresh token that matches no saved account and is still respected.
- The 15-minute pause after a manual login no longer holds an account that
  has reached a threshold or its personal cap, the same as choosing it in
  the panel.

## 1.7.0 — 2026-11-16

- New "Usage & cost" window (from the menu bar panel or the detail window):
  Claude Code tokens and their API-equivalent cost across every saved
  account, for today, 7 days, 30 days or all time. It shows cost, tokens
  (input, output, cache write and cache read), cache share and responses; a
  daily chart stacked by model with hover details; and tables by model, by
  account and day by day. Any account can be picked to see only its usage.
- The data comes from Claude Code's own transcripts on this Mac
  (`~/.claude/projects`), read incrementally: the first pass reads them all
  in the background (about a minute for 30 GB), later passes only what was
  appended. Each response is counted once, even though Claude Code writes it
  once per content block and copies it into forked subagents and resumed
  sessions. Costs match Claude Code's own per-session figures.
- The account comes from the `session-owner` line Claude Code writes since
  2.1.310; earlier usage is shown as "No account recorded".
- Daily totals are kept in `token-usage.json`, so the history survives
  Claude Code deleting its transcripts after 30 days. Nothing is sent
  anywhere.
- The menu bar panel shows today's tokens and cost.

## 1.6.3 — 2026-11-12

- When every remaining account is a last resort, SwitchBar now picks the one
  that would take longest to reach its threshold at the measured pace,
  instead of the one whose week resets first. A last-resort account's quota
  is only crumbs, and from it the pace trigger has nowhere better to go, so
  it stays active until its threshold. With 99 % thresholds, an account 2
  points short of its weekly limit (about 9 minutes) went before one with
  22 points left in its 5-hour window (about 22 minutes).

## 1.6.2 — 2026-11-12

- An account that would be left again right away (under 5 points from a
  threshold, or under 5 minutes of service at the measured pace) no longer
  goes before an account you left by hand that still has room. Switching to
  it only meant switching again within minutes, to end up on the account
  left by hand anyway. With 99 % thresholds, an account 2 points short of
  its weekly limit showed as the next one instead of another with half its
  5-hour window free. Accounts left by hand still go after every other
  account with room.

## 1.6.1 — 2026-11-08

- The personal cap of a shared account can now go up to 95 % (it stopped at
  90 %), for when the other person only needs a small margin.

## 1.6.0 — 2026-11-04

- Team accounts report their weekly limit again (since 2026-11-02), so
  automatic switching now spends first the quota that expires first,
  whatever the plan. Accounts with a weekly limit go in order of weekly
  reset, starting with those whose week could not be spent before it resets
  at the measured pace. A Team account no longer goes before a Max or Ultra
  account just for being Team: that order is kept only for accounts that do
  not report their weekly limit, which only spend a 5-hour window that
  refills without costing any week. Autonomous mode goes back to the account
  whose week resets first as soon as its 5-hour window has room again.
- Among accounts with a weekly limit, only the weekly reset orders them: an
  open 5-hour window no longer moves an account ahead, since whatever it
  does not spend can be spent in the next window while the week lasts.
  Before, the account opened last went first: working at about 15 points an
  hour every open window looked about to be lost, and a Team account whose
  week reset in 38 hours went before one that lost its week in 14. The reset
  also comes before how long a destination would last, so under heavy load a
  verified Ultra account no longer jumps ahead of a Team account whose week
  resets first.
- An account you pick by hand is now kept for five hours, or until it reaches
  a limit sooner, instead of until it reaches a limit. Under a light load the
  chosen account might never reach one, and another account lost its week in
  the meantime. A choice saved by an earlier version no longer holds
  autonomous mode back.
- An account you leave by hand now goes to the back of the line only until
  the 5-hour window it had open resets, or for five hours if none was open,
  instead of until its weekly reset. Since Team accounts report their week,
  those marks kept almost every account out of autonomous mode for days,
  including the one whose week was about to reset. Marks saved by earlier
  versions are discarded once.

## 1.5.2 — 2026-10-30

- Automatic switching no longer bounces between two accounts. Open Claude
  Code sessions keep their account after a switch, so two Team accounts
  being spent at once each looked about to run out while active, and the
  pace trigger kept swapping one for the other on every poll. A switch by
  pace, with the active account still under its threshold, now only goes
  to an account that would not be left again right away (at least 5 points
  of room and 5 minutes of service at the measured pace); otherwise
  SwitchBar stays on the active account until its threshold, which still
  switches as before, even to a last-resort account. A switch by pace also
  no longer happens within 5 minutes of another automatic switch, and no
  longer parks Claude Code on an exhausted account while the active one
  still has room.
- A standby account that its open sessions keep spending is now judged by
  the pace measured on it, not by its usual pace, so the account just left
  no longer looks like a good destination.

## 1.5.1 — 2026-10-30

- Team accounts always go first. An account with no visible weekly limit
  only spends its 5-hour window, which refills without costing any week, so
  Max and Ultra accounts are now used only when no Team account has room,
  and autonomous mode switches back to a Team account as soon as one has
  room in its 5-hour window again (at least 15 points, and lasting at least
  8 minutes at the measured pace). A Max or Ultra week that could not be
  spent before its reset no longer goes before a Team account; it now only
  goes first among accounts with a weekly limit. Under a load so heavy that
  a fresh Team window would be left within minutes, a verified Ultra, which
  has no 5-hour window, stays active.
- Among Team accounts, a window that is not open yet goes before an open one
  that can still wait: its 5 hours only start counting when it is used, so
  every minute it waits delays its next refill. An open window goes first
  only when, at the measured pace and assuming you work half the remaining
  time, its room could not be spent before its reset (without a measured
  pace, when it resets within the hour). Autonomous mode now opens a Team
  window as soon as it is available, even from another Team whose open
  window can wait, goes back to an open window before its room is lost, and
  no longer moves between two open windows that can both still be spent.
- A standby account whose window reset since it was last read is read in
  the next free request slot instead of after its regular interval (up to
  10 minutes), so the switch back to a Team account happens about a minute
  after its 5-hour window resets. It is read once, within the request
  budget, and not while another quota keeps it exhausted.

## 1.5.0 — 2026-10-30

- Anthropic renamed its Max plans on 2026-10-30: Max 5x is now Max and
  Max 20x is now Ultra. The server still calls both `claude_max`, so
  SwitchBar tells them apart by the organization's rate-limit tier
  (`default_claude_max_20x` is Ultra) and shows the real name on every
  badge, in notifications and in the pace per plan. A type or tier that
  already says `ultra` is accepted too. Accounts added from SwitchBar now
  keep that tier from the profile endpoint.
- Verified Ultra accounts have no 5-hour limit. Like claude.ai, which hides
  the "Current session" bar for them, SwitchBar detects it from the usage
  endpoint: weekly limits are reported and the 5-hour one is not (an
  unopened window still arrives at 0 %). The 5-hour bar and ring disappear,
  the Ultra badge gets a seal with an explanation, the personal 5-hour cap
  of a shared account is hidden but kept, and the menu bar icon shows the
  week of such an account. A notification says when Anthropic verifies an
  account; the change is also logged.
- Automatic switching measures a verified Ultra by its week: how long it
  lasts, whether its week could be spent before the reset, and how long it
  would stay active before the weekly threshold use its weekly pace, with no
  5-hour window capping how fast a week can be spent. That pace is measured
  from the weekly readings and, until there are enough, derived from the
  5-hour pace measured before verification. Ultra keeps its place as a
  reserve after Team windows, and is never chosen to wait for a 5-hour
  recovery it does not have. The coverage forecast spends only its week.

## 1.4.1 — 2026-10-26

- Automatic switches no longer wait for the destination's turn in the
  polling rotation. SwitchBar re-reads the destination before switching,
  but the poller had just used the request slot (requests are 30 seconds
  apart), so that read was dropped and the switch was put off until the
  destination's next scheduled read: minutes with nine accounts, enough for
  a Team window to go from the threshold to 100 %. Every automatic switch in
  the log happened in the same second the destination was polled. It now
  waits for the slot, at most 30 seconds.
- The usage pace is measured after two minutes when at least 10 points were
  spent, instead of always waiting eight: a Team window used by several
  sessions is gone in about ten minutes.
- The first reading of a freshly opened 5-hour window counts toward the
  pace. The server rounds its reset time down to ten minutes, which placed
  the window's opening before the previous reading, and the reading was
  discarded.
- Destinations are ranked by how long they would stay active before the
  threshold or the pace switch moves on, not by how long they would take to
  reach 100 %. Only a destination it would leave within 5 minutes is a last
  resort; a short-lived one keeps its group, so under heavy load a fresh
  Team still goes before a Max. Autonomous mode moves to accounts that stay
  active for at least 8 minutes.

## 1.4.0 — 2026-10-26

- Accounts with no visible weekly limit (Team, which only reports Fable)
  are spent before accounts with a weekly limit (Max). Their 5-hour window
  refills five hours after it opens without costing any weekly quota, so
  Max weeks are kept for when Team windows run out. Team accounts no longer
  compete through their Fable reset, which says nothing about what limits
  them.
- A week is still never wasted: when, at the measured pace and assuming you
  work half the remaining time, an account could not spend what is left of
  its week before the reset, that week goes first. Each 5-hour window caps
  how fast a week can be spent, so working faster does not change this.
  Without a measured weekly cost, only the last day before a reset counts.
- Order when switching: quota that would be lost (an open Team window with
  room, or a week at risk), then Team accounts with their window unopened,
  then the rest of the weekly accounts by weekly reset. Autonomous mode
  moves early whenever another account with at least 15 points of room
  comes earlier in that order, or within the same group expires at least
  30 minutes sooner.
- When the active account has to switch and no account has room left,
  SwitchBar leaves active the account that recovers first (the 5-hour window
  that resets soonest), at least 15 minutes earlier than the current one.
  Claude Code moves to the active account when its own runs out and waits
  there, so it resumes as soon as possible. Only accounts blocked by their
  5-hour window qualify, never one with a personal cap or one you left by
  hand, so no week or shared quota is spent waiting.
- With "Use your usage pace", a destination is a last resort under 30
  minutes instead of 45, and autonomous mode moves to accounts that last at
  least 30 minutes instead of an hour: a whole Team window lasts a little
  over an hour, and stricter limits left half-spent windows unused.
- An account you leave by hand with no visible weekly limit (Team) now goes
  to the back of the line only until its open 5-hour window resets, instead
  of until its Fable reset days later: its window is the only limit it
  shows. Marks saved by earlier versions stop counting as soon as that
  account has no open window, so Team accounts left by hand days ago are
  used again.
- New notifications explain each autonomous move (Team window, expiring
  window, week at risk) and the wait on the first account to recover.

## 1.3.0 — 2026-10-24

- Each account's card shows the limit resets Anthropic has granted it, for
  example "Limit resets: 1 of 2 · use it by Oct 30". The detail window
  lists each batch with what it resets (5-hour window, week, or both), its
  deadline, and whether it can be used now or only at a limit. An account
  without any says so there, with the reason Anthropic gives (plan, seat
  type, none granted…).
- The data comes from the `cedar_ember` block of the usage endpoint, the
  one Claude Code's `/limit-reset` command reads. It is requested in the
  same call SwitchBar already makes, so there are no extra requests.
  Anthropic does not document it: when the block is missing or malformed
  the card shows nothing and usage is unaffected.
- Today Anthropic only reveals resets to Claude Code and claude.ai: asked
  by any other app, every account comes back ineligible with reason
  `surface`. SwitchBar does not pose as Claude Code to get them, so the
  detail window says they cannot be seen from SwitchBar, and they appear
  on their own if Anthropic opens the data to other apps.
- Automatic switching spends first whatever would expire first, including
  5-hour windows: an already open window with room left goes before opening
  a fresh one, because what it does not use before its reset is lost. Until
  now only weekly resets counted, and a fresh account always won the
  tie-break, leaving open windows to expire half used.
- New "Use your usage pace" setting, on by default. SwitchBar keeps a week of
  usage readings per account (`usage-history.json`, mode 0600, percentages
  and reset times only) and measures how fast each one is spent:
  - It switches before the threshold when, at the current pace, the active
    account would run out of its 5-hour window within 20 minutes, so a new
    session does not start on an account about to cut off. It never switches
    later than the threshold, since open sessions stay on their account and
    drain it anyway.
  - Destinations that would last under 45 minutes are a last resort; among
    the rest, the one that lasts longest wins ties. Autonomous mode only
    moves early to an account that would last at least an hour.
  - The panel forecasts how long quota lasts across all accounts at the
    current (or usual) pace, and a notification warns 45 minutes before
    every account would hit its limit.
  - The detail window shows each plan's measured pace and how much longer
    one plan lasts than another for the same work.
- The menu bar panel shrinks back when a notice or error goes away. Its
  window grew to fit them but never shrank again, so the panel sat
  centered in a taller window with empty strips above and below.
- Validated with 189 automated tests.

## 1.2.0 — 2026-10-23

- Weekly resets are compared exactly. 1.1.0 treated resets less than 6
  hours apart as a tie, so an account resetting in 3 hours could lose to
  one resetting in 4. Now the earlier one always wins; the 5-hour usage
  only breaks exact ties.
- Autonomous mode replaces "Use expiring weekly quota early" (same setting,
  still on by default). SwitchBar keeps the account whose week resets first
  active: it moves to another account without waiting for a limit whenever
  that account resets at least 30 minutes earlier and has at least 15 points
  of room on every reported window. The 24-hour horizon and the 10-point
  weekly minimum are gone.
- Team accounts take part in autonomous mode, using their Fable reset as
  the weekly one. Their general week is still not reported, so only the
  reported windows are checked.
- An account the user leaves by hand (click, undo or `/login`) goes to the
  back of the line until its weekly reset, at most 7 days, and autonomous
  mode does not move back to it on its own. The user may know something
  the app cannot see, such as a Team seat at its weekly limit.
- Validated with 147 automated tests.

## 1.1.0 — 2026-10-23

- Automatic switching picks the destination by when its weekly quota
  expires. Quota left unused at a weekly reset is lost, so the account whose
  week resets first goes first and accounts that reset later keep theirs for
  afterwards. Resets less than 6 hours apart count as the same, and the
  5-hour usage decides between them. Team accounts, whose general week is not
  reported, use their Fable reset, which shares the weekly cycle.
- Accounts with less than 5 points before a threshold are only a last
  resort: switching to them meant switching again minutes later.
- New "Use expiring weekly quota early" setting, on by default. When another
  account's week resets in less than 24 hours with at least 10 points of
  room, and the active account resets at least 6 hours later, SwitchBar
  moves to it without waiting for a limit. An account picked by hand (click,
  undo or `/login`) is kept until it reaches a limit, and after any automatic
  switch it waits 10 minutes before moving early again.
- Limits are never relaxed: an account at any threshold or at its personal
  cap is never a destination, however soon its quota expires.
- The destination is no longer whichever account was polled in the last
  minute; every candidate is ranked, then the chosen one is verified.
- The panel and the detail window mark the account automatic switching
  would move to next.
- Validated with 144 automated tests.

## 1.0.5 — 2026-10-23

- Adding an account can request a specific organization. With the same
  email in a personal Max and a Team, the login page kept authorizing the
  Max organization, even after switching organization on claude.ai. The
  "Organization" picker lists the Team organizations already known from
  other saved accounts and asks Anthropic for that one. If a different
  organization is authorized, nothing is saved and the sheet says which.
- Validated with 128 automated tests.

## 1.0.4 — 2026-10-23

- The account list in the menu bar panel scrolls. With six or more
  accounts the panel grew past the bottom of the screen, hiding the last
  cards and the "Add account" button, as if there were an account limit.
  There is none.
- New Sparkle update signing key. The previous EdDSA private key was lost
  with the Mac that held it; 1.0.1–1.0.3 accept this update through
  Sparkle's key rotation, because it carries the same Developer ID code
  signature, and later updates are signed with the new key.
- Validated with 128 automated tests.

## 1.0.3 — 2026-10-23

- Fixed: Team accounts showed "No limit" for the week. Team seats do have
  a weekly limit; Anthropic's usage endpoint just doesn't report it for
  them. The row now reads "Not reported", and its tooltip explains it.
- Usage checks no longer trip Anthropic's rate limit. The endpoint limits
  each account to a small burst refilling at about one request every two
  minutes, and the active account was polled every minute. It is now
  polled every 150 s (60 s only near a threshold with auto-switch on), an
  estimated per-account quota keeps bursts within the server's, and
  standby accounts at 100 % wait for their reset instead of polling.
- "Sign in again" appears only when Anthropic refuses to renew a session.
  Stale data from a usage pause no longer asks for a login it can't fix.
- Fixed: the same email in two organizations (a personal Max and a Team)
  could only be added once; the second login replaced the first. Profiles
  are now kept per account and organization, and existing ones migrate on
  launch. Reconnecting requests the profile's organization, and logging in
  again to an account that is already there says so and explains how to
  pick the other organization on claude.ai.
- Validated with 128 automated tests.

## 1.0.2 — 2026-10-23

- Fixed: inactive accounts stopped renewing their session whenever Claude
  Code (or any node/bun process) was running, so within hours their usage
  froze and the cards asked for a new browser login. They renew again while
  terminals are open: Claude Code re-reads its Keychain entry before every
  refresh, so an older terminal never presents the token SwitchBar rotates.
  Switching accounts waits for an in-flight renewal to finish.
- A rotated refresh token no longer inherits the previous token's expiry,
  which could mark a live session as needing login.
- Cards and the detail window show each account's plan (Pro, Max, Team,
  Enterprise). Team and Enterprise accounts are highlighted, and the tooltip
  names the organization. The plan comes from the account's organization
  type, because Claude Code leaves `subscriptionType` empty for Team.
- Plans without a general weekly limit (Team reports only the 5-hour and
  Fable windows) show "No limit" instead of an empty "—" bar.
- README and PRIVACY name the current token refresh host
  (`platform.claude.com`).
- Validated with 117 automated tests.

## 1.0.1 — 2026-09-05

- Account enrollment now shares concurrent submissions and retains a successful
  authorization exchange in memory when loading the account profile fails.
  Retrying no longer reuses a consumed authorization code.
- Newly linked or reconnected accounts receive a prioritized usage refresh;
  server-requested usage cooldowns remain respected.
- Unchanged account synchronization avoids rewriting the credential vault.
  Older credentials and in-flight renewals cannot overwrite a newer login.
- Selecting the already-active account no longer restores a stale saved token.
- Active usage checks target 30–60 seconds, with shared request spacing, fair
  standby scheduling, separate usage/renewal backoff and faithful Retry-After.
- Auto-switch displays missing-data and manual-login pauses and verifies a
  destination before changing accounts. Open Claude sessions keep their
  original account; SwitchBar does not restart or migrate running agents.
- Background polling never renews active Claude Code credentials and defers
  inactive-token renewal while a running client may still use it.
- Update checks default to once an hour, preserving existing user preferences.
- Validated with 111 automated tests, including concurrent enrollment, retry
  recovery, synchronization races, request pacing and account switching.

## 1.0.0-beta.9 — 2026-07-31

Anthropic rate-limits its OAuth endpoints hard, without documenting the
limits and without sending `Retry-After`, and retrying makes it worse:
there are reports of accounts blocked for days after as few as six token
renewals a day. This release stops SwitchBar from ever provoking that, and
makes sure a renewal problem never costs you the usage numbers themselves.

- Fixed: a rate-limited session renewal also blocked reading that account's
  usage, for up to an hour. They are separate quotas and are now tracked
  separately — as long as the access token works, the numbers keep coming.
  Cooldowns saved by earlier versions are capped on load, so an install
  upgrading from beta.8 recovers on its own.
- Renewals are now almost never needed: while an account is the active one,
  SwitchBar adopts the session Claude Code just renewed, straight from its
  keychain and without spending a single request. Every account therefore
  keeps a token that is hours fresher than before.
- Circuit breaker: after three consecutive refusals, renewals stop being
  attempted for half a day. Insisting does not unblock anything and does
  prolong the punishment.
- Accounts that are not in use are polled every fifteen minutes instead of
  every three. Their usage only moves if someone else is using them.
- API errors now say what actually happened — rate limit, expired code,
  server error with its code — instead of a single "could not complete the
  operation" for every failure.
- An account whose session cannot be renewed says so in its card and
  explains the way out that does work: `claude logout` and `claude login`
  in a terminal. Reconnecting from within the app cannot help, because it
  goes through the very endpoint that is blocked.

## 1.0.0-beta.8 — 2026-07-31

Accounts that had not been active for a while could go half a day without
their usage being checked, while the panel kept showing their last known
numbers as if they were current. This release fixes the cause and makes the
app honest about what it does and does not know.

- Fixed: an inactive account whose session had expired was asking Anthropic
  to renew it every ten minutes. The server answers "too many requests"
  without saying how long to wait, so the app kept retrying and kept the
  account rate-limited — dozens of renewals per hour, indefinitely. A
  renewal is now attempted at most every thirty minutes, doubling up to an
  hour after repeated refusals.
- Fixed: the auto-switch notification claimed all accounts were near their
  limits when the real reason was that their usage could not be checked.
  Both situations now have their own message, and neither repeats more than
  once every thirty minutes.
- Before giving up, auto-switch now queries the accounts it has no fresh
  data for, instead of silently ruling them out and staying put.
- Accounts with stale data are dimmed in the panel and show when they were
  last checked, so an old 0% is never mistaken for free capacity.
- An account resting with no open session is no longer discarded as a
  switch target: no 5-hour window means zero usage, not unknown usage.
- Fixed: macOS could freeze the polling loop. As a menu bar app with no
  windows, SwitchBar was a prime candidate for App Nap; it now declares its
  activity while still allowing the Mac itself to sleep.
- Usage requests now time out after twenty seconds. A stuck request used to
  hold up every other account's turn for a full minute.
- Idle accounts yield their turn while their data is still valid, so
  requests go where they matter, and a turn lost to a simultaneous request
  is retried on the next round instead of skipped entirely.
- Unexpected HTTP codes are no longer reported as connection failures, and
  every usage check is now traceable:
  `log stream --predicate 'subsystem == "com.mlopara.ClaudeSwitch"'`.
- Add an account without touching the terminal: the browser authorization
  flow now runs inside the app.
- Fixed: card outlines and the pinned position broke when switching
  language.

## 1.0.0-beta.5 — 2026-07-30

- Minimum macOS lowered from 26 (Tahoe) to 14 (Sonoma). The app used no
  Tahoe-only API; three more years of Macs can now run it.

## 1.0.0-beta.4 — 2026-07-30

- Notarized by Apple: the app now opens without any Gatekeeper prompt.
- Automatic updates via Sparkle 2: SwitchBar checks a signed appcast and
  offers new versions in place; a "Check for updates" button and the
  installed version appear in the settings panel.

## 1.0.0-beta.3 — 2026-07-30

- All accounts appear instantly on launch: the last known usage snapshot
  of every account is cached on disk (0600) and restored at startup, with
  expired windows discarded. Fresh data replaces it within seconds.
- First refresh round is accelerated (5-second stride) whenever any
  account has no data or stale data — new installs, newly added accounts,
  and cold starts get fully fresh numbers in about 15 seconds without
  triggering the server's burst penalty.
- Fixed: usage bars were twice as thick on accounts with a personal cap
  configured; the cap tick no longer inflates the bar height.
- Homebrew tap available: `brew install --cask mlopezaragon/tap/switchbar`.

## 1.0.0-beta.2 — 2026-07-30

- Fixed: the app asked for the Keychain password on every usage refresh and
  every account switch. The rename to SwitchBar had changed the
  code-signing identifier, which macOS treats as a different application,
  invalidating the private vault's ACL. The signing identifier is back to
  its historical value and is now documented as immutable.

## 1.0.0-beta.1 — 2026-07-30

First public release, as a beta.

- Menu bar panel with per-account usage bars: 5-hour window, weekly
  window, and the separate Opus/Fable weekly quota, with reset times.
- One-click account switching with undo; capture of the active Claude
  Code session as a profile; guided re-login when a session expires.
- Automatic switching with independent thresholds (5-hour, weekly and
  optional Opus/Fable), notification on switch, and a 15-minute pause
  after a manual `/login` so the user's explicit choice wins.
- Shared accounts: personal caps that rescale usage before the automatic
  policy evaluates it.
- OAuth session renewal for inactive profiles only; the active account's
  credential lifecycle stays owned by Claude Code.
- Rate-limit hygiene: single-account round-robin polling, per-account
  cooldowns honoring Retry-After, and no duplicate fetches within 30
  seconds.
- Anthropic public status surfaced during incidents.
- Localized in 10 languages. Signed, universal (Apple Silicon + Intel)
  build; notarization pending for the stable release.
