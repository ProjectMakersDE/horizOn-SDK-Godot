## ============================================================
## horizOn SDK - Validated Actions Manager
## ============================================================
## Server-checked runs. startRun() gets a single-use ticket with a
## server seed; the game seeds its deterministic randomness with it
## and records an input log. submitValidated() sends the score and
## the SHA-256 of the log; the server checks ticket and the rules of
## the API key before it writes anything. All calls need a player
## session (Authorization: Bearer).
##
## Part 1 (TASK-883): run lifecycle, hash helper, error codes.
## Part 2 (TASK-887): server-owned player state. `earned` of a submit
## credits or spends values, getState() reads them, the submit result
## carries the `state` after the run, getCurrentState() caches it.
## Part 3 (TASK-888): evidence. When the submit result carries
## `evidence.required`, the raw input log is uploaded (automatically
## after submitValidated(), by hand with uploadEvidence() after
## submitValidatedWithHash()). A player banned from the board gets
## 403 PLAYER_BANNED. See the "PART 2" and "PART 3" markers below.
## TASK-911: startRun() takes an optional run start context (versions,
## content digest, initial state); the submit result carries `sus` (an
## accepted run that crossed a soft threshold, kept for review).
## ============================================================
class_name HorizonValidatedActions
extends RefCounted

## Signals (Part 1)
signal run_started(run: Dictionary)
signal run_start_failed(error: String, code: String)
signal run_submitted(result: Dictionary)
signal run_submit_failed(error: String, code: String)

## Signals (Part 2)
signal state_loaded(state: Dictionary)
signal state_load_failed(error: String, code: String)

## Signals (Part 3)
signal evidence_uploaded(run_id: String)
signal evidence_upload_failed(run_id: String, error: String, code: String)

## Endpoints
const ENDPOINT_RUNS := "/api/v1/app/validated-actions/runs"
const ENDPOINT_SUBMIT := "/api/v1/app/validated-actions/submit"
const ENDPOINT_STATE := "/api/v1/app/validated-actions/state"
## Evidence upload, %s is the run ID: PUT /api/v1/app/validated-actions/runs/{runId}/evidence
const ENDPOINT_EVIDENCE := "/api/v1/app/validated-actions/runs/%s/evidence"

## Length of a SHA-256 hex digest
const INPUT_LOG_HASH_LENGTH := 64
const HEX_DIGITS := "0123456789abcdefABCDEF"

## Local error codes (no request is sent)
const ERROR_SESSION_REQUIRED := "SESSION_REQUIRED"
const ERROR_NO_ACTIVE_RUN := "NO_ACTIVE_RUN"
const ERROR_INVALID_INPUT_LOG_HASH := "INVALID_INPUT_LOG_HASH"
## A 404 without `code`: the backend has no Validated Actions (e.g. simpleServer)
const ERROR_NOT_SUPPORTED := "NOT_SUPPORTED"
## uploadEvidence() without a run ID
const ERROR_INVALID_RUN_ID := "INVALID_RUN_ID"
## uploadEvidence() with an empty log (the server requires a non-empty `log`)
const ERROR_EMPTY_INPUT_LOG := "EMPTY_INPUT_LOG"
## startRun() with a context whose content_digest is set but not 64 hex characters
const ERROR_INVALID_CONTENT_DIGEST := "INVALID_CONTENT_DIGEST"

## Server error codes (`code` of the error body), Part 1
const ERROR_SESSION_FORBIDDEN := "SESSION_FORBIDDEN"
const ERROR_PLAYER_NOT_FOUND := "PLAYER_NOT_FOUND"
const ERROR_LEADERBOARD_NOT_FOUND := "LEADERBOARD_NOT_FOUND"
const ERROR_SCORE_REQUIRED := "SCORE_REQUIRED"
const ERROR_PLAYER_NAME_REQUIRED := "PLAYER_NAME_REQUIRED"
const ERROR_TICKET_INVALID := "TICKET_INVALID"
const ERROR_TICKET_EXPIRED := "TICKET_EXPIRED"
const ERROR_TICKET_FOREIGN := "TICKET_FOREIGN"
const ERROR_TICKET_CONSUMED := "TICKET_CONSUMED"
const ERROR_LEADERBOARD_MISMATCH := "LEADERBOARD_MISMATCH"
const ERROR_STAGE_REQUIRED := "STAGE_REQUIRED"
const ERROR_STAGE_UNKNOWN := "STAGE_UNKNOWN"
const ERROR_SCORE_ABOVE_MAX := "SCORE_ABOVE_MAX"
const ERROR_SCORE_BELOW_MIN := "SCORE_BELOW_MIN"
const ERROR_STAGE_SCORE_ABOVE_MAX := "STAGE_SCORE_ABOVE_MAX"
const ERROR_STAGE_SCORE_BELOW_MIN := "STAGE_SCORE_BELOW_MIN"
const ERROR_DURATION_TOO_SHORT := "DURATION_TOO_SHORT"
const ERROR_SCORE_RATE_TOO_HIGH := "SCORE_RATE_TOO_HIGH"
const ERROR_SCORE_LIMIT_REACHED := "SCORE_LIMIT_REACHED"
const ERROR_RUN_RATE_LIMITED := "RUN_RATE_LIMITED"
const ERROR_RUN_CAPACITY_REACHED := "RUN_CAPACITY_REACHED"
const ERROR_VALIDATED_ACTIONS_UNAVAILABLE := "VALIDATED_ACTIONS_UNAVAILABLE"
## Normal leaderboard submit to a "validated only" board (see HorizonLeaderboard)
const ERROR_VALIDATED_SUBMIT_REQUIRED := "VALIDATED_SUBMIT_REQUIRED"

