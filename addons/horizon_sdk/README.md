# horizOn SDK for Godot 4.5+

Official Godot SDK for **horizOn** Backend-as-a-Service by ProjectMakers.

## Features

- **Authentication**: Email, anonymous, Google, Apple and Steam sign-in/sign-up, more sign in methods per player
- **Steam Integration**: Steam sign in, Steam friend matching and Steam API names for achievements, no Steam dependency in the SDK
- **Leaderboards**: Submit scores, get rankings, view top players
- **Cloud Saves**: Save and load player progress (JSON or binary)
- **Remote Config**: Server-side configuration values
- **Localization**: Server-side translations in 15 languages
- **News**: In-game news and announcements
- **Gift Codes**: Validate and redeem promotional codes, unlock cosmetics
- **Player Profile**: Avatar, frame and badges per player, shown on leaderboards
- **Item Gifts**: Send one item privately through the Inbox, decline, safe return after decline or expiry
- **Groups**: Explicit membership, roles, private group data and bounded member pages
- **Validated Actions**: Server-checked runs: single-use tickets, server seed, rule checks before a score is written
- **Feedback**: Submit bug reports and feature requests
- **User Logs**: Server-side player event tracking
- **Crash Reporting**: Automatic crash capture, exception tracking, breadcrumbs
- **Email Sending**: Send transactional emails to players with templates and scheduling

## Installation

1. Copy the `addons/horizon_sdk` folder to your project's `addons` directory
2. Enable the plugin in **Project > Project Settings > Plugins**
3. Import your config JSON: **Project > Tools > horizOn: Import Config...**
4. The `Horizon` singleton will be automatically available

## Configuration

### Importing Config from horizOn Dashboard

1. Download your config JSON file from the horizOn dashboard
2. In Godot, go to **Project > Tools > horizOn: Import Config...**
3. Select your downloaded JSON file
4. The config will be saved to `addons/horizon_sdk/horizon_config.tres`

The config JSON should have this format:
```json
{
    "apiKey": "your-api-key-here",
    "backendUrl": "https://horizon.pm"
}
```

If you need multi-region host selection (SDK pings all hosts and picks the fastest), use `backendDomains` instead:
```json
{
    "apiKey": "your-api-key-here",
    "backendDomains": [
        "https://eu.horizon.pm",
        "https://us.horizon.pm",
        "https://as.horizon.pm"
    ]
}
```

### Managing Configuration

- **Edit Config**: Project > Tools > horizOn: Edit Config
- **Clear Cache**: Project > Tools > horizOn: Clear Cache

## Quick Start

```gdscript
extends Node

func _ready():
    # Config is loaded automatically from horizon_config.tres
    # Just connect to server
    var connected = await Horizon.connect_to_server()
    if not connected:
        print("Failed to connect!")
        return

    # Quick anonymous sign-in
    var signed_in = await Horizon.quickSignInAnonymous("Player1")
    if signed_in:
        print("Welcome, %s!" % Horizon.getCurrentUser().displayName)
```

## API Reference

### Connection

```gdscript
# Connect to the best available server (config loaded automatically)
var success: bool = await Horizon.connect_to_server()

# Check connection status
if Horizon.isConnected():
    print("Connected to: %s" % Horizon.getActiveHost())

# Check if SDK is configured
if Horizon.isInitialized():
    print("SDK ready!")

# Disconnect
Horizon.disconnect_from_server()
```

### Authentication (Horizon.auth)

```gdscript
# Sign up with email
var success = await Horizon.auth.signUpEmail("user@example.com", "password", "Username")

# Sign in with email
var success = await Horizon.auth.signInEmail("user@example.com", "password")

# Anonymous authentication
# The server issues the anonymous token: signUpAnonymous() stores it and signs in with it
var success = await Horizon.auth.signUpAnonymous("DisplayName")
var success = await Horizon.auth.signInAnonymous("cached-token")
var success = await Horizon.auth.restoreAnonymousSession()

# Check if signed in
if Horizon.isSignedIn():
    var user = Horizon.getCurrentUser()
    print("User ID: %s" % user.userId)
    print("Display Name: %s" % user.displayName)
    print("Auth Type: %s" % user.authType)

# Sign out
Horizon.auth.signOut()

# Change display name
var success = await Horizon.auth.changeName("NewName")

# Check auth status
var isValid = await Horizon.auth.checkAuth()

# Password reset flow
await Horizon.auth.forgotPassword("user@example.com")
await Horizon.auth.resetPassword("token-from-email", "newPassword")

# Email verification
await Horizon.auth.verifyEmail("verification-token")

# Add email, Google, Apple or Steam to the signed-in player (guest or not), same user ID
var success = await Horizon.auth.linkEmail("user@example.com", "password")
```

### Steam Integration (Horizon.auth, Horizon.friends, Horizon.achievements)

The SDK has no Steamworks dependency. Request a fresh Web API ticket for every call with
your Steam library, for example GodotSteam:
`Steam.getAuthTicketForWebApi(Horizon.STEAM_TICKET_IDENTITY)`, and pass the buffer as hex.

