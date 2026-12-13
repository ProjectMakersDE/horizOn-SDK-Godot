extends Node
## ============================================================
## horizOn SDK - Steam Integration Example (GodotSteam)
## ============================================================
## The four Steam steps: sign in, match Steam friends, set unlocked
## achievements on Steam, and backfill after linking Steam to an
## older account. The horizOn SDK has no Steam dependency: this
## example talks to GodotSteam (https://godotsteam.com) through
## Engine.get_singleton("Steam"), so it parses and runs without
## GodotSteam and then answers STEAM_MISSING.
## Setup: enable Steam for your API key in the dashboard (App ID and
## publisher key), give achievements a Steam API name, initialize
## Steam in your game (Steam.steamInitEx()) before these calls.
## Call the functions from explicit game actions, not from a loop.
## ============================================================

## k_EResultOK of the Steamworks SDK
const STEAM_RESULT_OK := 1
## k_EFriendFlagImmediate of the Steamworks SDK: regular Steam friends
const FRIEND_FLAG_IMMEDIATE := 4
## Seconds to wait for Steam's ticket callback
const TICKET_TIMEOUT_SECONDS := 10.0


## 1. Login: sign in with a fresh ticket, create the player on first start.
func sign_in_with_steam() -> Dictionary:
	var horizon: Node = get_node_or_null("/root/Horizon")
	var steam: Object = _steam()
	if horizon == null or steam == null: return _failure("SDK_NOT_INITIALIZED" if horizon == null else "STEAM_MISSING")
	var ticket: Dictionary = await _web_api_ticket(steam, horizon.STEAM_TICKET_IDENTITY)
	if ticket.is_empty(): return _failure("STEAM_TICKET_FAILED")
	var result: Dictionary = await horizon.auth.signInSteam(ticket.hex, steam.call("getPersonaName"))
	steam.call("cancelAuthTicket", ticket.handle)
	if result.success:
		print("Steam player %s signed in as %s (new account: %s)" % [result.data.steamId, result.data.userId, result.data.created])
	else:
		# STEAM_UNAVAILABLE: Valve did not answer, retry later with a NEW ticket.
		push_warning("Steam sign in failed: %s" % result.errorCode)
	return result


## 2. Friends, once per session: horizOn players among the immediate Steam friends.
func match_steam_friends() -> Dictionary:
	var horizon: Node = _authorized()
	var steam: Object = _steam()
	if horizon == null or steam == null: return _failure("SESSION_REQUIRED" if horizon == null else "STEAM_MISSING")
	var ids: Array = []
	for index: int in range(int(steam.call("getFriendCount", FRIEND_FLAG_IMMEDIATE))):
		ids.append(steam.call("getFriendByIndex", index, FRIEND_FLAG_IMMEDIATE))
	if ids.is_empty(): return {"success": true, "data": {"matches": []}, "errorCode": "", "error": "", "retryAfterSeconds": 0}
	var result: Dictionary = await horizon.friends.matchSteamFriends(ids)
	if result.success:
		for match_entry: Dictionary in result.data.matches:
			print("Steam friend %s plays as %s: %s" % [match_entry.steamId, match_entry.userId, match_entry.state])
	elif result.errorCode == "RATE_LIMITED":
		print("Friends were matched recently, next match in %d s" % result.retryAfterSeconds)
	return result


## 3. Achievements: horizOn unlocks, the game sets them on Steam.
func unlock_and_set_on_steam(key: String) -> Dictionary:
	var horizon: Node = _authorized()
	if horizon == null: return _failure("SESSION_REQUIRED")
	var result: Dictionary = await horizon.achievements.unlock(horizon.auth.getCurrentUser().userId, key)
	if result.success:
		set_on_steam(result.data.newlyUnlockedSteamApiNames)
	return result


## Statistic achievements: pass the result of Horizon.statistics.updateStatistics().
func apply_statistics_result(result: Dictionary) -> void:
	set_on_steam(result.get("newlyUnlockedSteamApiNames", []))


## 4. Backfill after linking Steam to an older account.
func link_steam_and_backfill() -> Dictionary:
	var horizon: Node = _authorized()
	var steam: Object = _steam()
	if horizon == null or steam == null: return _failure("SESSION_REQUIRED" if horizon == null else "STEAM_MISSING")
	var ticket: Dictionary = await _web_api_ticket(steam, horizon.STEAM_TICKET_IDENTITY)
	if ticket.is_empty(): return _failure("STEAM_TICKET_FAILED")
	var linked: Dictionary = await horizon.auth.linkSteam(ticket.hex)
	steam.call("cancelAuthTicket", ticket.handle)
	# PROVIDER_ALREADY_SET: this account has Steam already, the backfill still applies.
	if not linked.success and linked.errorCode != "PROVIDER_ALREADY_SET": return linked
	var loaded: Dictionary = await horizon.achievements.getAchievements(horizon.auth.getCurrentUser().userId)
	if loaded.success:
		set_on_steam(horizon.achievements.getUnlockedSteamApiNames())
	return loaded


## Set achievements on Steam and store them once.
func set_on_steam(steam_api_names: Array) -> void:
	var steam: Object = _steam()
	if steam == null or steam_api_names.is_empty(): return
	for steam_api_name: String in steam_api_names:
		steam.call("setAchievement", steam_api_name)
	steam.call("storeStats")


## Request a Web API ticket for the identity and wait for Steam's callback.
## @return {"handle": int, "hex": String}, empty on failure or timeout
func _web_api_ticket(steam: Object, identity: String) -> Dictionary:
	var tickets: Dictionary = {}
	var on_ticket := func(handle: int, result: int, size: int, buffer: Variant) -> void:
		tickets[handle] = {"result": result, "size": size, "buffer": buffer}
	steam.connect("get_ticket_for_web_api", on_ticket)
	var handle: int = steam.call("getAuthTicketForWebApi", identity)
	var deadline: int = Time.get_ticks_msec() + int(TICKET_TIMEOUT_SECONDS * 1000.0)
	while not tickets.has(handle) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	steam.disconnect("get_ticket_for_web_api", on_ticket)
	if not tickets.has(handle) or tickets[handle].result != STEAM_RESULT_OK:
		steam.call("cancelAuthTicket", handle)
		return {}
	var bytes := PackedByteArray(tickets[handle].buffer)
	if tickets[handle].size > 0 and tickets[handle].size < bytes.size():
		bytes = bytes.slice(0, tickets[handle].size)
	return {"handle": handle, "hex": bytes.hex_encode()}


func _steam() -> Object:
	return Engine.get_singleton("Steam") if Engine.has_singleton("Steam") else null


func _authorized() -> Node:
	var horizon: Node = get_node_or_null("/root/Horizon")
	return horizon if horizon != null and horizon.auth.isSignedIn() else null


func _failure(code: String) -> Dictionary:
	return {"success": false, "data": {}, "errorCode": code, "error": code}