## Server error codes, Part 2 (422 on submit, the ticket is used up)
## An `earned` key the rules do not define (also when they define no values)
const ERROR_UNKNOWN_VALUE_KEY := "UNKNOWN_VALUE_KEY"
## A key twice in `earned`
const ERROR_DUPLICATE_VALUE_KEY := "DUPLICATE_VALUE_KEY"
## Amount above `maxPerRun` of the value
const ERROR_EARNED_ABOVE_MAX := "EARNED_ABOVE_MAX"
## Amount below `minPerRun` of the value
const ERROR_EARNED_BELOW_MIN := "EARNED_BELOW_MIN"
## A spend larger than the balance
const ERROR_INSUFFICIENT_BALANCE := "INSUFFICIENT_BALANCE"

## Server error codes, Part 3
## 403 on both submit paths: the player is banned from the target board.
## The validated submit checks it before the ticket is consumed, so the run stays.
const ERROR_PLAYER_BANNED := "PLAYER_BANNED"
## 400: `log` is not standard base64 (final)
const ERROR_EVIDENCE_INVALID_ENCODING := "EVIDENCE_INVALID_ENCODING"
## 404: no evidence request for this run and player (final)
const ERROR_EVIDENCE_NOT_REQUESTED := "EVIDENCE_NOT_REQUESTED"
## 409: the log of this run is already stored (final)
const ERROR_EVIDENCE_ALREADY_UPLOADED := "EVIDENCE_ALREADY_UPLOADED"
## 410: the upload window (24 h) has passed (final)
const ERROR_EVIDENCE_EXPIRED := "EVIDENCE_EXPIRED"
## 413: the decoded log is larger than `evidence.maxBytes` (final)
const ERROR_EVIDENCE_TOO_LARGE := "EVIDENCE_TOO_LARGE"
## 422: SHA-256 of the log differs from the run's inputLogHash. The request
## stays open until the window ends: upload the correct bytes again.
const ERROR_EVIDENCE_HASH_MISMATCH := "EVIDENCE_HASH_MISMATCH"

## Server error codes of scoring periods (TASK-1168)
## 409 on submit: the standings of the run's period are already final. The
## run is over (cleared); a retry cannot succeed.
const ERROR_PERIOD_CLOSED := "PERIOD_CLOSED"
## Retry the same ticket following these temporary 409 responses.
const ERROR_SETTLEMENT_PENDING := "SETTLEMENT_PENDING"
const ERROR_PERIOD_CONFLICT := "PERIOD_CONFLICT"
## Final contribution rejections (422).
const ERROR_CONTRIBUTION_LIMIT := "CONTRIBUTION_LIMIT"
const ERROR_INVALID_CONTRIBUTION := "INVALID_CONTRIBUTION"
const ERROR_OBJECT_LIMIT_REACHED := "OBJECT_LIMIT_REACHED"
const ERROR_INVALID_OBJECT_TARGET := "INVALID_OBJECT_TARGET"
const ERROR_SCORE_BOUND_REQUIRED := "SCORE_BOUND_REQUIRED"

## Server error codes of the run start context (TASK-911), the run is not started
## 400: `context.initialState` is not standard base64 (final)
const ERROR_INITIAL_STATE_INVALID_ENCODING := "INITIAL_STATE_INVALID_ENCODING"
## 413: the decoded initial state is larger than the game's evidenceMaxBytes (final)
const ERROR_INITIAL_STATE_TOO_LARGE := "INITIAL_STATE_TOO_LARGE"

## Run start context (TASK-911): String keys of the context Dictionary and
## their JSON field names. `initial_state` (PackedByteArray) is handled apart.
const RUN_CONTEXT_STRING_FIELDS := {
	"game_version": "gameVersion",
	"content_version": "contentVersion",
	"simulation_version": "simulationVersion",
	"replay_format_version": "replayFormatVersion",
	"content_digest": "contentDigest",
}

## Most `earned` entries the server takes per run (more is a 400)
const MAX_EARNED_ENTRIES := 64

## Upload the input log right away when a submit result requests evidence
## (`evidence.required`) and the raw log bytes are known, i.e. after
## submitValidated(). Off: call uploadEvidence() yourself.
var auto_upload_evidence: bool = true