```gdscript
# 1. Login, creates the player on first start
var signed_in: Dictionary = await Horizon.auth.signInSteam(ticket_hex, persona_name)
# signed_in.data: {userId, created, steamId}, errorCode e.g. INVALID_STEAM_TICKET, STEAM_UNAVAILABLE

# 2. Friends, once per session (RATE_LIMITED carries retryAfterSeconds)
var matched: Dictionary = await Horizon.friends.matchSteamFriends(steam_friend_ids)

# 3. Achievements: set the Steam names of new unlocks on Steam
var unlocked: Dictionary = await Horizon.achievements.unlock(user_id, "first_win")
for steam_api_name in unlocked.data.newlyUnlockedSteamApiNames:
    Steam.setAchievement(steam_api_name)

# 4. Backfill after linkSteam(): load achievements, then set every unlocked Steam name
await Horizon.auth.linkSteam(fresh_ticket_hex)
await Horizon.achievements.getAchievements(user_id)
for steam_api_name in Horizon.achievements.getUnlockedSteamApiNames():
    Steam.setAchievement(steam_api_name)
Steam.storeStats()
```

Steam Integration is Cloud only, the simpleServer answers `NOT_SUPPORTED`. The full example is
`examples/features/steam_example.gd`. It runs without GodotSteam installed.

### Leaderboards (Horizon.leaderboard)

```gdscript
# Submit a score
var success = await Horizon.leaderboard.submitScore(1000)

# Get top 10 players
var entries: Array[HorizonLeaderboardEntry] = await Horizon.leaderboard.getTop(10)
for entry in entries:
    print("%d. %s: %d" % [entry.position, entry.username, entry.score])

# Get your rank
var myRank: HorizonLeaderboardEntry = await Horizon.leaderboard.getRank()
print("My position: %d" % myRank.position)

# Get players around your position
var around: Array[HorizonLeaderboardEntry] = await Horizon.leaderboard.getAround(5)

# Every entry (and the rank) carries the player's profile, never null
for entry in around:
    if entry.profile.hasAvatar():
        print("%s uses %s" % [entry.username, entry.profile.avatarId])
```

#### Scoring periods and rank rewards

A board with a weekly or monthly scoring period carries `period` in `listBoards()` (`{}` for a board without schedule): `type` (`CONTINUOUS`, `WEEKLY`, `MONTHLY`), `weekday` (1..7, Monday 1), `monthDay` (0..28, 0 is the last day), `hour` (UTC), the `current` and `previous` windows (`previous` with `finalAt` and `standingsFinal`), the reward tiers `rewards`, `previousRewards` and `nextRewards` (`[{from, to, values: [{key, amount}]}]`) and `tieRule` (`SHARED_RANK`: equal scores share a rank, 1, 1, 3).

```gdscript
# Standings of the last period (named boards only; default is the current period)
var last: Array[HorizonLeaderboardEntry] = await Horizon.leaderboard.getTop(10, false, "weekly", HorizonLeaderboard.PERIOD_PREVIOUS)
var window: Dictionary = Horizon.leaderboard.getLastPeriod()  # {start, end}, null = open, {} = no schedule
# A board without a previous period: empty result, getLastErrorCode() == "NO_PREVIOUS_PERIOD"

# Reward of the previous period: NONE, PENDING (finalAt), AVAILABLE (claimableUntil), CLAIMED (claimedAt)
var reward: Dictionary = await Horizon.leaderboard.getReward("weekly")
if reward.success and reward.data.status == HorizonLeaderboard.REWARD_AVAILABLE:
    var claim: Dictionary = await Horizon.leaderboard.claimReward("weekly")
    if claim.success:
        print("Rank %d: %s (again: %s)" % [claim.data.reward.rank, claim.data.reward.values, claim.data.alreadyClaimed])
    elif HorizonLeaderboard.isRewardRetryable(claim.errorCode):
        pass  # REWARD_CONFLICT, rate limit or network: the same claim may be sent again
```

`getRank()` and `getAround()` take the same `period` argument; `PERIOD_CURRENT` sends no parameter. The reward calls need a signed-in player and send the player session (`Authorization: Bearer`). The server decides rank and amounts, the client sends only the player. A repeat claim returns `alreadyClaimed: true` and credits nothing, so a retry is safe. The claim result carries the complete `playerValues`, which `Horizon.playerValues` adopts, and `playerValuesApplied`. A successful result always means the reward is credited; `playerValuesApplied: false` means the local player values changed while the claim was in flight and were left alone, so reload them. Error codes: `NO_REWARD` (`404`), `REWARD_NOT_FINAL` (`409`, standings not final yet), `REWARD_CONFLICT` (`409`, parallel claim), `API_RATE_LIMITED` (`429`), local `SESSION_REQUIRED`, `BOARD_KEY_REQUIRED`, `INVALID_PERIOD`. Signals: `reward_loaded`, `reward_claimed`, `reward_failed(error, code)`. Unclaimed rewards expire when the following period ends. A validated run on a board whose period standings are already final fails with `PERIOD_CLOSED` (`409`, the run is cleared).

#### Validated contributions and community rewards

`listBoards()` reports `scoreMode` (default `BEST`) and `previousResult` (empty until settlement).
For a weekly or monthly `SUM` board, call `startRun("weekly")` before play and pass only this run's
score to `submitValidated`. The server returns the credited `contribution`, your updated
`bestScore` and, for a linked goal, `objectChange` with `amount`, `value`, `revision` and `reached`.
The same change can come from an action without a board. An empty dictionary means no change.
If the response is lost, retry the same ticket with identical input before expiry. A receipt
with `replayed` confirms the original credit. Refresh balances instead of adding it again.

During the next period, pass `true` to both calls to select the contributor bonus.
A player outside the top list can qualify. Omitting the flag keeps the rank reward.

```gdscript
var bonus := await Horizon.leaderboard.getReward("weekly", true)
if bonus.success and bonus.data.status == HorizonLeaderboard.REWARD_AVAILABLE:
    var claim := await Horizon.leaderboard.claimReward("weekly", true)
    if claim.success:
        print(claim.data.reward.values)
```

