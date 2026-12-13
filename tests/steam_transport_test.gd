extends SceneTree
## Steam Integration against tests/mock_steam_server.py: sign in, link, friend match, simpleServer.
const USER := "00000000-0000-4000-8000-000000001200"
const FRIEND := "00000000-0000-4000-8000-000000001201"

func _initialize() -> void:
	create_timer(30).timeout.connect(func():
		push_error("Steam transport contract did not complete")
		quit(1))
	call_deferred("_run")

func _check(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition

func _run() -> void:
	var logger := HorizonLogger.new(HorizonLogger.LogLevel.NONE)
	var http := HorizonHttpClient.new()
	root.add_child(http)
	http.initialize(logger)
	http.apiKey = "steam-fixture"
	http.activeHost = "http://127.0.0.1:20200"
	# Retries are on: single-use tickets and the match must still be sent once.
	http.maxRetryAttempts = 2
	http.retryDelaySeconds = 0.05
	var auth := HorizonAuth.new()
	auth.initialize(http, logger)
	var friends := HorizonFriends.new()
	friends.initialize(http, auth)
	var signed_in: Array = []
	var failures: Array = []
	auth.signin_completed.connect(func(user: HorizonUserData): signed_in.append(user.userId))
	auth.signin_failed.connect(func(error: String): failures.append(error))

	if not _check(HorizonAuth.STEAM_TICKET_IDENTITY == "horizon", "The ticket identity is horizon"): return
	var local: Dictionary = await auth.signInSteam("not hex")
	if not _check(not local.success and local.errorCode == "INVALID_STEAM_TICKET" and failures == ["INVALID_STEAM_TICKET"], "A malformed ticket fails locally"): return
	if not _check(not (await auth.signInSteam("")).success and not (await auth.linkSteam("ABC")).success, "Empty ticket and link without session fail locally"): return

	var unavailable: Dictionary = await auth.signInSteam("14000000A1B2", "Persona")
	if not _check(not unavailable.success and unavailable.errorCode == "STEAM_UNAVAILABLE" and not auth.isSignedIn(), "503 STEAM_UNAVAILABLE is sent once and signs nobody in"): return
	var missing: Dictionary = await auth.signInSteam("abcdef", "", false)
	if not _check(missing.errorCode == "USER_NOT_FOUND", "createIfMissing false answers USER_NOT_FOUND"): return

	auth._saveAnonymousToken("guest-token-of-another-account-0001")
	var created: Dictionary = await auth.signInSteam("ABCDEF01")
	var user := auth.getCurrentUser()
	if not _check(created.success and created.data.created == true and created.data.steamId == "76561198000000042" and created.data.userId == USER, "Sign in exposes created and steamId"): return
	if not _check(signed_in == [USER] and user.authType == "STEAM" and not user.isAnonymous and user.steamId == "76561198000000042" and http.sessionToken == "steam-session", "A Steam user is signed in with its session"): return

	if not _check(await auth.linkEmail("p@example.invalid", "not-a-real-password"), "A non guest user can add email"): return
	if not _check(auth.getCurrentUser().email == "p@example.invalid" and auth.getCurrentUser().steamId == "76561198000000042" and auth.hasCachedAnonymousToken(), "A non guest link keeps the Steam ID and never deletes a stored guest token"): return
	if not _check(not auth.getCurrentUser().isEmailVerified and auth.getCurrentUser().authType == "STEAM", "An email link on a non guest stays unverified and keeps the account type"): return
	if not _check(await auth.linkGoogle("code", "http://localhost/cb"), "A non guest user can add Google"): return
	user = auth.getCurrentUser()
	if not _check(user.googleId == "g-1" and user.email == "p@example.invalid" and not user.isEmailVerified and user.authType == "STEAM" and user.steamId == "76561198000000042", "A non guest provider link merges only the provider ID, never email or verification"): return
	var already: Dictionary = await auth.linkSteam("ABCDEF02")
	if not _check(not already.success and already.errorCode == "PROVIDER_ALREADY_SET", "409 PROVIDER_ALREADY_SET is typed"): return

	if not _check((await friends.matchSteamFriends([])).errorCode == "INVALID_REQUEST" and (await friends.matchSteamFriends(["123"])).errorCode == "INVALID_REQUEST", "Empty and malformed Steam IDs fail locally"): return
	var matched: Dictionary = await friends.matchSteamFriends([76561198000000001, "76561198000000002", "76561198000000001"])
	if not _check(matched.success and matched.data.friendsRevision == 3 and matched.data.autoFriends and matched.data.matches.size() == 1, "Match returns the typed matches"): return
	var entry: Dictionary = matched.data.matches[0]
	if not _check(entry.steamId == "76561198000000001" and entry.userId == FRIEND and entry.state == "FRIEND" and entry.display.name == "Ana", "Match entry carries steamId, userId, display and state"): return
	if not _check(matched.data.friendsRefreshed and friends.getCurrentFriends().revision == 3 and friends.getCurrentFriends().friends.size() == 1, "A changed friendsRevision reloads the friends snapshot"): return
	var limited: Dictionary = await friends.matchSteamFriends(["76561198000000001"])
	if not _check(not limited.success and limited.errorCode == "RATE_LIMITED" and limited.retryAfterSeconds == 540, "429 RATE_LIMITED exposes retryAfterSeconds"): return

	var simple_signin: Dictionary = await auth.signInSteam("ABCDEF03")
	if not _check(simple_signin.errorCode == "NOT_SUPPORTED", "simpleServer sign in surfaces NOT_SUPPORTED"): return
	var simple_match: Dictionary = await friends.matchSteamFriends(["76561198000000001"])
	if not _check(simple_match.errorCode == "NOT_SUPPORTED", "simpleServer friend match surfaces NOT_SUPPORTED"): return

	print("Godot Steam: sign in, link, friend match and NOT_SUPPORTED passed")
	# The cached session would leak into the next contract test of this project.
	auth.signOut(false)
	auth.clearAnonymousToken()
	http.queue_free()
	quit(0)
