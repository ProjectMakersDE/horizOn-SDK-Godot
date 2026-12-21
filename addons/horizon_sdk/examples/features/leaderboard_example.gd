## ============================================================
## horizOn SDK - Leaderboard Minimal Example
## ============================================================
## What it does: signs in anonymously, submits a score, then reads
## back the top entries and the current player's rank.
## App key: imported via Project > Tools > horizOn: Import Config.
## Start path: attach this script to a Node and run the scene, or
## run it via the shared examples runner (features_runner.tscn).
## Expected output: a "Score submitted" line, a short top list, and
## the player's rank, or a clear error line on failure. Boards with a
## scoring period also print last period's top 3 and claim an
## available rank reward (TASK-1168).
## ============================================================
extends Node

## Enable to read and claim the contributor bonus instead of the rank reward.
@export var community_reward: bool = false


func _ready() -> void:
	var horizon := get_node_or_null("/root/Horizon")
	if horizon == null:
		push_error("Horizon autoload not found. Enable the horizOn SDK plugin.")
		return

	# Error handling via signals.
	horizon.leaderboard.score_submit_failed.connect(func(error: String):
		push_error("Score submission failed: %s" % error))

	var connected: bool = await horizon.connect_to_server()
	if not connected:
		push_error("Could not connect to any horizOn server.")
		return

	var signed_in: bool = await horizon.quickSignInAnonymous("Player1")
	if not signed_in:
		push_error("Sign-in required before using the leaderboard.")
		return

	# Scores are only updated server-side when higher than the previous best.
	var submitted: bool = await horizon.leaderboard.submitScore(1500)
	if not submitted:
		push_error("Score was not submitted.")
		return
	print("Score submitted: 1500")

	# getTop returns an empty array on failure, so an empty result is safe to loop.
	var top: Array[HorizonLeaderboardEntry] = await horizon.leaderboard.getTop(5, false)
	print("Top %d players:" % top.size())
	for entry in top:
		print("  #%d  %s  %d" % [entry.position, entry.username, entry.score])

	var rank: HorizonLeaderboardEntry = await horizon.leaderboard.getRank()
	if rank != null:
		print("Your rank: #%d with score %d" % [rank.position, rank.score])
	else:
		print("Rank not available yet.")

	# Scoring periods and rank rewards (TASK-1168): boards with a weekly or
	# monthly period carry `period` in listBoards() ({} without a schedule).
	for board in await horizon.leaderboard.listBoards():
		var period: Dictionary = board.get("period", {})
		if period.is_empty():
			continue
		var board_key: String = board.get("key", "")
		print("Board %s: %s period, current ends %s" % [board_key, period.type, period.current.get("end")])
		var last_week: Array[HorizonLeaderboardEntry] = await horizon.leaderboard.getTop(3, false, board_key, HorizonLeaderboard.PERIOD_PREVIOUS)
		if last_week.is_empty() and horizon.leaderboard.getLastErrorCode() == HorizonLeaderboard.ERROR_NO_PREVIOUS_PERIOD:
			print("  No previous period yet.")
		for entry in last_week:
			print("  last period #%d  %s  %d" % [entry.position, entry.username, entry.score])
		# The server decides rank and amounts; the client only asks and claims.
		var reward: Dictionary = await horizon.leaderboard.getReward(board_key, community_reward)
		if reward.success and reward.data.status == HorizonLeaderboard.REWARD_AVAILABLE:
			var claim: Dictionary = await horizon.leaderboard.claimReward(board_key, community_reward)
			if claim.success:
				var kind := "Community" if community_reward else "Rank #%d" % claim.data.reward.rank
				print("  %s reward claimed: %s" % [kind, claim.data.reward.values])
			else:
				print("  Claim failed [%s], retry: %s" % [claim.errorCode, HorizonLeaderboard.isRewardRetryable(claim.errorCode)])