Retry the original hit after `SETTLEMENT_PENDING` or `PERIOD_CONFLICT` (409).
The server ends the run on `CONTRIBUTION_LIMIT`, `INVALID_CONTRIBUTION`, `OBJECT_LIMIT_REACHED`,
`INVALID_OBJECT_TARGET` or `SCORE_BOUND_REQUIRED` (422).

### Cloud Saves (Horizon.cloudSave)

Sign in before saving or loading. JSON and binary requests carry the player session.
Binary loads POST a JSON `userId` body and request `application/octet-stream`; a missing save returns empty bytes.

```gdscript
# Save JSON string
var success = await Horizon.cloudSave.saveData('{"level": 5, "coins": 1000}')

# Load JSON string
var data: String = await Horizon.cloudSave.loadData()

# Save/load Dictionary
var success = await Horizon.cloudSave.saveObject({"level": 5, "coins": 1000})
var dict: Dictionary = await Horizon.cloudSave.loadObject()

# Save/load binary data
var bytes = "Hello World".to_utf8_buffer()
var success = await Horizon.cloudSave.saveBytes(bytes)
var loaded: PackedByteArray = await Horizon.cloudSave.loadBytes()
```

### Remote Config (Horizon.remoteConfig)

```gdscript
# Get a single config value
var value: String = await Horizon.remoteConfig.getConfig("game_version")

# Get with type conversion
var maxLevel: int = await Horizon.remoteConfig.getInt("max_level", 100)
var difficulty: float = await Horizon.remoteConfig.getFloat("difficulty", 1.0)
var maintenance: bool = await Horizon.remoteConfig.getBool("maintenance_mode", false)

# Get all configs
var configs: Dictionary = await Horizon.remoteConfig.getAllConfigs()

# Clear cache
Horizon.remoteConfig.clearCache()
```

### News (Horizon.news)

```gdscript
# Load news
var entries: Array[HorizonNewsEntry] = await Horizon.news.loadNews(20, "en")
for entry in entries:
    print("%s - %s" % [entry.title, entry.message])

# Clear cache
Horizon.news.clearCache()
```

### Gift Codes

Prepare once, durably persist the complete scoped intent, then send it. The feature example provides separate explicit redeem/retry actions and a guarded file store.

```gdscript
var intent: Dictionary = await Horizon.giftCodes.prepareRedemption("ABCD-1234")
# Persist all intent fields for this project/player BEFORE sending.
var result: Dictionary = await Horizon.giftCodes.redeemPrepared(intent)
# After uncertainty/restart: load and resend the same intent; never prepare a replacement automatically.
```

Counts/revisions are canonical Int64 decimal strings. Replay has `alreadyApplied/replayed=true`, current Player Values, null giftData and empty grants. Replace current balances, never add grants. V1 `redeem(code[, id])` returns `UPGRADE_REQUIRED`; protected `MIGRATION_REQUIRED`, `COUNT_AHEAD`, `CAMPAIGN_CHANGED`, `COUNTER_EXHAUSTED` and domain errors require reconciliation. An intent cannot move to another player/project or a reused visible code. `redeemPreparedParsed` only parses fresh opaque giftData and never turns it into authoritative balances.

### Player Profile (Horizon.playerProfile)

Avatar, frame and up to three badges per player, shown on every leaderboard entry. Each project keeps a cosmetic catalog in the Dashboard; locked cosmetics need an unlock (granted by a gift code with `grants` or in the Dashboard). The server stores only IDs, your game maps them to its assets. Both calls need a signed-in player and send the player session (`Authorization: Bearer`).

```gdscript
# One call: profile, unlocks, catalog (with `available`) and limits
var result: Dictionary = await Horizon.playerProfile.getProfile()
var profile: Dictionary = result.get("profile", {})   # avatarId, frameId ("" = not set), badges
var avatars: Array = Horizon.playerProfile.getCosmetics("avatar")
var canUseGold: bool = Horizon.playerProfile.isAvailable("frame.gold")

# PUT replaces the whole profile: pass current values for slots you keep.
# "" clears a slot, [] clears the badges (max 3).
var updated: Dictionary = await Horizon.playerProfile.setProfile(
    "avatar.zombie_07", profile.get("frameId", ""), ["badge.supporter"])
if updated.is_empty():
    print(Horizon.playerProfile.getLastErrorCode())  # e.g. COSMETIC_LOCKED

# Last successful result ({} before the first call and after sign-out)
var cached: Dictionary = Horizon.playerProfile.getCurrentProfile()
```

Error codes from `getLastErrorCode()` and the `*_failed` signals: `SESSION_REQUIRED` (no session, checked locally), `INVALID_BADGES`, `INVALID_COSMETIC_ID` (also checked locally), `COSMETIC_NOT_FOUND`, `COSMETIC_TYPE_MISMATCH`, `COSMETIC_LOCKED`, `SESSION_FORBIDDEN`, `PLAYER_NOT_FOUND`. Without a server code the SDK error name is used (for example `API_RATE_LIMITED`, `NETWORK_ERROR`).

### Validated Actions (Horizon.validatedActions)

Server-checked runs for competitive leaderboards. `startRun()` returns a single-use ticket with a server seed; your game seeds its deterministic randomness with it and records an input log. `submitValidated()` sends the score and the SHA-256 of the log; the server checks the ticket and the rules of your API key (score limits, minimum duration, score per second, stages) before anything is written. The rules live on the server only and never appear in responses. Every call needs a signed-in player and sends the player session (`Authorization: Bearer`). Cloud only: the self-hosted simpleServer does not support it (`NOT_SUPPORTED`).

