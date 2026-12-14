extends SceneTree
## Player changes during Steam Integration requests: a late link answer, a sign in of another
## player after a Steam user, and a friend match whose snapshot reload outlives the player.
const USER_A := "00000000-0000-4000-8000-000000001210"
const USER_B := "00000000-0000-4000-8000-000000001211"
const FRIEND := "00000000-0000-4000-8000-000000001212"

class ScriptedHttp extends HorizonHttpClient:
	var responses: Array = []
	## Runs once while the next request is in flight, before its answer returns.
	var during: Callable
	func getAsync(_endpoint: String, _session: bool = false) -> HorizonNetworkResponse:
		return await _next()
	func postAsync(_endpoint: String, _body: Dictionary = {}, _session: bool = false, _headers: PackedStringArray = PackedStringArray()) -> HorizonNetworkResponse:
		return await _next()
	func postOnceAsync(_endpoint: String, _body: Dictionary = {}, _session: bool = false, _headers: PackedStringArray = PackedStringArray()) -> HorizonNetworkResponse:
		return await _next()
	func _next() -> HorizonNetworkResponse:
		var data: Variant = responses.pop_front()
		await get_tree().create_timer(0.01).timeout
		if during.is_valid():
			var hook: Callable = during
			during = Callable()
			hook.call()
		var response := HorizonNetworkResponse.success(data)
		response.rawBody = JSON.stringify(data)
		return response

func _initialize() -> void:
	create_timer(20).timeout.connect(func():
		push_error("Steam auth policy did not complete")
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
	http.activeHost = "https://one.invalid"
	var auth := HorizonAuth.new()
	auth.initialize(http, logger)
	var friends := HorizonFriends.new()
	friends.initialize(http, auth)
	var linked: Array = []
	auth.link_completed.connect(func(user: HorizonUserData): linked.append(user.userId))
	var switch_to_b := func():
		auth._updateCurrentUser({"userId": USER_B, "accessToken": "token-b", "email": "b@example.invalid", "authStatus": "AUTHENTICATED"})

	# Steam player A, then a late link answer for A after B signed in.
	http.responses = [{"userId": USER_A, "accessToken": "token-a", "authStatus": "AUTHENTICATED", "created": false, "steamId": "76561198000000042", "email": "a@example.invalid"}]
	if not _check((await auth.signInSteam("ABCDEF")).success, "Steam sign in of A"): return
	http.responses = [{"userId": USER_A, "googleId": "g-a", "isAnonymous": false, "isVerified": true, "authStatus": "AUTHENTICATED"}]
	http.during = switch_to_b
	var late: Dictionary = await auth._performLink({"type": "GOOGLE", "googleAuthorizationCode": "code", "googleRedirectUri": "http://localhost/cb"}, true)
	var user := auth.getCurrentUser()
	if not _check(not late.success and late.errorCode == "STALE_RESPONSE" and linked.is_empty() and user.userId == USER_B and user.accessToken == "token-b" and user.googleId.is_empty(), "A link answer for A never lands on B"): return

	# B replaced A: no Steam ID, email or provider of A survives the change of player.
	if not _check(user.steamId.is_empty() and user.email == "b@example.invalid" and user.authType == "EMAIL", "Another player's sign in clears the previous identity fields"): return
	http.responses = [{"userId": USER_A, "accessToken": "token-a2", "authStatus": "AUTHENTICATED", "steamId": "76561198000000042"}]
	if not _check((await auth.signInSteam("ABCDEF")).success and auth.getCurrentUser().email.is_empty() and auth.getCurrentUser().authType == "STEAM", "Steam sign in after B starts without B's email"): return

	# A friend match whose snapshot reload outlives the player answers STALE_RESPONSE.
	var matched: Array = []
	friends.steam_friends_matched.connect(func(result: Dictionary): matched.append(result))
	http.responses = [
		{"matches": [{"steamId": "76561198000000001", "userId": FRIEND, "display": null, "state": "NONE"}], "autoFriends": false, "friendsRevision": 4},
		{},
	]
	# The match POST arms the switch for the snapshot reload GET that follows it.
	http.during = func(): http.during = switch_to_b
	var stale: Dictionary = await friends.matchSteamFriends(["76561198000000001"])
	if not _check(not stale.success and stale.errorCode == "STALE_RESPONSE" and matched.is_empty() and auth.getCurrentUser().userId == USER_B, "A match whose player changed during the reload emits nothing"): return

	print("Godot Steam auth policy: late link, identity change and stale friend match passed")
	auth.signOut(false)
	http.queue_free()
	quit(0)