## Run start context used by startRun() when the call passes none ({}), for
## example {"game_version": "1.4.2", "content_version": "levels-7"}. Same keys
## as the `context` argument of startRun(). Not merged: a context passed to
## startRun() replaces it completely. {} (default) sends no context.
var default_run_context: Dictionary = {}

## Dependencies
var _http: HorizonHttpClient
var _logger: HorizonLogger
var _auth: HorizonAuth
var _leaderboard: HorizonLeaderboard

## State
var _currentRun: Dictionary = {}
## Generic and match-bound starts share one monotonically owned in-flight lease.
var _runStartSerial: int = 0
var _runStartLease: int = 0
var _currentRunIsMatch: bool = false
var _currentRunMatchId: String = ""
var _currentRunMatchRevision: int = 0
var _currentRunMatchProject: String = ""
var _currentRunUserId: String = ""
var _lastErrorCode: String = ""
## Code of the last evidence upload, automatic or manual (Part 3)
var _lastEvidenceErrorCode: String = ""
## Last known server-owned state (Part 2), null until loaded
var _currentState: HorizonValidatedPlayerState = null


## Initialize the validated actions manager.
## @param http HTTP client instance
## @param logger Logger instance
## @param auth Auth manager instance
func initialize(http: HorizonHttpClient, logger: HorizonLogger, auth: HorizonAuth) -> void:
	_http = http
	_logger = logger
	_auth = auth

	# Ticket and cached state belong to one player: drop them on sign-out and
	# when another player signs in.
	_auth.signout_completed.connect(_onSignedOut)
	_auth.signin_completed.connect(_onPlayerChanged)
	_auth.signup_completed.connect(_onPlayerChanged)

	_logger.info("Validated actions manager initialized")


## Set the leaderboard manager whose cache is cleared after an accepted run with a board.
## @param leaderboard Leaderboard manager instance
func setLeaderboard(leaderboard: HorizonLeaderboard) -> void:
	_leaderboard = leaderboard


# ===== PART 1: RUN LIFECYCLE =====

## Start a validated run and keep it as the current run.
## Sends POST /api/v1/app/validated-actions/runs.
## Seed the game's randomness with run["seed"] and record the input log.
## @param leaderboard_key Board to bind the ticket to, "" for an unbound run
## @param context [TASK-911] Optional run start context, every key optional:
##        "game_version", "content_version", "simulation_version",
##        "replay_format_version" (String, at most 64 printable ASCII
##        characters), "content_digest" (String, SHA-256 of the game content
##        as 64 hex characters, e.g. computeInputLogHash(content_bytes)) and
##        "initial_state" (PackedByteArray, the bytes the simulation starts
##        from, sent as base64). The server binds it to the run and keeps it
##        with a sus run. {} uses default_run_context; empty values are not
##        sent, and a context without any value is not sent at all.
## @return The run (runId, ticket, seed, leaderboardKey, issuedAt, expiresAt,
##         expiresInSeconds), or {} on failure (then getLastErrorCode() is set,
##         e.g. INVALID_CONTENT_DIGEST locally, INITIAL_STATE_TOO_LARGE or
##         INITIAL_STATE_INVALID_ENCODING from the server)
func startRun(leaderboard_key: String = "", context: Dictionary = {}) -> Dictionary:
	if not _hasSession():
		return _fail("User must be signed in to start a validated run", ERROR_SESSION_REQUIRED, false)

	var runContext := buildRunContext(context if not context.is_empty() else default_run_context)
	if runContext.has(ERROR_INVALID_CONTENT_DIGEST):
		return _fail("The content digest must be 64 hex characters (SHA-256)", ERROR_INVALID_CONTENT_DIGEST, false)

	var user := _auth.getCurrentUser()
	var request := {"userId": user.userId}
	var boardKey := leaderboard_key.strip_edges()
	if not boardKey.is_empty():
		request["leaderboardKey"] = boardKey
	if not runContext.is_empty():
		request["context"] = runContext

	if _currentRunIsMatch and not _currentRun.is_empty():
		return _fail("Discard or submit the active match run before a new run", "RUN_IN_PROGRESS", false)
	var lease: int = _claimRunStart()
	if lease == 0:
		return _fail("A run start is already in progress", "RUN_IN_PROGRESS", false)
	var response := await _http.postAsync(ENDPOINT_RUNS, request, true)

	if response.isSuccess and response.data is Dictionary:
		var run := HorizonValidatedRun.fromDict(response.data).toDict()
		_currentRun = run.duplicate(true)
		_currentRunIsMatch = false
		_currentRunUserId = user.userId
		_lastErrorCode = ""
		_logger.info("Validated run started: %s" % run["runId"])
		run_started.emit(run)
		_releaseRunStart(lease)
		return run

	var failure: Dictionary = _fail(_errorMessage(response, "Failed to start validated run"), _errorCodeOf(response), false)
	_releaseRunStart(lease)
	return failure