```gdscript
# 1. Get a ticket ("" for a run without leaderboard)
var run: Dictionary = await Horizon.validatedActions.startRun("weekly")
if run.is_empty():
    print(Horizon.validatedActions.getLastErrorCode())  # e.g. RUN_RATE_LIMITED
var rng := RandomNumberGenerator.new()
rng.seed = run["seed"]

# 2. Play and record the inputs as bytes (input_log: PackedByteArray)

# 3. Submit: the SDK hashes the log (SHA-256) and sends the current ticket.
#    Optional: stage, leaderboard key ("" = the ticket's board), earned values (Part 2)
var result: Dictionary = await Horizon.validatedActions.submitValidated(18250, input_log, "wave_3")
if result.is_empty():
    print(Horizon.validatedActions.getLastErrorCode())  # e.g. DURATION_TOO_SHORT
else:
    print("Rank %d, best %d" % [result["rank"], result["bestScore"]])

# With a ready hash (64 hex characters) instead of the log bytes
var hash_hex := HorizonValidatedActions.computeInputLogHash(input_log)
# await Horizon.validatedActions.submitValidatedWithHash(18250, hash_hex)

Horizon.validatedActions.hasActiveRun()   # a run waits for its submit
Horizon.validatedActions.getCurrentRun()  # the run, {} when none
Horizon.validatedActions.discardRun()     # drop it without submitting
```

A ticket is single use. After an accepted run, a `422` rejection (ticket and rule codes) and `403 SCORE_LIMIT_REACHED` the current run is cleared. `LEADERBOARD_MISMATCH` (`422`), `LEADERBOARD_NOT_FOUND` (`404`), `SCORE_REQUIRED` and `PLAYER_NAME_REQUIRED` (`400`) are checked before the server consumes the ticket, so the run stays and you may fix the request and submit again with the same ticket. After network errors, `401`, `429` and `503` it stays as well, and after `403 PLAYER_BANNED` (checked before the ticket is used; call `discardRun()` to give the run up). A new ticket needs a new `startRun()`. Sign-out also clears the run. After an accepted board run the leaderboard cache is cleared.

