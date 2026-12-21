## ============================================================
## horizOn SDK - Leaderboard Manager
## ============================================================
## Handles leaderboard operations: score submission, top entries,
## user rank, and entries around user position.
## TASK-1168: scoring periods (weekly or monthly boards). Reads take an
## optional period ("current" or "previous"), getLastPeriod() holds the
## period window of the last read, listBoards() carries each board's
## `period` info, and getReward() / claimReward() read and claim the
## rank reward or the independent contributor bonus of the previous period.
## ============================================================
class_name HorizonLeaderboard
extends RefCounted

## Signals
signal score_submitted(score: int)
signal score_submit_failed(error: String)
signal top_entries_loaded(entries: Array[HorizonLeaderboardEntry])
signal rank_loaded(entry: HorizonLeaderboardEntry)
signal around_entries_loaded(entries: Array[HorizonLeaderboardEntry])
signal boards_loaded(boards: Array[Dictionary])
## Rank rewards (TASK-1168)
signal reward_loaded(status: Dictionary)
signal reward_claimed(result: Dictionary)
signal reward_failed(error: String, code: String)

## Period of a read. PERIOD_CURRENT sends no `period` parameter.
const PERIOD_CURRENT := "current"
const PERIOD_PREVIOUS := "previous"

## Reward status values of getReward()
const REWARD_NONE := "NONE"
const REWARD_PENDING := "PENDING"
const REWARD_AVAILABLE := "AVAILABLE"
const REWARD_CLAIMED := "CLAIMED"
const REWARD_STATUSES: Array[String] = [REWARD_NONE, REWARD_PENDING, REWARD_AVAILABLE, REWARD_CLAIMED]

## Local error codes (no request is sent)
## A period other than "current" or "previous"
const ERROR_INVALID_PERIOD := "INVALID_PERIOD"
## Periods and rewards exist on named boards only (V2 board paths)
const ERROR_BOARD_KEY_REQUIRED := "BOARD_KEY_REQUIRED"
## A reward call without a player session
const ERROR_SESSION_REQUIRED := "SESSION_REQUIRED"
## A reward response that does not match the contract
const ERROR_INVALID_RESPONSE := "INVALID_RESPONSE"

## Server error codes of periods and rewards (TASK-1168)
## 404 on a period=previous read: the board has no previous period yet
const ERROR_NO_PREVIOUS_PERIOD := "NO_PREVIOUS_PERIOD"
## 404 on a claim: nothing to claim (no reward, expired or no previous period)
const ERROR_NO_REWARD := "NO_REWARD"
## 409 on a claim: the standings of the previous period are not final yet
const ERROR_REWARD_NOT_FINAL := "REWARD_NOT_FINAL"
## 409 on a claim: a parallel claim of the same reward. Retrying is safe.
const ERROR_REWARD_CONFLICT := "REWARD_CONFLICT"

## Server code of a normal submit to a "validated only" board. Such a board
## takes scores only through Horizon.validatedActions.submitValidated().
const ERROR_VALIDATED_SUBMIT_REQUIRED := "VALIDATED_SUBMIT_REQUIRED"

## Server code of a submit by a player the account banned from the board
## (403, nothing is written). Not retried.
const ERROR_PLAYER_BANNED := "PLAYER_BANNED"

## Dependencies
var _http: HorizonHttpClient
var _logger: HorizonLogger
var _auth: HorizonAuth
## Optional: adopts the player values a reward claim returns
var _values: HorizonPlayerValues

## Cache for leaderboard data
var _cache: Dictionary = {}

## Error code of the last failed call ("" after a success)
var _lastErrorCode: String = ""

## Period window of the last successful top/rank/around read ({} when none)
var _lastPeriod: Dictionary = {}


func _normalizeBoardKey(board_key: String) -> String:
	return board_key.strip_edges()


func _buildEndpoint(board_key: String, action: String) -> String:
	var normalized_board_key := _normalizeBoardKey(board_key)
	if normalized_board_key.is_empty():
		return "/api/v1/app/leaderboard/%s" % action

	return "/api/v1/app/leaderboards/%s/%s" % [normalized_board_key.uri_encode(), action]


func _buildCacheKey(board_key: String, action: String, value: int, period: String = PERIOD_CURRENT) -> String:
	var normalized_board_key := _normalizeBoardKey(board_key)
	if normalized_board_key.is_empty():
		normalized_board_key = "default"

	var key := "%s_%s_%d" % [normalized_board_key, action, value]
	return key if period == PERIOD_CURRENT else "%s_%s" % [key, period]


