extends SceneTree
## steamApiName on achievement definitions, newlyUnlockedSteamApiNames on unlock and
## statistic results, and the Steam backfill names from the cached achievement state.
const USER := "00000000-0000-4000-8000-000000001202"
const OPERATION := "1792180800000:00000000-0000-4000-8000-000000001202"

class ScriptedHttp extends HorizonHttpClient:
	var responses: Array = []
	func getAsync(_endpoint: String, _session: bool = false) -> HorizonNetworkResponse:
		return _next()
	func postAsync(_endpoint: String, _body: Dictionary = {}, _session: bool = false, _headers: PackedStringArray = PackedStringArray()) -> HorizonNetworkResponse:
		return _next()
	func _next() -> HorizonNetworkResponse:
		var data: Variant = responses.pop_front()
		var response := HorizonNetworkResponse.success(data)
		response.rawBody = JSON.stringify(data)
		return response

func _initialize() -> void:
	create_timer(20).timeout.connect(func():
		push_error("Steam achievements policy did not complete")
		quit(1))
	call_deferred("_run")

func _check(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition

func _run() -> void:
	var logger := HorizonLogger.new(HorizonLogger.LogLevel.NONE)
	var http := ScriptedHttp.new()
	root.add_child(http)
	http.initialize(logger)
	http.apiKey = "project"
	http.sessionToken = "session"
	http.activeHost = "https://one.invalid"
	var auth := HorizonAuth.new()
	auth.initialize(http, logger)
	auth._currentUser.userId = USER
	auth._currentUser.accessToken = "session"
	var statistics := HorizonStatistics.new()
	statistics.initialize(http, logger, auth)
	var achievements := HorizonAchievements.new()
	achievements.initialize(http, auth, null, statistics)

	if not _check(achievements.getUnlockedSteamApiNames().is_empty(), "No cache, no backfill names"): return
	# Definitions of servers before Steam Integration have no steamApiName and read as null.
	var legacy: Dictionary = _snapshot(1, "a", 1, [])
	legacy.definitions[0].erase("steamApiName")
	http.responses = [legacy]
	var loaded: Dictionary = await achievements.getAchievements(USER)
	if not _check(loaded.success and loaded.data.definitions[0].steamApiName == null, "A missing steamApiName reads as null"): return

	http.responses = [_snapshot(2, "b", 2, ["first_win", "no_steam"])]
	loaded = await achievements.getAchievements(USER)
	if not _check(loaded.success and loaded.data.definitions[0].steamApiName == "ACH_FIRST_WIN" and loaded.data.definitions[2].steamApiName == null, "Definitions expose steamApiName"): return
	if not _check(achievements.getUnlockedSteamApiNames() == ["ACH_FIRST_WIN"], "Backfill names cover unlocked achievements that have a Steam name"): return

	var invalid: Dictionary = _snapshot(3, "c", 3, [])
	invalid.definitions[0].steamApiName = "has space"
	http.responses = [invalid]
	if not _check((await achievements.getAchievements(USER)).errorCode == "INVALID_RESPONSE", "A malformed steamApiName is rejected"): return

	var unlock_response: Dictionary = {"achievements": _snapshot(4, "d", 4, ["first_win", "speedrun"]), "newlyUnlocked": ["speedrun"], "newlyUnlockedSteamApiNames": ["ACH_SPEEDRUN"], "replayed": false, "deliveryResults": [{"key": "speedrun", "state": "none", "inboxEntryId": null, "code": null}]}
	http.responses = [unlock_response]
	var unlocked: Dictionary = await achievements.unlock(USER, "speedrun")
	if not _check(unlocked.success and unlocked.data.newlyUnlocked == ["speedrun"] and unlocked.data.newlyUnlockedSteamApiNames == ["ACH_SPEEDRUN"], "Unlock keeps newlyUnlocked keys and adds newlyUnlockedSteamApiNames"): return
	if not _check(achievements.getUnlockedSteamApiNames() == ["ACH_FIRST_WIN", "ACH_SPEEDRUN"], "Backfill names follow the new state"): return

	var old_server: Dictionary = unlock_response.duplicate(true)
	old_server.achievements = _snapshot(5, "e", 5, ["first_win", "speedrun"])
	old_server.erase("newlyUnlockedSteamApiNames")
	http.responses = [old_server]
	unlocked = await achievements.unlock(USER, "speedrun")
	if not _check(unlocked.success and unlocked.data.newlyUnlockedSteamApiNames.is_empty(), "A server before Steam Integration yields no Steam names"): return
	var forged: Dictionary = unlock_response.duplicate(true)
	forged.achievements = _snapshot(6, "f", 6, ["first_win", "speedrun"])
	forged.newlyUnlockedSteamApiNames = ["ACH_A", "ACH_B"]
	http.responses = [forged]
	if not _check((await achievements.unlock(USER, "speedrun")).errorCode == "INVALID_RESPONSE", "More Steam names than unlocks are rejected"): return

	http.responses = [_statistics(["first_win"], ["ACH_FIRST_WIN"])]
	var report: Dictionary = await statistics.updateStatistics([{"key": "kills", "value": 1}], OPERATION)
	if not _check(report.get("newlyUnlocked") == ["first_win"] and report.get("newlyUnlockedSteamApiNames") == ["ACH_FIRST_WIN"], "Statistic results keep keys and add Steam names"): return
	var bad_statistics: Dictionary = _statistics(["first_win"], [7])
	bad_statistics.revision = 2
	http.responses = [bad_statistics]
	if not _check((await statistics.updateStatistics([{"key": "kills", "value": 1}], OPERATION)).is_empty() and statistics.getLastErrorCode() == "INVALID_RESPONSE", "Malformed statistic Steam names are rejected"): return

	print("Godot Steam achievements: steamApiName, newlyUnlockedSteamApiNames and backfill names passed")
	http.queue_free()
	quit(0)

## Three definitions, the given keys unlocked.
func _snapshot(revision: int, version: String, second: int, unlocked: Array) -> Dictionary:
	var definitions: Array = []
	for pair: Array in [["first_win", "ACH_FIRST_WIN"], ["speedrun", "ACH_SPEEDRUN"], ["no_steam", null]]:
		definitions.append({"key": pair[0], "name": pair[0], "description": "", "imageUrl": null, "hidden": false, "active": true, "mode": "manual", "condition": null, "rewards": {"values": []}, "steamApiName": pair[1]})
	var progress: Array = []
	for key: String in unlocked:
		progress.append({"key": key, "unlockedAt": "2026-12-13T12:00:00Z", "rewardState": "none", "inboxEntryId": null, "pendingReward": null})
	return {"userId": USER, "revision": revision, "definitionVersion": version.repeat(64), "definitions": definitions, "progress": progress, "limits": {"maxDefinitions": 20, "maxLifetimeKeys": 500}, "serverTime": "2026-12-13T12:00:%02dZ" % second}

func _statistics(newly: Array, steam_names: Array) -> Dictionary:
	return {"userId": USER, "revision": 1, "definitionVersion": 1, "operationId": OPERATION,
		"definitions": [{"key": "kills"}], "values": [{"key": "kills", "value": 1, "hasValue": true}],
		"operationWindow": {"serverTimeUnixMillis": 1792180800000, "maxAgeSeconds": 86400, "maxFutureSkewSeconds": 30},
		"newlyUnlocked": newly, "newlyUnlockedSteamApiNames": steam_names}