Error codes from `getLastErrorCode()` and the `*_failed` signals: local `SESSION_REQUIRED`, `NO_ACTIVE_RUN`, `INVALID_INPUT_LOG_HASH`, `INVALID_CONTENT_DIGEST`; run start context `INITIAL_STATE_INVALID_ENCODING` (`400`), `INITIAL_STATE_TOO_LARGE` (`413`); ticket `TICKET_INVALID`, `TICKET_EXPIRED`, `TICKET_FOREIGN`, `TICKET_CONSUMED`, `LEADERBOARD_MISMATCH`; rules `STAGE_REQUIRED`, `STAGE_UNKNOWN`, `SCORE_ABOVE_MAX`, `SCORE_BELOW_MIN`, `STAGE_SCORE_ABOVE_MAX`, `STAGE_SCORE_BELOW_MIN`, `DURATION_TOO_SHORT`, `SCORE_RATE_TOO_HIGH`; values `UNKNOWN_VALUE_KEY`, `DUPLICATE_VALUE_KEY`, `EARNED_ABOVE_MAX`, `EARNED_BELOW_MIN`, `INSUFFICIENT_BALANCE`; others `SCORE_REQUIRED`, `PLAYER_NAME_REQUIRED`, `SCORE_LIMIT_REACHED`, `SESSION_FORBIDDEN`, `PLAYER_NOT_FOUND`, `LEADERBOARD_NOT_FOUND`, `RUN_RATE_LIMITED` and `RUN_CAPACITY_REACHED` (`429`, not retried automatically, the wait can be an hour), `VALIDATED_ACTIONS_UNAVAILABLE`, `PLAYER_BANNED` (`403`, the account banned the player from the board), `PERIOD_CLOSED` (`409`, the standings of the run's period are final; the run is cleared), `NOT_SUPPORTED`. Without a server code the SDK error name is used (for example `NETWORK_ERROR`).

A leaderboard with **Validated submissions only** (`validatedOnly: true` in `listBoards()`) refuses `submitScore()`: it returns `false` and `Horizon.leaderboard.getLastErrorCode()` is `VALIDATED_SUBMIT_REQUIRED`. A player the account banned from a board gets `PLAYER_BANNED` from `submitScore()` and from the validated submit; neither is retried.

#### Run start context and sus runs

`startRun()` takes an optional context Dictionary: what the run starts from. Every key is optional; empty values are not sent, and without any value the request stays the old one.

```gdscript
var context := {
    "game_version": "1.4.2",                 # at most 64 printable ASCII characters
    "content_version": "levels-7",
    "simulation_version": "sim-3",
    "replay_format_version": "inputs-v1",
    "content_digest": HorizonValidatedActions.computeInputLogHash(level_bytes),  # SHA-256, 64 hex
    "initial_state": initial_state_bytes,    # PackedByteArray, sent as base64
}
var run: Dictionary = await Horizon.validatedActions.startRun("weekly", context)

# Or set the versions once; used whenever startRun() gets no context (no merge with a passed one)
Horizon.validatedActions.default_run_context = {"game_version": "1.4.2"}
```

The keys map to the JSON fields `gameVersion`, `contentVersion`, `simulationVersion`, `replayFormatVersion`, `contentDigest` and `initialState`. The server binds the context to the run together with what it fixes itself (rule version, cloud save, server-owned values, seed, start time). A `content_digest` that is not 64 hex characters fails locally with `INVALID_CONTENT_DIGEST`; the server answers `INITIAL_STATE_TOO_LARGE` (`413`, above the game's evidence size limit) or `INITIAL_STATE_INVALID_ENCODING` (`400`).

`result["sus"]` is `true` when an accepted run crossed a soft threshold of the rules. The score counts; the server keeps the run with its start context for a review and requests the input log through `result["evidence"]`, which the SDK uploads on its own after `submitValidated()`, like a top N record. The reasons stay on the server. Older servers do not send the field (`false`).

#### Server-owned player state

Currency, loot and other counters (int64) that only the server writes. Define the values in the Dashboard under Validated Actions (per value `maxPerRun`, optional `minPerRun` below 0 for spending, `dailyCap`, `maxBalance`). A run reports what it earned or spent with `earned`; the server checks every entry before it writes anything and then credits it, clamped by the daily cap and the maximum balance. There is no call that sets a balance.

```gdscript
# Read the values (every key of the rules, sorted, balance 0 when never earned)
var state: Dictionary = await Horizon.validatedActions.getState()
print(Horizon.validatedActions.getBalance("gold"))   # from the cached state
# state["values"][i]: {key, balance, earnedToday, dailyCap (0 = no cap)}; a submit result adds requested and credited to the values its run touched

# Earn 250 gold and spend one chest key in a run (negative amount = spend)
var result: Dictionary = await Horizon.validatedActions.submitValidated(0, input_log, "", "", [
    {"key": "gold", "amount": 250},
    {"key": "chest.key", "amount": -1}
])
if not result.is_empty():
    var run_state := HorizonValidatedPlayerState.fromDict(result["state"])
    print(run_state.getValue("gold"))  # credited < requested: daily cap or max balance clamped it
    if run_state.isFullyCredited("chest.key"):
        open_chest()  # grant a purchase only when credited == requested
```

`getCurrentState()` returns the last known state (from `getState()` or the latest accepted run with a state, without `requested` and `credited`), `{}` before the first load; sign-out and a sign-in of another player clear it. A result `state` of `{day: "", values: []}` means the server sent `null` (the rules define no values); the cache then stays as it is. All numbers are at most 9,007,199,254,740,991 (2^53 - 1) and arrive as `int`. Send `earned` only when the rules define values: every rejected entry uses up the ticket (`422`: `UNKNOWN_VALUE_KEY`, `DUPLICATE_VALUE_KEY`, `EARNED_ABOVE_MAX`, `EARNED_BELOW_MIN`, `INSUFFICIENT_BALANCE`). The SDK sends whole numbers only and drops malformed entries with a warning; at most 64 entries per run.

**Cloud save as a mirror.** The cloud save stays a blob your game writes, so it may only hold a copy:
1. After every accepted run, copy `result["state"]["values"]` (or `getCurrentState()`) into your save, for display and offline start.
2. On start, call `getState()` and overwrite the copy with it, never the other way round.
3. Never send a value from the save back as a balance; balances change only through `earned`.
4. Values earned offline go into `earned` of the next validated run, where the per run and daily limits apply as usual.

See `examples/features/validated_state_example.gd`.

#### Evidence (input log upload)

The server may ask for the input log of an accepted run, so the account can replay it in the Dashboard: when the run became the player's entry on a board and lands in the top `evidenceTopN` of that board, or carries a soft rule flag. The result then has `evidence` = `{required: true, runId, uploadBefore (24 h), maxBytes (32,768)}`; otherwise `required` is `false`.

```gdscript
Horizon.validatedActions.evidence_uploaded.connect(func(run_id): print("Evidence stored for %s" % run_id))
Horizon.validatedActions.evidence_upload_failed.connect(func(run_id, error, code): print("Evidence [%s]: %s" % [code, error]))

# submitValidated() knows the bytes: the SDK uploads them in the background
var result: Dictionary = await Horizon.validatedActions.submitValidated(18250, input_log)

# submitValidatedWithHash() does not: upload the same bytes yourself
result = await Horizon.validatedActions.submitValidatedWithHash(18250, hash_hex)
if not result.is_empty() and result["evidence"]["required"]:
    var ok: bool = await Horizon.validatedActions.uploadEvidence(result["evidence"]["runId"], input_log)
    if not ok and HorizonValidatedActions.isEvidenceRetryable(Horizon.validatedActions.getLastErrorCode()):
        pass  # wrong bytes or network error: try again before result["evidence"]["uploadBefore"]
```

- The automatic upload (`auto_upload_evidence`, default `true`) starts after an accepted `submitValidated()` whose result requests evidence. It is not awaited: `submitValidated()` returns the result right away, and the upload reports only through `evidence_uploaded(run_id)` and `evidence_upload_failed(run_id, error, code)`. It never changes the submit result or `getLastErrorCode()`. Set `auto_upload_evidence = false` to upload yourself.
- `uploadEvidence(run_id, input_log)` sends `PUT /api/v1/app/validated-actions/runs/{runId}/evidence` with `{userId, log}` (standard base64 of the bytes) and the player session, and returns `true` when stored. It sets `getLastErrorCode()`. `getLastEvidenceErrorCode()` holds the code of the last upload of either kind.
- The bytes must be exactly those whose SHA-256 was submitted. Codes: local `SESSION_REQUIRED`, `INVALID_RUN_ID`, `EMPTY_INPUT_LOG`, and `EVIDENCE_TOO_LARGE` when the automatic upload sees a log above `maxBytes` (nothing is sent); server `EVIDENCE_HASH_MISMATCH` (`422`, the request stays open), `EVIDENCE_INVALID_ENCODING` (`400`), `EVIDENCE_NOT_REQUESTED` (`404`), `EVIDENCE_ALREADY_UPLOADED` (`409`), `EVIDENCE_EXPIRED` (`410`, the 24 h window passed), `EVIDENCE_TOO_LARGE` (`413`).
- Retry only after `EVIDENCE_HASH_MISMATCH` (with the correct bytes) or `NETWORK_ERROR`: `HorizonValidatedActions.isEvidenceRetryable(code)`. Every other code is final. An upload failure never affects the accepted score.

See `examples/features/validated_evidence_example.gd`.

### Feedback (Horizon.feedback)

```gdscript
# Submit feedback
var success = await Horizon.feedback.submit(
    "Bug Report",
    "Found a bug in level 3",
    "BUG",                    # Category: GENERAL, BUG, FEATURE
    "user@example.com",       # Optional contact email
    true                      # Include device info
)

# Convenience methods
await Horizon.feedback.submitBugReport("Title", "Description")
await Horizon.feedback.submitFeatureRequest("Title", "Description")
```

### User Logs (Horizon.userLogs)

```gdscript
# Create log entries
await Horizon.userLogs.info("Player completed tutorial")
await Horizon.userLogs.warn("Low memory detected")
await Horizon.userLogs.error("Failed to load asset", "ERR_ASSET_001")

# Log custom events
await Horizon.userLogs.logEvent("level_complete", "Level 5 completed")
```

## Signals

### SDK Lifecycle
```gdscript
Horizon.sdk_initialized.connect(func(): print("SDK initialized"))
Horizon.sdk_connected.connect(func(host): print("Connected to: %s" % host))
Horizon.sdk_connection_failed.connect(func(error): print("Failed: %s" % error))
Horizon.sdk_disconnected.connect(func(): print("Disconnected"))
```

### Authentication

`quickSignInAnonymous()` never replaces a stored identity after failed restoration. Cached
tokens, including unusable legacy tokens longer than 32 characters, stay stored for
reconciliation. Only explicitly clearing the identity permits a new anonymous account.
```gdscript
Horizon.auth.signup_completed.connect(func(user): print("Signed up: %s" % user.userId))
Horizon.auth.signup_failed.connect(func(error): print("Signup failed: %s" % error))
Horizon.auth.signin_completed.connect(func(user): print("Signed in: %s" % user.userId))
Horizon.auth.signin_failed.connect(func(error): print("Signin failed: %s" % error))
Horizon.auth.signout_completed.connect(func(): print("Signed out"))
```

### Leaderboard
```gdscript
Horizon.leaderboard.score_submitted.connect(func(score): print("Score: %d" % score))
Horizon.leaderboard.top_entries_loaded.connect(func(entries): print("Loaded top"))
Horizon.leaderboard.rank_loaded.connect(func(entry): print("Rank: %d" % entry.position))
Horizon.leaderboard.reward_claimed.connect(func(result): print("Reward claimed: %s" % result.reward.values))
```

### Player Profile
```gdscript
Horizon.playerProfile.profile_loaded.connect(func(profile): print("Profile: %s" % profile["profile"]))
Horizon.playerProfile.profile_load_failed.connect(func(error, code): print("Load failed [%s]: %s" % [code, error]))
Horizon.playerProfile.profile_updated.connect(func(profile): print("Saved: %s" % profile["profile"]))
Horizon.playerProfile.profile_update_failed.connect(func(error, code): print("Save failed [%s]: %s" % [code, error]))
```

### Validated Actions
```gdscript
Horizon.validatedActions.run_started.connect(func(run): print("Run %s, seed %d" % [run["runId"], run["seed"]]))
Horizon.validatedActions.run_start_failed.connect(func(error, code): print("Start failed [%s]: %s" % [code, error]))
Horizon.validatedActions.run_submitted.connect(func(result): print("Accepted, rank %d" % result["rank"]))
Horizon.validatedActions.run_submit_failed.connect(func(error, code): print("Rejected [%s]: %s" % [code, error]))
Horizon.validatedActions.state_loaded.connect(func(state): print("Values: %d" % state["values"].size()))
Horizon.validatedActions.state_load_failed.connect(func(error, code): print("State failed [%s]: %s" % [code, error]))
Horizon.validatedActions.evidence_uploaded.connect(func(run_id): print("Evidence uploaded: %s" % run_id))
Horizon.validatedActions.evidence_upload_failed.connect(func(run_id, error, code): print("Evidence failed [%s]: %s" % [code, error]))
```

### Cloud Save
```gdscript
Horizon.cloudSave.data_saved.connect(func(size): print("Saved %d bytes" % size))
Horizon.cloudSave.data_loaded.connect(func(data): print("Loaded: %s" % data))
```

## Examples

### Hello horizOn

The fastest first run. `hello_horizon` connects, signs in
anonymously, submits a leaderboard score, and shows the result on
screen. Start in 3 steps:

1. Copy the `addons/horizon_sdk` folder into your project and enable the plugin in Project > Project Settings > Plugins.
2. Import your app key: Project > Tools > horizOn: Import Config.
3. Open and run `res://addons/horizon_sdk/examples/hello_horizon/hello_horizon.tscn`.

See `examples/hello_horizon/README.md` for details.

### Per-feature examples

`examples/features/` holds one small, runnable script per feature
(`auth_example.gd`, `leaderboard_example.gd`, `cloud_save_example.gd`,
`crash_reporting_example.gd`, `user_logs_example.gd`,
`remote_config_example.gd`, `news_example.gd`,
`email_sending_example.gd`, `gift_codes_example.gd`,
`feedback_example.gd`, `player_profile_example.gd`,
`validated_actions_example.gd`, `validated_state_example.gd`). Each shows the minimal flow for that feature
with error handling. Attach a script to a `Node` and run the scene to
try it. See `examples/features/README.md` for the run steps.

### Full test UI

Open the example scene to exercise every SDK endpoint from one UI:
`res://addons/horizon_sdk/examples/horizon_test_scene.tscn`

## Project Settings

You can configure the SDK via exported properties on the Horizon autoload node, or programmatically:

```gdscript
# Set log level
Horizon.setLogLevel(HorizonLogger.LogLevel.DEBUG)

# Available levels: DEBUG, INFO, WARNING, ERROR, NONE
```

## Error Handling

All async methods return success/failure indicators. Use signals for event-driven error handling:

```gdscript
Horizon.auth.signin_failed.connect(_on_signin_failed)

func _on_signin_failed(error: String):
    print("Sign in failed: %s" % error)
    # Show error to user
```

## Data Models

### HorizonUserData
```gdscript
var user = Horizon.getCurrentUser()
user.userId        # Unique user ID
user.email         # Email (empty for anonymous)
user.displayName   # Display name
user.authType      # "ANONYMOUS", "EMAIL", or "GOOGLE"
user.accessToken   # Session token
user.isAnonymous   # True if anonymous user
```

### HorizonLeaderboardEntry
```gdscript
entry.position     # Rank (1-indexed)
entry.username     # Player name
entry.score        # Score value
entry.profile      # HorizonPlayerProfileData, never null
```

### HorizonPlayerProfileData
```gdscript
profile.avatarId     # Avatar ID ("" = not set)
profile.frameId      # Frame ID ("" = not set)
profile.badges       # Array[String], 0 to 3, order kept
profile.hasAvatar()  # True if avatarId is set
profile.hasFrame()   # True if frameId is set
```

### Validated Actions models
`Horizon.validatedActions` returns Dictionaries built by these null safe models
(JSON `null` becomes "", 0 or an empty object):
```gdscript
HorizonValidatedRun           # runId, ticket, seed, leaderboardKey ("" = unbound), issuedAt, expiresAt, expiresInSeconds
HorizonValidatedSubmitResult  # accepted, runId, leaderboardKey, score, bestScore, isNewHighScore, rank, durationSeconds, state, evidence
HorizonValidatedPlayerState   # userId, day, values, getBalance(key), getValue(key), isFullyCredited(key), isPresent()
HorizonValidatedEvidenceRequest # required, runId, uploadBefore, maxBytes (filled from Part 3 on)
```

### HorizonNewsEntry
```gdscript
entry.id           # News ID
entry.title        # Title
entry.message      # Content
entry.releaseDate  # ISO 8601 date
entry.languageCode # e.g., "en"
```

## Requirements

- Godot 4.5+
- horizOn API key (get one at https://horizon.pm)

## Support

- Documentation: https://horizon.pm/quickstart
- Discord: https://discord.gg/JFmaXtguku
- Issues: https://github.com/ProjectMakersDE/horizOn-SDK-Godot/issues

## License

MIT License - Copyright (c) ProjectMakers


## Groups: explicit reviewed player commands

`Horizon.groups` returns dictionaries `{success,data,errorCode,error}` and emits
`groups_loaded`, `groups_updated`, `group_loaded`, `members_loaded`, `pending_loaded`
and `groups_failed(error,code)`. Read methods are `getGroups(user_id)`,
`getGroup(user_id,group_id)`, `getMembers(user_id,group_id,after_user_id="",limit=50)`
and `getPending(user_id,group_id)`. A page is one bounded HTTP request, with its own
revision and explicit cursor; there is no automatic page drain or polling. Restart
explicitly if a later page has another group revision. Public member displays keep
nullable names/profile IDs and exclude credentials, private profiles and activity.

```gdscript
var own: Dictionary = await Horizon.groups.getGroups(user_id)
if own.success:
    # Capture this original revision when the player confirms creation.
    var created: Dictionary = await Horizon.groups.createGroup(
        user_id, own.data.revision, "Guild", "Description", "open", {"region": "EU"})
    if created.success:
        var group: Dictionary = created.data.group
        var page: Dictionary = await Horizon.groups.getMembers(user_id, group.id)
        # Render/confirm later actions using this reviewed group revision.
        print(group.id, group.revision, page.data if page.success else page.errorCode)
```

`createGroup(user,expected_player_revision,name,description="",join_mode="open",data={})`
accepts no caller group ID. `updateGroup(user,group,expected_revision,name,description,join_mode,data)`
replaces every metadata field. Both use JSON objects (including empty `{}`) and finite
numbers. Current name, description, data-byte and data-depth policies are server
System Config values; old120/1024/2048-byte and depth16 defaults are not SDK ceilings.
Godot's independent JSON/Variant serialization boundary is1024 nested containers.
Dotted, empty and dollar-prefixed data keys and decimal data fields
remain legal. `GroupView.data` is a `HorizonGroupJsonData` value containing original
JSON text, including large integers and high-precision number lexemes; only
insignificant whitespace outside string values is removed. Pass that
value unchanged to `updateGroup` when editing other metadata. `getJson()` is
lossless; `getPreview()` creates a fresh display dictionary using Godot numbers and
may round values, so never use that preview for an unchanged roundtrip. Create/update
accept either a new Dictionary (serialized once at full engine precision) or
`HorizonGroupJsonData.fromJson(original_json)`. The wrapper has no public mutation
method; invalid JSON, duplicate keys, engine-depth overflow and nonfinite values are rejected.
Protocol revisions/counts require exact safe integer wire lexemes.

All fourteen actions begin `(user_id,group_id,expected_revision)`:

| Method | Additional arguments |
|---|---|
| `joinGroup`, `requestJoin`, `leaveGroup`, `deleteGroup` | none |
| `invitePlayer`, `removeMember`, `transferLeadership` | `target_user_id` |
| `acceptInvite`, `declineInvite`, `cancelRequest` | original `request_id` |
| `cancelInvite`, `acceptRequest`, `declineRequest` | `target_user_id`, original `request_id` |
| `setMemberRole` | `target_user_id`, `role` (`officer`/`member`) |

Every command uses exactly one transport attempt, including PUT, code-free429,
503 and timeout. It never refreshes revisions, replaces request UUIDs or creates a
new guest after failure. Read state and ask for a new explicit decision after an
uncertain result. Mutations return `{groups:MyGroupsView,group:GroupView|null}`;
`groups` is the acting player's complete replacement snapshot, never the target's.
`getCurrentGroups()` gives a deep copy and is a cached view, not authorization.
Private data is exposed only with the current session's member role; pending
metadata always strips it. Invalid or partial responses never replace the cache or
advance freshness floors. Project/host/session ABA, queued work, signout and
synchronous callbacks fence old responses. Detail revision/server-time floors survive cache
clears and remain for every observed group in the current authentication context; there is no
48-group admission ceiling. An authentication-context change resets these floors.

All eleven `limits` fields are positive Int32 System Config values:
`maxMembers`, `maxGroupsPerPlayer`, `maxInvitations`, `maxJoinRequests`, `maxDataBytes`,
`memberPageSize`, `maxPlayerInvitations`, `maxPlayerRequests`, `maxNameBytes`,
`maxDescriptionBytes`, `maxDataDepth`. Retained memberships and pending lists are
read completely after lowering policy. Legacy pending `createdAt` is nullable or absent.
An explicit member-page limit follows current server policy;50 is a request default.
Server limits and role/block checks are
authoritative. A full Inbox error stays atomic at the server and is returned for an
explicit UI decision. Sole-leader deletion cannot dismantle a nonempty group;
transfer leadership before leaving. No group currency, hidden reads or admin write
impersonation is added. Optional hosted `groups:<groupId>` realtime is only an
invalidation hint; subscribe explicitly after membership and reload HTTP after
reconnect. simpleServer supports the same REST contract and no realtime transport.

The runnable `examples/features/groups_example.gd` contains explicit create/read,
one member page, all confirmed actions and no identity/revision fallback. Native
policy and exact real loopback HTTP fixtures execute that actual sample with two
players, all20 routes, role/transfer/leave, full-Inbox refusal and uncertain command
reconciliation. These transport tests are distinct from hosted/database acceptance.
A mutation is one HTTP request; bounded read retries follow the shared transport
policy. Group/player CAS, block/profile projections and Inbox delivery are server
costs; the SDK does not multiply them through polling or automatic page loops.

### Items

`Horizon.items` exposes `getInventory`, one-page `getCatalog`, `adjustProperties`,
`setEquipped` and `discardItem`, with `{success,data,errorCode,error}` results and
explicit original instance/revision arguments. Stack templates add `stacks` to the
inventory, `setStackEquipped` and `discardStack(user_id,item_key,revision,count=1)`. Every inventory mutation sends once;
read and reconcile uncertainty explicitly. Player Values offers/receipts add
`itemRewards`/`items` with backwards-compatible empty defaults. Persist purchase IDs
before HTTP and fetch inventory explicitly after success. The executable
`examples/features/items_example.gd` and the repository README describe durable
recovery, strict integer/canonical property limits and lossless NUL-string values.

### Item Gifts

`Horizon.itemGifts` exposes `getConfig`, `getState`, `sendGift`, `submitIntent`,
`getOperation`, `getGift` and `declineGift`. A send is one POST: persist all seven
fields before it and resend the same body after uncertainty, or read it back with
`getOperation`. Offers and returns are claimed with `Horizon.inbox.claim` on the
original entry, whose `attachment.itemGift` names `giftId`, `instanceId`, `itemKey`
and `direction`. `examples/features/item_gifts_example.gd` and the repository README
describe the durable send, the identity-switch fence and the decline flow.

Only NUL-containing Groups `name`/`description` values use the existing `HorizonItemStringData` carrier; ordinary strings and the typed `updateGroup(...,name:String,description:String,...)` signature stay unchanged. Display with `getDisplayPreview()`; never roundtrip that preview. `GroupView.nameJson`/`descriptionJson` retain the complete original JSON string tokens. Persist those token strings, the reviewed revision and original data JSON, then explicitly call `updateGroupOriginalMetadata(user,group,revision,nameJson,descriptionJson,mode,data)` for a lossless metadata edit/retry. The typed String API rejects a carrier instead of silently writing a replacement character. The helper sends one attempt and never changes the saved revision or tokens. Groups tokenizes complete received strings without PCRE's fixed match budget; metadata writes strictly escape control characters.

The Groups data wrapper also compares original NUL-containing JSON keys/values losslessly: NUL and U+FFFD never prove equivalent duplicate group data. Its native dictionary preview can replace NUL or merge such keys and is display-only; always keep `getJson()` for an unchanged data roundtrip.