## Local check of a read's period: "" when the read may be sent, else the code.
func _periodError(board_key: String, period: String) -> String:
	if period != PERIOD_CURRENT and period != PERIOD_PREVIOUS:
		return ERROR_INVALID_PERIOD
	if period != PERIOD_CURRENT and _normalizeBoardKey(board_key).is_empty():
		return ERROR_BOARD_KEY_REQUIRED
	return ""


## Query suffix of a read's period: nothing for the current period.
static func _periodParam(period: String) -> String:
	return "" if period == PERIOD_CURRENT else "&period=%s" % period


## Initialize the leaderboard manager.
## @param http HTTP client instance
## @param logger Logger instance
## @param auth Auth manager instance
## @param values Optional player values manager; a reward claim updates its state
func initialize(http: HorizonHttpClient, logger: HorizonLogger, auth: HorizonAuth, values: HorizonPlayerValues = null) -> void:
	_http = http
	_logger = logger
	_auth = auth
	_values = values
	_logger.info("Leaderboard manager initialized")


## Submit a score to the leaderboard.
## Score is only updated if it's higher than the previous best.
## A board with validatedOnly rejects this call with 403 and
## getLastErrorCode() == "VALIDATED_SUBMIT_REQUIRED" (not retried).
## A player banned from the board gets 403 and "PLAYER_BANNED" (not retried).
## @param score Score value (must be positive)
## @param board_key Optional board key for multi-board leaderboards
## @return True if submission succeeded
func submitScore(score: int, board_key: String = "") -> bool:
	if not _auth.isSignedIn():
		_logger.error("User must be signed in to submit score")
		_lastErrorCode = "SESSION_REQUIRED"
		score_submit_failed.emit("User must be signed in")
		return false

	var user := _auth.getCurrentUser()

	var request := {
		"userId": user.userId,
		"score": score
	}
	var normalized_board_key := _normalizeBoardKey(board_key)
	if not normalized_board_key.is_empty():
		request["leaderboardKey"] = normalized_board_key

	var response := await _http.postAsync(_buildEndpoint(normalized_board_key, "submit"), request, true)

	if response.isSuccess:
		_logger.info("Score submitted: %d" % score)
		_lastErrorCode = ""
		# Invalidate cache
		_cache.clear()
		score_submitted.emit(score)
		return true

	_lastErrorCode = _errorCodeOf(response)
	if _lastErrorCode == ERROR_VALIDATED_SUBMIT_REQUIRED:
		_logger.error("Score submission refused: board '%s' accepts validated runs only (use Horizon.validatedActions)" % ("default" if normalized_board_key.is_empty() else normalized_board_key))
	elif _lastErrorCode == ERROR_PLAYER_BANNED:
		_logger.error("Score submission refused: the player is banned from board '%s'" % ("default" if normalized_board_key.is_empty() else normalized_board_key))
	else:
		_logger.error("Score submission failed [%s]: %s" % [_lastErrorCode, response.error])
	score_submit_failed.emit(response.error)
	return false


## Error code of the last failed call (submit, top, rank, around, reward):
## the server `code` (e.g. "VALIDATED_SUBMIT_REQUIRED" for a validated only
## board, "PLAYER_BANNED" for a player banned from the board,
## "NO_PREVIOUS_PERIOD", "NO_REWARD", "REWARD_NOT_FINAL", "REWARD_CONFLICT"),
## a local code ("SESSION_REQUIRED" when nobody is signed in,
## "INVALID_PERIOD", "BOARD_KEY_REQUIRED", "INVALID_RESPONSE"), or the SDK
## error name derived from the HTTP status (e.g. "API_RATE_LIMITED",
## "NETWORK_ERROR").
## @return The code, or "" after a successful call
func getLastErrorCode() -> String:
	return _lastErrorCode


