#!/usr/bin/env python3
"""Steam Integration HTTP contract (sign in, link, friend match), on the Godot-only loopback port 20200.

Fields and statuses follow docs/features/steam-integration/API-ENDPOINTS.md of the horizOn workspace.
Each expected request is served once in order: a transport repeat of a single-use ticket
or of the friend match shows up as a mismatch of the next step.
"""
import base64
import json
import os
import sys
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer
from mock_http import report_rejection, send_json

USER = "00000000-0000-4000-8000-000000001200"
FRIEND = "00000000-0000-4000-8000-000000001201"
STEAM_ID = "76561198000000042"
SIGNIN = "/api/v1/app/user-management/signin"
LINK = "/api/v1/app/user-management/link"
MATCH = "/api/v1/app/steam/friends/match"
FRIENDS = "/api/v1/app/friends?userId=" + USER


def code(player):
    return "H-" + base64.urlsafe_b64encode(uuid.UUID(player).bytes).decode().rstrip("=")


def display():
    return {"name": "Ana", "profile": {"avatarId": "a1", "frameId": None, "badges": []}}


SNAPSHOT = {"userId": USER, "revision": 3, "friendCode": code(USER),
            "friends": [{"userId": FRIEND, "since": "2026-12-13T12:00:00Z", "display": display(), "lastActiveAt": None}],
            "incoming": [], "outgoing": [], "blocked": [],
            "limits": {"maxFriends": 20, "maxIncomingRequests": 20, "maxOutgoingRequests": 20, "maxBlocked": 100},
            "serverTime": "2026-12-13T12:00:01Z"}

# (method, path, expected body or None, session token or None, status, response, extra headers)
EXPECTED = [
    ("POST", SIGNIN, {"type": "STEAM", "steamTicket": "14000000A1B2", "createIfMissing": True, "displayName": "Persona"}, None,
     503, {"authStatus": "STEAM_UNAVAILABLE", "message": "Steam did not answer"}, {}),
    ("POST", SIGNIN, {"type": "STEAM", "steamTicket": "abcdef", "createIfMissing": False}, None,
     404, {"authStatus": "USER_NOT_FOUND", "message": "No user for this Steam ID"}, {}),
    ("POST", SIGNIN, {"type": "STEAM", "steamTicket": "ABCDEF01", "createIfMissing": True}, None,
     200, {"userId": USER, "username": "Persona", "accessToken": "steam-session", "authStatus": "AUTHENTICATED",
           "isPrivateRelayEmail": False, "message": None, "created": True, "steamId": STEAM_ID}, {}),
    ("POST", LINK, {"type": "EMAIL", "email": "p@example.invalid", "password": "not-a-real-password",
                    "userId": USER, "sessionToken": "steam-session"}, None,
     200, {"userId": USER, "email": "p@example.invalid", "isAnonymous": False, "isVerified": False,
           "authStatus": "AUTHENTICATED", "message": "Verification mail sent"}, {}),
    # A non guest link answers the provider's email: the SDK must keep the stored one.
    ("POST", LINK, {"type": "GOOGLE", "googleAuthorizationCode": "code", "googleRedirectUri": "http://localhost/cb",
                    "userId": USER, "sessionToken": "steam-session"}, None,
     200, {"userId": USER, "email": "google@example.invalid", "googleId": "g-1", "isAnonymous": False,
           "isVerified": True, "authStatus": "AUTHENTICATED", "message": "ok"}, {}),
    ("POST", LINK, {"type": "STEAM", "steamTicket": "ABCDEF02", "userId": USER, "sessionToken": "steam-session"}, None,
     409, {"authStatus": "PROVIDER_ALREADY_SET", "message": "Steam is already set"}, {}),
    ("POST", MATCH, {"userId": USER, "steamIds": ["76561198000000001", "76561198000000002"]}, "steam-session",
     200, {"matches": [{"steamId": "76561198000000001", "userId": FRIEND, "display": display(), "state": "FRIEND"}],
           "autoFriends": True, "friendsRevision": 3}, {}),
    ("GET", FRIENDS, None, "steam-session", 200, SNAPSHOT, {}),
    ("POST", MATCH, {"userId": USER, "steamIds": ["76561198000000001"]}, "steam-session",
     429, {"code": "RATE_LIMITED", "message": "Matched recently", "retryAfterSeconds": 540}, {"Retry-After": "540"}),
    # simpleServer: no STEAM type and no match route
    ("POST", SIGNIN, {"type": "STEAM", "steamTicket": "ABCDEF03", "createIfMissing": True}, None,
     400, {"error": True, "message": "Only ANONYMOUS signin is supported by this server", "code": "BAD_REQUEST"}, {}),
    ("POST", MATCH, {"userId": USER, "steamIds": ["76561198000000001"]}, "steam-session",
     404, {"error": True, "message": "Endpoint not found", "code": "NOT_FOUND"}, {}),
]


class Handler(BaseHTTPRequestHandler):
    seen = 0
    failure = None

    def _serve(self, method):
        index = type(self).seen
        type(self).seen += 1
        length = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(length)) if length else None
        if index >= len(EXPECTED):
            return self._reject("Unexpected extra request %s %s" % (method, self.path))
        want_method, want_path, want_body, want_token, status, payload, headers = EXPECTED[index]
        auth = self.headers.get("Authorization")
        if method != want_method or self.path != want_path or body != want_body \
                or self.headers.get("X-API-Key") != "steam-fixture" \
                or auth != ("Bearer " + want_token if want_token else None):
            return self._reject("Step %d: got %s %s %s auth=%s" % (index, method, self.path, body, auth))
        send_json(self, status, payload, headers)

    def _reject(self, message):
        if type(self).failure is None:
            type(self).failure = message
        report_rejection(message)
        send_json(self, 422, {"message": message})

    def do_POST(self):
        self._serve("POST")

    def do_GET(self):
        self._serve("GET")

    def log_message(self, *args):
        pass


server = HTTPServer(("127.0.0.1", 20200), Handler)
server.timeout = 10
if os.environ.get("MOCK_SERVER_READY_FILE"):
    open(os.environ["MOCK_SERVER_READY_FILE"], "w").write("ready")
for _ in EXPECTED:
    server.handle_request()
if Handler.failure or Handler.seen != len(EXPECTED):
    print(Handler.failure or "Expected %d Steam calls, got %d" % (len(EXPECTED), Handler.seen), file=sys.stderr)
    sys.exit(1)
print("Godot Steam fixture: sign in, link and friend match contract served")