## Internal cooperation with the match manager. Auth changes never unlock an older request's lease.
func _claimRunStart() -> int:
	if _runStartLease != 0: return 0
	_runStartSerial += 1
	_runStartLease = _runStartSerial
	return _runStartLease

func _releaseRunStart(lease: int) -> void:
	if lease != 0 and lease == _runStartLease: _runStartLease = 0

## Only a strictly parsed, same-context match response enters the existing submit/evidence flow.
func _acceptMatchRun(run: Dictionary, user_id: String, generation: int, lease: int, match_id: String, final_revision: int) -> bool:
	if lease == 0 or _runStartLease != lease or generation != _http.getContextGeneration() or not _isCurrentPlayer(user_id) or _auth.getCurrentUser().accessToken != _http.sessionToken: return false
	if _currentRunIsMatch and (_currentRunMatchId != match_id or _currentRunMatchRevision != final_revision or _currentRunMatchProject != _http.apiKey): return false
	if not _currentRun.is_empty():
		for field: String in ["runId", "seed", "leaderboardKey", "issuedAt", "expiresAt"]:
			if _currentRun.get(field) != run[field]: return false
	_currentRun = run.duplicate(true)
	_currentRunIsMatch = true
	_currentRunMatchId = match_id
	_currentRunMatchRevision = final_revision
	_currentRunMatchProject = _http.apiKey
	_currentRunUserId = user_id
	_lastErrorCode = ""
	run_started.emit(run.duplicate(true))
	return true


## An explicit terminal original-intent ACK may retire only this adopted match run.
## This never releases an in-flight start lease or touches a foreign/general run.
func _retireMatchRun(user_id: String, match_id: String, final_revision: int, generation: int) -> bool:
	if generation != _http.getContextGeneration() or not _hasSession() or not _isCurrentPlayer(user_id) or _auth.getCurrentUser().accessToken != _http.sessionToken: return false
	if not _currentRunIsMatch or _currentRunMatchId != match_id or _currentRunMatchRevision != final_revision or _currentRunMatchProject != _http.apiKey: return false
	discardRun()
	return true


## Submit the result of the current run. Hashes the input log (SHA-256)
## and sends POST /api/v1/app/validated-actions/submit with the current ticket.
## @param score Score for this run, including score-based object changes without a board.
## @param input_log Raw input log bytes of the run
## @param stage Stage key for stage rules, "" for none
## @param leaderboard_key Target board, "" to use the ticket's board
## @param earned [Part 2] Array of {"key": String, "amount": int}: positive
##        amounts credit a server-owned value, negative amounts spend it.
##        Send it only when the rules define values (UNKNOWN_VALUE_KEY otherwise).
## @return The result (accepted, runId, leaderboardKey, score, bestScore,
##         isNewHighScore, rank, durationSeconds, state, evidence, sus,
##         contribution, objectChange, replayed), or {} on failure.
##         `sus` [TASK-911] is true when the accepted run crossed a soft
##         threshold: the score counts, the server keeps the run for a review
##         and requests its log through `evidence` (uploaded like a top N record).
##         `state` holds every value after the run; touched keys carry
##         `requested` and `credited`.
func submitValidated(score: int, input_log: PackedByteArray, stage: String = "", leaderboard_key: String = "", earned: Array = []) -> Dictionary:
	# Session and run are checked before hashing so the local codes win.
	var precheck := _submitPrecheck()
	if not precheck.is_empty():
		return _fail(precheck["message"], precheck["code"], true)
	return await _submit(score, computeInputLogHash(input_log), stage, leaderboard_key, earned, input_log, true)


## Submit the result of the current run with a ready SHA-256 hash of the input log.
## @param score Score for this run, including score-based object changes without a board.
## @param input_log_hash SHA-256 of the input log, 64 hex characters
## @param stage Stage key for stage rules, "" for none
## @param leaderboard_key Target board, "" to use the ticket's board
## @param earned [Part 2] Array of {"key": String, "amount": int}, see submitValidated()
## @return The result (same shape as submitValidated()), or {} on failure
func submitValidatedWithHash(score: int, input_log_hash: String, stage: String = "", leaderboard_key: String = "", earned: Array = []) -> Dictionary:
	var precheck := _submitPrecheck()
	if not precheck.is_empty():
		return _fail(precheck["message"], precheck["code"], true)
	var logHash := input_log_hash.strip_edges()
	if not _isValidHash(logHash):
		return _fail("The input log hash must be 64 hex characters (SHA-256)", ERROR_INVALID_INPUT_LOG_HASH, true)
	return await _submit(score, logHash.to_lower(), stage, leaderboard_key, earned, PackedByteArray(), false)