## Get top entries from the leaderboard.
## @param limit Number of entries to retrieve (max 100)
## @param use_cache Whether to use cached data if available
## @param board_key Optional board key for multi-board leaderboards
## @param period PERIOD_CURRENT (default) or PERIOD_PREVIOUS (named boards only;
##        a board without a previous period fails with NO_PREVIOUS_PERIOD)
## @return Array of leaderboard entries, or empty array if failed.
##         getLastPeriod() holds the period window of the response.
func getTop(limit: int = 10, use_cache: bool = true, board_key: String = "", period: String = PERIOD_CURRENT) -> Array[HorizonLeaderboardEntry]:
	if not _auth.isSignedIn():
		_logger.error("User must be signed in to get leaderboard")
		_lastErrorCode = ERROR_SESSION_REQUIRED
		return []
	if not _acceptPeriod(board_key, period):
		return []

	if limit > 100:
		_logger.warning("Limit capped at 100 entries")
		limit = 100

	# Check cache
	var cacheKey := _buildCacheKey(board_key, "top", limit, period)
	if use_cache and _cache.has(cacheKey):
		_logger.debug("Cache hit: %s" % cacheKey)
		return _fromCache(cacheKey)

	var user := _auth.getCurrentUser()
	var endpoint := "%s?userId=%s&limit=%d%s" % [_buildEndpoint(board_key, "top"), user.userId, limit, _periodParam(period)]

	var response := await _http.getAsync(endpoint)

	if response.isSuccess and response.data is Dictionary:
		var entriesData: Array = response.data.get("entries", [])
		var entries := HorizonLeaderboardEntry.fromArray(entriesData)
		_acceptRead(response.data)

		# Cache results
		_cache[cacheKey] = {"entries": entries, "period": _lastPeriod.duplicate()}

		_logger.info("Loaded top %d entries" % entries.size())
		top_entries_loaded.emit(entries)
		return entries

	_failRead(response, "Failed to get top leaderboard entries")
	return []


## Get the current user's rank in the leaderboard.
## @param board_key Optional board key for multi-board leaderboards
## @param period PERIOD_CURRENT (default) or PERIOD_PREVIOUS (named boards only)
## @return Leaderboard entry with user's rank, or null if failed.
##         getLastPeriod() holds the period window of the response.
func getRank(board_key: String = "", period: String = PERIOD_CURRENT) -> HorizonLeaderboardEntry:
	if not _auth.isSignedIn():
		_logger.error("User must be signed in to get rank")
		_lastErrorCode = ERROR_SESSION_REQUIRED
		return null
	if not _acceptPeriod(board_key, period):
		return null

	var user := _auth.getCurrentUser()
	var endpoint := "%s?userId=%s%s" % [_buildEndpoint(board_key, "rank"), user.userId, _periodParam(period)]

	var response := await _http.getAsync(endpoint)

	if response.isSuccess and response.data is Dictionary:
		var entry := HorizonLeaderboardEntry.fromDict(response.data)
		_acceptRead(response.data)
		_logger.info("User rank: %d (Score: %d)" % [entry.position, entry.score])
		rank_loaded.emit(entry)
		return entry

	_failRead(response, "Failed to get rank")
	return null


## Get leaderboard entries around the current user's position.
## @param range_count Number of entries before and after the user
## @param use_cache Whether to use cached data if available
## @param board_key Optional board key for multi-board leaderboards
## @param period PERIOD_CURRENT (default) or PERIOD_PREVIOUS (named boards only)
## @return Array of leaderboard entries, or empty array if failed.
##         getLastPeriod() holds the period window of the response.
func getAround(range_count: int = 10, use_cache: bool = true, board_key: String = "", period: String = PERIOD_CURRENT) -> Array[HorizonLeaderboardEntry]:
	if not _auth.isSignedIn():
		_logger.error("User must be signed in to get leaderboard")
		_lastErrorCode = ERROR_SESSION_REQUIRED
		return []
	if not _acceptPeriod(board_key, period):
		return []

	# Check cache
	var cacheKey := _buildCacheKey(board_key, "around", range_count, period)
	if use_cache and _cache.has(cacheKey):
		_logger.debug("Cache hit: %s" % cacheKey)
		return _fromCache(cacheKey)

	var user := _auth.getCurrentUser()
	var endpoint := "%s?userId=%s&range=%d%s" % [_buildEndpoint(board_key, "around"), user.userId, range_count, _periodParam(period)]

	var response := await _http.getAsync(endpoint)

	if response.isSuccess and response.data is Dictionary:
		var entriesData: Array = response.data.get("entries", [])
		var entries := HorizonLeaderboardEntry.fromArray(entriesData)
		_acceptRead(response.data)

		# Cache results
		_cache[cacheKey] = {"entries": entries, "period": _lastPeriod.duplicate()}

		_logger.info("Loaded %d entries around user" % entries.size())
		around_entries_loaded.emit(entries)
		return entries

	_failRead(response, "Failed to get leaderboard entries around user")
	return []


