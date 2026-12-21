extends SceneTree

const TEST_PORT := 18720
const USER := "user-720"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var logger := HorizonLogger.new(HorizonLogger.LogLevel.NONE)
	var http := HorizonHttpClient.new()
	root.add_child(http)
	http.initialize(logger)
	http.apiKey = "project-key-720"
	http.activeHost = "http://127.0.0.1:%d" % TEST_PORT
	http.sessionToken = "session-token-720"
	http.maxRetryAttempts = 0

	var auth := HorizonAuth.new()
	auth.initialize(http, logger)
	_signIn(auth)

	var values := HorizonPlayerValues.new()
	values.initialize(http, auth)
	var leaderboard := HorizonLeaderboard.new()
	leaderboard.initialize(http, logger, auth, values)

	var submitted := await leaderboard.submitScore(4242, "season one")
	if not submitted:
		_fail("signed SubmitScore request was rejected by the contract server")
		return

	auth._currentUser.clear()
	var rejected_without_session := not await leaderboard.submitScore(99, "season one")
	if not rejected_without_session or leaderboard.getLastErrorCode() != "SESSION_REQUIRED":
		_fail("SubmitScore must reject a missing session")
		return
	_signIn(auth)

	# ----- Scoring periods (TASK-1168) -----
	var top := await leaderboard.getTop(5, false, "weekly")
	if top.size() != 3 or top[1].position != 1 or top[2].position != 3:
		_fail("Current top must send no period and keep shared ranks"); return
	if leaderboard.getLastPeriod() != {"start": "2026-11-23T00:00:00Z", "end": "2026-11-30T00:00:00Z"}:
		_fail("Current top must expose the period window, got %s" % leaderboard.getLastPeriod()); return
	top = await leaderboard.getTop(5, true, "weekly", HorizonLeaderboard.PERIOD_PREVIOUS)
	if top.size() != 1 or top[0].score != 90 or leaderboard.getLastPeriod() != {"start": null, "end": "2026-11-23T00:00:00Z"}:
		_fail("Previous top must send period=previous and map a missing start to null"); return
	var cached := await leaderboard.getTop(5, true, "weekly")
	if cached.size() != 3 or leaderboard.getLastPeriod().end != "2026-11-30T00:00:00Z":
		_fail("Current and previous reads must have separate cache entries with their period"); return
	var rank := await leaderboard.getRank("weekly", HorizonLeaderboard.PERIOD_PREVIOUS)
	if rank == null or rank.position != 2 or leaderboard.getLastPeriod().start != "2026-11-16T00:00:00Z":
		_fail("Previous rank must send period=previous and expose the period"); return
	var around := await leaderboard.getAround(3, false, "fresh", HorizonLeaderboard.PERIOD_PREVIOUS)
	if not around.is_empty() or leaderboard.getLastErrorCode() != HorizonLeaderboard.ERROR_NO_PREVIOUS_PERIOD or not leaderboard.getLastPeriod().is_empty():
		_fail("A board without previous period must surface NO_PREVIOUS_PERIOD, got %s" % leaderboard.getLastErrorCode()); return
	if not (await leaderboard.getTop(5, false, "weekly", "last")).is_empty() or leaderboard.getLastErrorCode() != HorizonLeaderboard.ERROR_INVALID_PERIOD:
		_fail("An unknown period must fail locally"); return
	if await leaderboard.getRank("", HorizonLeaderboard.PERIOD_PREVIOUS) != null or leaderboard.getLastErrorCode() != HorizonLeaderboard.ERROR_BOARD_KEY_REQUIRED:
		_fail("A period on the legacy default board must fail locally"); return

	var boards := await leaderboard.listBoards()
	if boards.size() != 2:
		_fail("Board list must load"); return
	var settled: Dictionary = boards[0].previousResult
	if boards[0].scoreMode != "SUM" or settled.total != 501 or typeof(settled.total) != TYPE_INT \
			or settled.average != 250.5 or settled.participants != 2 or settled.highest != 300 \
			or settled.elapsedSeconds != 172800 or settled.nextValue != 0 or settled.error != null:
		_fail("Missing settlement fields: %s" % settled); return
	if boards[1].scoreMode != "BEST" or not boards[1].previousResult.is_empty():
		_fail("An older board must retain BEST without settlement"); return
	var period: Dictionary = boards[0].period
	if period.type != "WEEKLY" or period.weekday != 1 or typeof(period.weekday) != TYPE_INT or period.monthDay != null or period.hour != 0 \
			or period.current.end != "2026-11-30T00:00:00Z" or not period.previous.standingsFinal or period.previous.finalAt != "2026-11-23T01:00:00Z" \
			or period.rewards.size() != 2 or period.rewards[1] != {"from": 2, "to": 10, "values": [{"key": "coins", "amount": 100}]} \
			or typeof(period.rewards[1].values[0].amount) != TYPE_INT or period.previousRewards.size() != 2 or not period.nextRewards.is_empty() or period.tieRule != "SHARED_RANK":
		_fail("Board period info must be normalized, got %s" % period); return
	if not boards[1].period.is_empty() or not boards[1].validatedOnly:
		_fail("A board without schedule must carry an empty period"); return

	# ----- Rank rewards (TASK-1168) -----
	var status := await leaderboard.getReward("weekly")
	if not status.success or status.data.status != HorizonLeaderboard.REWARD_AVAILABLE or status.data.rank != 2 \
			or status.data.values != [{"key": "coins", "amount": 100}] or status.data.claimableUntil != "2026-11-30T00:00:00Z" \
			or status.data.claimedAt != null or not status.data.period.standingsFinal:
		_fail("Reward status must be read with the session, got %s" % status); return
	var claimed: Array = []
	leaderboard.reward_claimed.connect(func(result: Dictionary): claimed.append(result))
	var claim := await leaderboard.claimReward("weekly")
	if not claim.success or claim.data.alreadyClaimed or claim.data.reward.status != HorizonLeaderboard.REWARD_CLAIMED \
			or claim.data.reward.claimedAt != "2026-11-24T08:00:00Z" or claim.data.playerValues.values[0].balance != 150 or claim.data.playerValuesApplied != true \
			or values.getCurrentState().get("revision") != 7 or values.getCurrentState().values[0].balance != 150 or claimed.size() != 1:
		_fail("Claim must send only the player and adopt the returned player values, got %s" % claim); return
	claim = await leaderboard.claimReward("weekly")
	if not claim.success or not claim.data.alreadyClaimed or values.getCurrentState().values[0].balance != 150:
		_fail("A repeat claim must report alreadyClaimed and credit nothing locally"); return
	status = await leaderboard.getReward("weekly", true)
	if not status.success or status.data.status != HorizonLeaderboard.REWARD_AVAILABLE or status.data.rank != 0:
		_fail("The community bonus needs no rank"); return
	for repeat_claim: bool in [false, true]:
		claim = await leaderboard.claimReward("weekly", true)
		if not claim.success or claim.data.alreadyClaimed != repeat_claim or claim.data.reward.rank != 0 \
				or values.getCurrentState().revision != 8 or values.getCurrentState().values[0].balance != 250:
			_fail("A separate community claim must adopt balances once"); return
	for expected: Array in [[HorizonLeaderboard.ERROR_NO_REWARD, false], [HorizonLeaderboard.ERROR_REWARD_NOT_FINAL, false], [HorizonLeaderboard.ERROR_REWARD_CONFLICT, true], ["API_RATE_LIMITED", true]]:
		claim = await leaderboard.claimReward("weekly")
		if claim.success or claim.errorCode != expected[0] or leaderboard.getLastErrorCode() != expected[0] or HorizonLeaderboard.isRewardRetryable(claim.errorCode) != expected[1]:
			_fail("Claim must surface %s, got %s" % [expected[0], claim.errorCode]); return
	if (await leaderboard.claimReward("")).errorCode != HorizonLeaderboard.ERROR_BOARD_KEY_REQUIRED:
		_fail("A claim without board key must fail locally"); return
	auth._currentUser.clear()
	if (await leaderboard.claimReward("weekly", true)).errorCode != HorizonLeaderboard.ERROR_SESSION_REQUIRED:
		_fail("No community claim without a session"); return
	if (await leaderboard.getReward("weekly")).errorCode != HorizonLeaderboard.ERROR_SESSION_REQUIRED \
			or (await leaderboard.claimReward("weekly")).errorCode != HorizonLeaderboard.ERROR_SESSION_REQUIRED:
		_fail("Reward calls must fail locally without a session"); return

	# Keep the process alive while the contract server watches for an unexpected request.
	await create_timer(1.8).timeout
	print("Godot leaderboard transport contract passed (submit, periods, board period info, reward status and claim)")
	http.queue_free()
	quit(0)


func _signIn(auth: HorizonAuth) -> void:
	auth._currentUser.userId = USER
	auth._currentUser.accessToken = "session-token-720"


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