## Wire form of a run start context (see startRun()): the camelCase JSON
## fields, empty values left out, the digest in lower case and
## initial_state as standard base64 with padding. Unknown keys and values of
## the wrong type are dropped with a warning (no logger here: push_warning).
## @param context Context with the snake_case keys of startRun()
## @return The `context` object to send, {} when nothing is set, or
##         {"INVALID_CONTENT_DIGEST": true} when content_digest is set but not
##         64 hex characters
static func buildRunContext(context: Dictionary) -> Dictionary:
	var result := {}
	for raw_key in context:
		var key := str(raw_key)
		if key == "initial_state":
			var state: Variant = context[raw_key]
			if state is PackedByteArray:
				if not state.is_empty():
					result["initialState"] = Marshalls.raw_to_base64(state)
			elif state != null:
				push_warning("horizOn: run context initial_state must be a PackedByteArray, dropped")
			continue
		if not RUN_CONTEXT_STRING_FIELDS.has(key):
			push_warning("horizOn: unknown run context key %s, dropped" % str(key))
			continue
		var value: Variant = context[raw_key]
		if value == null:
			continue
		if not (value is String or value is StringName):
			push_warning("horizOn: run context %s must be a String, dropped" % key)
			continue
		var text := String(value)
		if text.strip_edges().is_empty():
			continue
		if key == "content_digest":
			text = text.strip_edges()
			if not _isHexDigest(text):
				return {ERROR_INVALID_CONTENT_DIGEST: true}
			text = text.to_lower()
		result[RUN_CONTEXT_STRING_FIELDS[key]] = text
	return result