## Period window of the last successful getTop(), getRank() or getAround()
## (also served from the cache): {"start": String or null, "end": String or null},
## ISO-8601 UTC. `start` null means since the schedule began, `end` null means
## no end. {} for a board that never had a schedule.
## @return A copy of the window
func getLastPeriod() -> Dictionary:
	return _lastPeriod.duplicate()


func _acceptPeriod(board_key: String, period: String) -> bool:
	var code := _periodError(board_key, period)
	if code.is_empty():
		return true
	_lastErrorCode = code
	_lastPeriod = {}
	_logger.error("Leaderboard read refused [%s]: period '%s' needs a named board and must be current or previous" % [code, period])
	return false


func _acceptRead(data: Dictionary) -> void:
	_lastErrorCode = ""
	_lastPeriod = normalizePeriodWindow(data.get("period"))


func _failRead(response: HorizonNetworkResponse, message: String) -> void:
	_lastErrorCode = _errorCodeOf(response)
	_lastPeriod = {}
	if _lastErrorCode == ERROR_NO_PREVIOUS_PERIOD:
		_logger.warning("%s: the board has no previous period yet" % message)
	else:
		_logger.error("%s [%s]: %s" % [message, _lastErrorCode, response.error])


func _fromCache(cache_key: String) -> Array[HorizonLeaderboardEntry]:
	var cached: Variant = _cache[cache_key]
	var entries: Array[HorizonLeaderboardEntry] = []
	if cached is Dictionary:
		entries.assign(cached.get("entries", []))
		_lastPeriod = cached.get("period", {}).duplicate()
	elif cached is Array:
		entries.assign(cached)
	_lastErrorCode = ""
	return entries


## List available leaderboard boards for this app.
## Every board has `validatedOnly` (bool, false when the server omits it):
## such a board takes scores only through Horizon.validatedActions.
## Every board also has `period` (TASK-1168), {} for a board that never had a
## schedule, else normalized by normalizeBoardPeriod(): type, weekday,
## monthDay, hour, current, previous (with finalAt, standingsFinal), rewards,
## previousRewards, nextRewards and tieRule.
## scoreMode defaults to BEST. On SUM boards submit only the current run.
## previousResult holds settled progress, or {} before settlement.
## @return Array of board dictionaries, or empty array if failed
func listBoards() -> Array[Dictionary]:
	var response := await _http.getAsync("/api/v1/app/leaderboards")

	if response.isSuccess and response.data is Dictionary:
		var board_data: Array = response.data.get("boards", [])
		var boards: Array[Dictionary] = []
		for board in board_data:
			if board is Dictionary:
				var validated_only: Variant = board.get("validatedOnly")
				board["validatedOnly"] = validated_only if validated_only is bool else false
				board["period"] = normalizeBoardPeriod(board.get("period"))
				if not board.get("scoreMode") is String or board.scoreMode.is_empty():
					board["scoreMode"] = "BEST"
				board["previousResult"] = _periodResult(board.get("previousResult"))
				boards.append(board)

		_logger.info("Loaded %d leaderboard boards" % boards.size())
		boards_loaded.emit(boards)
		return boards

	_logger.error("Failed to list leaderboard boards: %s" % response.error)
	return []


## Godot decodes JSON numbers as floats. Keep the fractional average and nullable next value.
static func _periodResult(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var result := {}
	for key: String in ["startValue", "total", "participants", "highest", "durationSeconds", "elapsedSeconds", "nextValue"]:
		result[key] = _optInt(raw.get(key))
	var average: Variant = raw.get("average")
	result["average"] = float(average) if average is float or average is int else 0.0
	result["goalAt"] = _optString(raw.get("goalAt"))
	result["error"] = _optString(raw.get("error"))
	return result


## ===== PREVIOUS PERIOD REWARDS =====

## Reward of the previous period for the signed-in player. Needs a player
## session (Authorization: Bearer).
## @param board_key Board key of a board with a period
## @param community Select the contributor bonus even if the player has no rank.
## @return {"success", "data", "errorCode", "error"}; `data` is the status:
##         status (NONE, PENDING, AVAILABLE, CLAIMED), rank (0 when none),
##         values ([{key, amount}]), finalAt (PENDING: when the standings
##         become final), claimableUntil (AVAILABLE), claimedAt (CLAIMED) and
##         period ({start, end, finalAt, standingsFinal} or {}). Absent times are null.
func getReward(board_key: String, community: bool = false) -> Dictionary:
	var precheck := _rewardPrecheck(board_key)
	if not precheck.is_empty():
		return _failReward(precheck, "")
	var user_id := _auth.getCurrentUser().userId
	var endpoint := "%s?userId=%s" % [_buildEndpoint(board_key, "reward"), user_id.uri_encode()]
	if community:
		endpoint += "&community=true"
	var response := await _http.getAsync(endpoint, true)
	if not response.isSuccess:
		return _failReward(_errorCodeOf(response), response.error)
	var status := normalizeRewardStatus(response.data) if HorizonInbox._safeJson(response.rawBody) else {}
	if status.is_empty():
		return _failReward(ERROR_INVALID_RESPONSE, "")
	_lastErrorCode = ""
	_logger.info("Leaderboard reward of '%s': %s" % [_normalizeBoardKey(board_key), status.status])
	reward_loaded.emit(status.duplicate(true))
	return {"success": true, "data": status, "errorCode": "", "error": ""}


## Claim the reward of the previous period. The server decides rank and
## amounts; the client sends only the player. A repeat claim answers with
## alreadyClaimed true and credits nothing, so a retry (also after a timeout,
## REWARD_CONFLICT or a rate limit, see isRewardRetryable()) is safe.
## Failures: NO_REWARD (404), REWARD_NOT_FINAL (409), REWARD_CONFLICT (409),
## API_RATE_LIMITED (429, after the HTTP client's own retries).
## @param board_key Board key of a board with a period
## @param community Select the contributor bonus even if the player has no rank.
## @return {"success", "data", "errorCode", "error"}; `data` holds reward
##         (the status, see getReward()), alreadyClaimed and playerValues (the
##         complete player values after the claim; Horizon.playerValues adopts it)
##         and playerValuesApplied. The claim succeeded whenever success is true.
##         playerValuesApplied false means the local player values changed in
##         flight (other user, newer state) and were not updated: reload them.
func claimReward(board_key: String, community: bool = false) -> Dictionary:
	var precheck := _rewardPrecheck(board_key)
	if not precheck.is_empty():
		return _failReward(precheck, "")
	var user_id := _auth.getCurrentUser().userId
	var endpoint := _buildEndpoint(board_key, "reward/claim")
	if community:
		endpoint += "?community=true"
	var response := await _http.postAsync(endpoint, {"userId": user_id}, true)
	if not response.isSuccess:
		return _failReward(_errorCodeOf(response), response.error)
	var raw: Variant = response.data
	if not raw is Dictionary or not HorizonInbox._safeJson(response.rawBody) or typeof(raw.get("alreadyClaimed")) != TYPE_BOOL:
		return _failReward(ERROR_INVALID_RESPONSE, "")
	var reward := normalizeRewardStatus(raw.get("reward"))
	if reward.is_empty():
		return _failReward(ERROR_INVALID_RESPONSE, "")
	var values: Variant = raw.get("playerValues")
	var player_values: Dictionary = values.duplicate(true) if values is Dictionary else {}
	var applied := false
	if values is Dictionary and _values != null and _values.acceptServerState(user_id, values):
		player_values = _values.getCurrentState()
		applied = true
	elif _values != null:
		_logger.warning("Leaderboard reward claimed, but the local player values were not updated (reload them)")
	var result := {"reward": reward, "alreadyClaimed": raw.alreadyClaimed, "playerValues": player_values, "playerValuesApplied": applied}
	_lastErrorCode = ""
	_logger.info("Leaderboard reward of '%s' %s" % [_normalizeBoardKey(board_key), "was already claimed" if raw.alreadyClaimed else "claimed"])
	reward_claimed.emit(result.duplicate(true))
	return {"success": true, "data": result, "errorCode": "", "error": ""}


## True for the reward codes after which the same claim may be sent again.
## @param code errorCode of a failed claimReward()
static func isRewardRetryable(code: String) -> bool:
	return code in [ERROR_REWARD_CONFLICT, "API_RATE_LIMITED", "NETWORK_ERROR", "API_SERVER_ERROR"]


func _rewardPrecheck(board_key: String) -> String:
	if _normalizeBoardKey(board_key).is_empty():
		return ERROR_BOARD_KEY_REQUIRED
	var user := _auth.getCurrentUser()
	if user == null or not _auth.isSignedIn() or _http.sessionToken.is_empty():
		return ERROR_SESSION_REQUIRED
	return ""


func _failReward(code: String, message: String) -> Dictionary:
	_lastErrorCode = code
	var error := message if not message.is_empty() else code
	if code == ERROR_REWARD_NOT_FINAL or code == ERROR_NO_REWARD:
		_logger.warning("Leaderboard reward [%s]: %s" % [code, error])
	else:
		_logger.error("Leaderboard reward failed [%s]: %s" % [code, error])
	reward_failed.emit(error, code)
	return {"success": false, "data": {}, "errorCode": code, "error": error}


## Period window {start, end} with String or null values, {} when absent.
static func normalizePeriodWindow(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	return {"start": _optString(raw.get("start")), "end": _optString(raw.get("end"))}


## Previous period window: {start, end, finalAt, standingsFinal}, {} when absent.
static func normalizePreviousWindow(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var result := normalizePeriodWindow(raw)
	result["finalAt"] = _optString(raw.get("finalAt"))
	var standings_final: Variant = raw.get("standingsFinal")
	result["standingsFinal"] = standings_final if standings_final is bool else false
	return result


## Period info of a board from listBoards(), {} for a board without schedule.
## type (CONTINUOUS, WEEKLY, MONTHLY), weekday (1..7, Monday 1), monthDay
## (0..28, 0 is the last day), hour (0..23 UTC), each null when not set;
## current and previous windows; rewards, previousRewards and nextRewards
## as [{from, to, values: [{key, amount}]}]; tieRule (SHARED_RANK).
static func normalizeBoardPeriod(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var tie_rule: Variant = raw.get("tieRule")
	return {
		"type": raw.get("type") if raw.get("type") is String else "",
		"weekday": _optInt(raw.get("weekday")),
		"monthDay": _optInt(raw.get("monthDay")),
		"hour": _optInt(raw.get("hour")),
		"current": normalizePeriodWindow(raw.get("current")),
		"previous": normalizePreviousWindow(raw.get("previous")),
		"rewards": _normalizeTiers(raw.get("rewards")),
		"previousRewards": _normalizeTiers(raw.get("previousRewards")),
		"nextRewards": _normalizeTiers(raw.get("nextRewards")),
		"tieRule": tie_rule if tie_rule is String else "SHARED_RANK",
	}


## Reward status of getReward(), {} when the status is not one of REWARD_STATUSES.
static func normalizeRewardStatus(raw: Variant) -> Dictionary:
	if not raw is Dictionary or not raw.get("status") is String or not raw.status in REWARD_STATUSES:
		return {}
	var rank: Variant = _optInt(raw.get("rank"))
	return {
		"status": raw.status,
		"rank": rank if rank != null else 0,
		"values": _normalizeValues(raw.get("values")),
		"finalAt": _optString(raw.get("finalAt")),
		"claimableUntil": _optString(raw.get("claimableUntil")),
		"claimedAt": _optString(raw.get("claimedAt")),
		"period": normalizePreviousWindow(raw.get("period")),
	}


static func _normalizeTiers(raw: Variant) -> Array:
	var tiers: Array = []
	if not raw is Array:
		return tiers
	for tier: Variant in raw:
		if tier is Dictionary and _optInt(tier.get("from")) != null and _optInt(tier.get("to")) != null:
			tiers.append({"from": _optInt(tier.from), "to": _optInt(tier.to), "values": _normalizeValues(tier.get("values"))})
	return tiers


static func _normalizeValues(raw: Variant) -> Array:
	var values: Array = []
	if not raw is Array:
		return values
	for value: Variant in raw:
		if value is Dictionary and value.get("key") is String and _optInt(value.get("amount")) != null:
			values.append({"key": value.key, "amount": _optInt(value.amount)})
	return values


static func _optString(value: Variant) -> Variant:
	return value if value is String else null


## Whole JSON number as int, null otherwise (Godot parses JSON numbers as float).
static func _optInt(value: Variant) -> Variant:
	if value is int:
		return value
	if value is float and is_finite(value) and value == floorf(value):
		return int(value)
	return null


## Server `code` when present, otherwise the SDK error name from the HTTP status.
func _errorCodeOf(response: HorizonNetworkResponse) -> String:
	if not response.serverCode.is_empty():
		return response.serverCode
	var key: Variant = HorizonErrorCodes.ErrorCode.find_key(response.errorCode)
	return str(key) if key != null else "UNKNOWN"


## Clear the leaderboard cache.
func clearCache() -> void:
	_cache.clear()
	_logger.info("Leaderboard cache cleared")