## SHA-256 of the raw input log bytes as 64 lower case hex characters.
## The same bytes must be uploaded later when the server requests evidence.
## Also the helper for the run context's content_digest: pass the content bytes.
## @param input_log Raw input log bytes
## @return Hex digest
static func computeInputLogHash(input_log: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	# HashingContext.update() rejects an empty chunk; an empty log hashes to the empty digest.
	if not input_log.is_empty():
		context.update(input_log)
	return context.finish().hex_encode()


## The current run ({} when none). Cleared after a final submit, by
## discardRun(), on sign-out and when another player signs in.
## @return A copy of the run dictionary
func getCurrentRun() -> Dictionary:
	return _currentRun.duplicate(true)


## Check whether a run is waiting for its submit.
## An expired run still counts; the server decides (TICKET_EXPIRED).
## @return True if a current run exists
func hasActiveRun() -> bool:
	return not _currentRun.is_empty()


## Error code of the last failure: the server `code` (e.g. "DURATION_TOO_SHORT"),
## a local code ("SESSION_REQUIRED", "NO_ACTIVE_RUN", "INVALID_INPUT_LOG_HASH",
## "INVALID_CONTENT_DIGEST"),
## "NOT_SUPPORTED" for a backend without Validated Actions, or the SDK error
## name derived from the HTTP status when the server sent no code
## (e.g. "API_RATE_LIMITED", "NETWORK_ERROR").
## @return The code, or "" after a successful call
func getLastErrorCode() -> String:
	return _lastErrorCode


## Drop the current run without submitting it (the ticket expires on the server).
func discardRun() -> void:
	if not _currentRun.is_empty():
		_logger.debug("Validated run discarded: %s" % _currentRun.get("runId", ""))
	_currentRun = {}
	_currentRunIsMatch = false
	_currentRunMatchId = ""
	_currentRunMatchRevision = 0
	_currentRunMatchProject = ""
	_currentRunUserId = ""


# ===== PART 2: SERVER-OWNED STATE (TASK-887) =====

## Load the signed-in player's server-owned values and cache them.
## Sends GET /api/v1/app/validated-actions/state?userId= with the session.
## Read only: values change only through `earned` of an accepted run.
## @return The state (userId, day, values with key, balance, earnedToday,
##         dailyCap (0 = no cap); no requested or credited, as the server
##         omits them here), or {}
##         on failure (then getLastErrorCode() is set). `values` is empty
##         when the rules define no values.
func getState() -> Dictionary:
	if not _hasSession():
		return _failState("User must be signed in to load the player state", ERROR_SESSION_REQUIRED)

	var userId := _auth.getCurrentUser().userId
	var endpoint := "%s?userId=%s" % [ENDPOINT_STATE, userId.uri_encode()]
	var response := await _http.getAsync(endpoint, true)

	if response.isSuccess and response.data is Dictionary:
		var state := HorizonValidatedPlayerState.fromDict(response.data).withoutRunAmounts(userId)
		# Cache only while the same player is still signed in.
		if _isCurrentPlayer(userId):
			_currentState = state
		_lastErrorCode = ""
		var stateDict := state.toDict()
		_logger.info("Validated player state loaded: %d values" % state.values.size())
		state_loaded.emit(stateDict)
		return stateDict

	return _failState(_errorMessage(response, "Failed to load the player state"), _errorCodeOf(response))


## The last known server-owned state: from getState() or the latest accepted
## run whose result carried a state. Cleared on sign-out and when another
## player signs in. Values carry no `requested` or `credited` here.
## @return A copy of the state dictionary, {} when nothing is known yet
func getCurrentState() -> Dictionary:
	if _currentState == null:
		return {}
	return _currentState.toDict()


## Check whether a state is cached (see getCurrentState()).
## @return True after getState() or an accepted run with a state
func hasCurrentState() -> bool:
	return _currentState != null


## Balance of one value in the cached state.
## @param key Value key (e.g. "gold")
## @return The balance, 0 when unknown or not listed
func getBalance(key: String) -> int:
	if _currentState == null:
		return 0
	return _currentState.getBalance(key)


# ===== PART 3: EVIDENCE (TASK-888) =====

## Upload the raw input log of a run whose submit result requested evidence
## (`evidence.required`). Needed after submitValidatedWithHash() or with
## auto_upload_evidence off; submitValidated() uploads on its own.
## Sends PUT /api/v1/app/validated-actions/runs/{runId}/evidence with
## {"userId", "log"} (standard base64 of the bytes). The server compares the
## SHA-256 of the bytes with the hash sent at the submit.
## Retry only after EVIDENCE_HASH_MISMATCH (with the correct bytes) or a
## network error, see isEvidenceRetryable(); the other codes are final.
## @param run_id Run ID, from result["evidence"]["runId"]
## @param input_log The exact bytes whose hash was submitted
## @return True when the log was stored. On false getLastErrorCode() is set
##         (local SESSION_REQUIRED, INVALID_RUN_ID, EMPTY_INPUT_LOG or a
##         server code such as EVIDENCE_EXPIRED).
func uploadEvidence(run_id: String, input_log: PackedByteArray) -> bool:
	return await _uploadEvidence(run_id, input_log, true)


## Error code of the last evidence upload, automatic or manual: a server
## code (e.g. "EVIDENCE_EXPIRED"), a local code (SESSION_REQUIRED,
## INVALID_RUN_ID, EMPTY_INPUT_LOG, or EVIDENCE_TOO_LARGE when the automatic
## upload saw a log above `evidence.maxBytes` and sent nothing) or the SDK
## error name (e.g. "NETWORK_ERROR").
## @return The code, or "" after a successful upload (or before any)
func getLastEvidenceErrorCode() -> String:
	return _lastEvidenceErrorCode


## Check whether an evidence upload may be tried again: after
## EVIDENCE_HASH_MISMATCH (with the correct bytes, the request stays open)
## and after a network error. Every other code is final.
## @param code Error code from evidence_upload_failed or getLastErrorCode()
## @return True when a new upload can succeed
static func isEvidenceRetryable(code: String) -> bool:
	return code == ERROR_EVIDENCE_HASH_MISMATCH or code == "NETWORK_ERROR"


# ===== INTERNAL =====

func _onSignedOut() -> void:
	discardRun()
	_currentState = null


func _onPlayerChanged(user: HorizonUserData) -> void:
	var userId := user.userId if user != null else ""
	if not _currentRun.is_empty() and userId != _currentRunUserId:
		discardRun()
	if _currentState != null and userId != _currentState.userId:
		_currentState = null


## True while the given player is still the signed-in one.
func _isCurrentPlayer(user_id: String) -> bool:
	return _auth.isSignedIn() and _auth.getCurrentUser().userId == user_id


## Cache a state in the shape of GET .../state (no per-run amounts).
func _setCurrentState(state: HorizonValidatedPlayerState, user_id: String) -> void:
	_currentState = state.withoutRunAmounts(user_id)


## A call needs a signed-in player and a transport session token.
func _hasSession() -> bool:
	return _auth.isSignedIn() and not _http.sessionToken.is_empty()


## Local checks of both submit variants.
## @return {} when the submit may be sent, else {"message", "code"}
func _submitPrecheck() -> Dictionary:
	if not _hasSession():
		return {"message": "User must be signed in to submit a validated run", "code": ERROR_SESSION_REQUIRED}
	if _currentRun.is_empty() or String(_currentRun.get("ticket", "")).is_empty():
		return {"message": "No active run, call startRun() first", "code": ERROR_NO_ACTIVE_RUN}
	return {}


## Exactly 64 hex characters, upper or lower case, no prefix or sign.
func _isValidHash(log_hash: String) -> bool:
	return _isHexDigest(log_hash)


static func _isHexDigest(value: String) -> bool:
	if value.length() != INPUT_LOG_HASH_LENGTH:
		return false
	for character in value:
		if not HEX_DIGITS.contains(character):
			return false
	return true


## Send the submit and apply the ticket lifecycle.
## @param input_log Raw log bytes (empty when has_log is false), kept for Part 3
func _submit(score: int, input_log_hash: String, stage: String, leaderboard_key: String, earned: Array, input_log: PackedByteArray, has_log: bool) -> Dictionary:
	var user := _auth.getCurrentUser()
	# Copied: the user object is updated in place when another player signs in.
	var sentUserId := user.userId
	var sentTicket: String = _currentRun.get("ticket", "")
	var request := {
		"userId": sentUserId,
		"ticket": sentTicket,
		"inputLogHash": input_log_hash,
		"score": score
	}
	var stageKey := stage.strip_edges()
	if not stageKey.is_empty():
		request["stage"] = stageKey
	var boardKey := leaderboard_key.strip_edges()
	if not boardKey.is_empty():
		request["leaderboardKey"] = boardKey
	var earnedList := _normalizeEarned(earned)
	if not earnedList.is_empty():
		request["earned"] = earnedList

	var response := await _http.postAsync(ENDPOINT_SUBMIT, request, true)

	if response.isSuccess and response.data is Dictionary:
		# A ticket is single use: the run is over.
		_endRun(sentTicket)
		var result := HorizonValidatedSubmitResult.fromDict(response.data)
		_lastErrorCode = ""
		# `state: null` (rules without values, or a failed state write) keeps the cache.
		if result.state.isPresent() and _isCurrentPlayer(sentUserId):
			_setCurrentState(result.state, sentUserId)
		_afterAccepted(result, input_log, has_log)
		var resultDict := result.toDict()
		_logger.info("Validated run accepted: %s (rank %d)%s" % [result.runId, result.rank, " (sus)" if result.sus else ""])
		run_submitted.emit(resultDict)
		return resultDict

	if response.isSuccess or _isFinalRejection(response):
		# The server consumed or refused the ticket for good; a retry cannot succeed.
		# A 2xx without a JSON object body still consumed the ticket.
		_endRun(sentTicket)
	return _fail(_errorMessage(response, "Failed to submit validated run"), _errorCodeOf(response), true)


## Clear the current run if it is still the one whose ticket was sent
## (the game may have started a new run while the submit was in flight).
func _endRun(sent_ticket: String) -> void:
	if _currentRun.get("ticket", "") == sent_ticket:
		discardRun()


## Work after an accepted run: clear the leaderboard cache for a board run
## and start the evidence upload when the server requests the log, the raw
## bytes are known (submitValidated()) and auto_upload_evidence is on.
## The upload is not awaited: the submit result is returned and emitted
## right away, the upload reports through the evidence signals only.
func _afterAccepted(result: HorizonValidatedSubmitResult, input_log: PackedByteArray, has_log: bool) -> void:
	if result.hasLeaderboard() and _leaderboard != null:
		_leaderboard.clearCache()
	if not result.evidence.required:
		return
	var evidenceRunId := result.evidence.runId if not result.evidence.runId.is_empty() else result.runId
	if not has_log:
		_logger.info("Validated run %s: evidence requested until %s, upload the log with uploadEvidence()" % [evidenceRunId, result.evidence.uploadBefore])
		return
	if not auto_upload_evidence:
		_logger.info("Validated run %s: evidence requested until %s, auto upload is off" % [evidenceRunId, result.evidence.uploadBefore])
		return
	if result.evidence.maxBytes > 0 and input_log.size() > result.evidence.maxBytes:
		# The server would answer 413; do not send the bytes.
		_failEvidence(evidenceRunId, "The input log has %d bytes, the server accepts at most %d" % [input_log.size(), result.evidence.maxBytes], ERROR_EVIDENCE_TOO_LARGE, false)
		return
	# Not awaited on purpose (runs in the background).
	_uploadEvidence(evidenceRunId, input_log, false)


## Send one evidence upload.
## @param manual True for uploadEvidence(): the outcome sets getLastErrorCode().
##        The automatic upload leaves it alone, so the code of the submit stays.
func _uploadEvidence(run_id: String, input_log: PackedByteArray, manual: bool) -> bool:
	var runId := run_id.strip_edges()
	if not _hasSession():
		return _failEvidence(runId, "User must be signed in to upload evidence", ERROR_SESSION_REQUIRED, manual)
	if runId.is_empty():
		return _failEvidence(runId, "The run ID is required to upload evidence", ERROR_INVALID_RUN_ID, manual)
	if input_log.is_empty():
		return _failEvidence(runId, "The input log is empty", ERROR_EMPTY_INPUT_LOG, manual)

	var request := {
		"userId": _auth.getCurrentUser().userId,
		# Standard base64 with padding, as the server decodes it.
		"log": Marshalls.raw_to_base64(input_log)
	}
	var response := await _http.putAsync(ENDPOINT_EVIDENCE % runId.uri_encode(), request, true)

	if response.isSuccess and response.data is Dictionary:
		if manual:
			_lastErrorCode = ""
		_lastEvidenceErrorCode = ""
		_logger.info("Validated run %s: evidence uploaded (%d bytes)" % [runId, input_log.size()])
		evidence_uploaded.emit(runId)
		return true

	return _failEvidence(runId, _errorMessage(response, "Failed to upload evidence"), _errorCodeOf(response), manual)


## A submit failure after which the ticket is used up. Follows the order of
## checks of the server (ValidatedSubmitService):
## 1. Ticket decryption and claims (TICKET_INVALID, TICKET_FOREIGN,
##    TICKET_EXPIRED, all 422): the ticket can never pass, the run ends.
## 2. Player, board, score and name (PLAYER_NOT_FOUND, LEADERBOARD_NOT_FOUND,
##    LEADERBOARD_MISMATCH, SCORE_REQUIRED, PLAYER_NAME_REQUIRED): checked
##    before the ticket is consumed, the run stays so the game may fix the
##    request and submit again with the same ticket.
## 3. Rules and value checks (422, e.g. DURATION_TOO_SHORT,
##    INSUFFICIENT_BALANCE) and the consumption itself (TICKET_CONSUMED,
##    TICKET_INVALID when the record is gone): the ticket is consumed, the
##    run ends.
## 4. 403 SCORE_LIMIT_REACHED comes after the consumption: the run ends.
## 5. 403 PLAYER_BANNED (Part 3) is checked before every rule and before the
##    consumption: the run stays (the same ticket works after an unban);
##    call discardRun() to give it up.
## So every 422 except LEADERBOARD_MISMATCH ends the run, plus 403
## SCORE_LIMIT_REACHED. Network errors, 400, 401, other 403 (PLAYER_BANNED,
## SESSION_FORBIDDEN), 404, 429 and 5xx keep the run.
func _isFinalRejection(response: HorizonNetworkResponse) -> bool:
	if response.isSuccess:
		return false
	if response.statusCode == 422:
		return response.serverCode != ERROR_LEADERBOARD_MISMATCH
	if response.statusCode == 403:
		return response.serverCode == ERROR_SCORE_LIMIT_REACHED
	if response.statusCode == 409:
		return response.serverCode == ERROR_PERIOD_CLOSED
	return false


## Keep only well formed earned entries: {"key": String, "amount": int}.
## An amount may come as float (e.g. from parsed JSON) when it is a whole
## number; everything else is dropped with a warning.
func _normalizeEarned(earned: Array) -> Array:
	var result: Array = []
	for entry in earned:
		var normalized := _normalizeEarnedEntry(entry)
		if normalized.is_empty():
			_logger.warning("Validated submit: dropped malformed earned entry %s (expected {\"key\": String, \"amount\": int})" % str(entry))
		else:
			result.append(normalized)
	if result.size() > MAX_EARNED_ENTRIES:
		_logger.warning("Validated submit: %d earned entries, the server accepts at most %d" % [result.size(), MAX_EARNED_ENTRIES])
	return result


func _normalizeEarnedEntry(entry: Variant) -> Dictionary:
	if not (entry is Dictionary):
		return {}
	var key: Variant = entry.get("key")
	var amount: Variant = entry.get("amount")
	if not (key is String) or key.strip_edges().is_empty():
		return {}
	if amount is int:
		return {"key": key.strip_edges(), "amount": amount}
	if amount is float and is_finite(amount) and amount == floorf(amount) and absf(amount) <= 9007199254740991.0:
		return {"key": key.strip_edges(), "amount": int(amount)}
	return {}


## Server `code` when present, otherwise NOT_SUPPORTED for a bare 404 or a 404 with
## the generic code NOT_FOUND (the simpleServer's unknown route answer),
## otherwise the SDK error name from the HTTP status.
func _errorCodeOf(response: HorizonNetworkResponse) -> String:
	if response.statusCode == HorizonErrorCodes.HTTP_NOT_FOUND and (response.serverCode.is_empty() or response.serverCode == "NOT_FOUND"):
		return ERROR_NOT_SUPPORTED
	if not response.serverCode.is_empty():
		return response.serverCode
	if response.isSuccess:
		# Success status but a body that is not a JSON object.
		return "INVALID_RESPONSE"
	if response.statusCode == HorizonErrorCodes.HTTP_NOT_FOUND:
		return ERROR_NOT_SUPPORTED
	var key: Variant = HorizonErrorCodes.ErrorCode.find_key(response.errorCode)
	return str(key) if key != null else "UNKNOWN"


func _errorMessage(response: HorizonNetworkResponse, fallback: String) -> String:
	if not response.error.is_empty():
		return response.error
	return fallback


## Record a state load failure, emit state_load_failed and return {}.
func _failState(message: String, code: String) -> Dictionary:
	_lastErrorCode = code
	_logger.error("Validated player state load failed [%s]: %s" % [code, message])
	state_load_failed.emit(message, code)
	return {}


## Record an evidence upload failure, emit evidence_upload_failed and return false.
func _failEvidence(run_id: String, message: String, code: String, manual: bool) -> bool:
	if manual:
		_lastErrorCode = code
	_lastEvidenceErrorCode = code
	_logger.error("Validated run %s: evidence upload failed [%s]: %s" % [run_id, code, message])
	evidence_upload_failed.emit(run_id, message, code)
	return false


## Record a failure, emit the matching signal and return {}.
func _fail(message: String, code: String, is_submit: bool) -> Dictionary:
	_lastErrorCode = code
	_logger.error("Validated run %s failed [%s]: %s" % ["submit" if is_submit else "start", code, message])
	if is_submit:
		run_submit_failed.emit(message, code)
	else:
		run_start_failed.emit(message, code)
	return {}
