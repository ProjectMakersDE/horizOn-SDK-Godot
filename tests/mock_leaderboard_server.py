#!/usr/bin/env python3
"""Exact leaderboard transport: submit, scoring periods and rank rewards (TASK-1168)."""
import copy
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

from mock_http import report_rejection, send_json

USER = "user-720"
ROOT = "/api/v1/app/leaderboards"
SUBMIT_BODY = {"userId": USER, "score": 4242, "leaderboardKey": "season one"}
CURRENT = {"start": "2026-11-23T00:00:00Z", "end": "2026-11-30T00:00:00Z"}
PREVIOUS = {"start": "2026-11-16T00:00:00Z", "end": "2026-11-23T00:00:00Z"}
PREVIOUS_FINAL = {**PREVIOUS, "finalAt": "2026-11-23T01:00:00Z", "standingsFinal": True}
TOP_CURRENT = {"entries": [{"position": 1, "username": "Ada", "score": 50},
                           {"position": 1, "username": "Bob", "score": 50},
                           {"position": 3, "username": "Cy", "score": 40}], "period": CURRENT}
TOP_PREVIOUS = {"entries": [{"position": 1, "username": "Ada", "score": 90}], "period": {"end": PREVIOUS["end"]}}
RANK_PREVIOUS = {"position": 2, "username": "Me", "score": 70, "period": PREVIOUS}
TIERS = [{"from": 1, "to": 1, "values": [{"key": "coins", "amount": 500}]},
         {"from": 2, "to": 10, "values": [{"key": "coins", "amount": 100}]}]
BOARDS = {"totalElements": 2, "boards": [
    {"key": "weekly", "name": "Weekly", "scoreMode": "SUM", "validatedOnly": True,
     "previousResult": {"startValue": 501, "total": 501, "participants": 2, "highest": 300, "average": 250.5,
                        "goalAt": "2026-11-25T00:00:00Z", "durationSeconds": 604800, "elapsedSeconds": 172800,
                        "nextValue": 0}, "period": {
        "type": "WEEKLY", "weekday": 1, "hour": 0, "current": CURRENT, "previous": PREVIOUS_FINAL,
        "rewards": TIERS, "previousRewards": TIERS, "nextRewards": [], "tieRule": "SHARED_RANK"}},
    {"key": "all-time", "name": "All time", "validatedOnly": True}]}
AVAILABLE = {"status": "AVAILABLE", "period": PREVIOUS_FINAL, "rank": 2,
             "values": [{"key": "coins", "amount": 100}], "claimableUntil": "2026-11-30T00:00:00Z"}
CLAIMED = {**{k: v for k, v in AVAILABLE.items() if k != "claimableUntil"},
           "status": "CLAIMED", "claimedAt": "2026-11-24T08:00:00Z"}
VALUES = {"userId": USER, "revision": 7, "definitionVersion": 1, "day": "2026-11-24",
          "values": [{"key": "coins", "balance": 150, "earnedToday": 0, "dailyCap": None}],
          "operationWindow": {"serverTime": "2026-11-24T08:00:00Z", "oldestAcceptedAt": "2026-10-24T08:00:00Z"}}
REPLAY_VALUES = copy.deepcopy(VALUES)
REPLAY_VALUES["operationWindow"]["serverTime"] = "2026-11-24T08:00:05Z"
CLAIM_PATH = ROOT + "/weekly/reward/claim"
CLAIM_BODY = {"userId": USER}
BONUS = {k: v for k, v in AVAILABLE.items() if k != "rank"}
BONUS_CLAIMED = {k: v for k, v in CLAIMED.items() if k != "rank"}
BONUS_VALUES = copy.deepcopy(REPLAY_VALUES)
BONUS_VALUES["revision"] = 8
BONUS_VALUES["values"][0]["balance"] = 250


def coded(status, error, code):
    return {"status": status, "error": error, "code": code, "message": code, "path": "/fixture"}


# (method, path, query, body, needs session, status, response, extra headers)
EXPECTED = [
    ("POST", ROOT + "/season%20one/submit", {}, SUBMIT_BODY, True, 200, {}, None),
    ("GET", ROOT + "/weekly/top", {"userId": [USER], "limit": ["5"]}, None, False, 200, TOP_CURRENT, None),
    ("GET", ROOT + "/weekly/top", {"userId": [USER], "limit": ["5"], "period": ["previous"]}, None, False, 200, TOP_PREVIOUS, None),
    ("GET", ROOT + "/weekly/rank", {"userId": [USER], "period": ["previous"]}, None, False, 200, RANK_PREVIOUS, None),
    ("GET", ROOT + "/fresh/around", {"userId": [USER], "range": ["3"], "period": ["previous"]}, None, False,
     404, coded(404, "Not Found", "NO_PREVIOUS_PERIOD"), None),
    ("GET", ROOT, {}, None, False, 200, BOARDS, None),
    ("GET", ROOT + "/weekly/reward", {"userId": [USER]}, None, True, 200, AVAILABLE, None),
    ("POST", CLAIM_PATH, {}, CLAIM_BODY, True, 200, {"reward": CLAIMED, "alreadyClaimed": False, "playerValues": VALUES}, None),
    ("POST", CLAIM_PATH, {}, CLAIM_BODY, True, 200, {"reward": CLAIMED, "alreadyClaimed": True, "playerValues": REPLAY_VALUES}, None),
    ("GET", ROOT + "/weekly/reward", {"userId": [USER], "community": ["true"]}, None, True, 200, BONUS, None),
    *[("POST", CLAIM_PATH, {"community": ["true"]}, CLAIM_BODY, True, 200,
       {"reward": BONUS_CLAIMED, "alreadyClaimed": repeat, "playerValues": BONUS_VALUES}, None)
      for repeat in (False, True)],
    ("POST", CLAIM_PATH, {}, CLAIM_BODY, True, 404, coded(404, "Not Found", "NO_REWARD"), None),
    ("POST", CLAIM_PATH, {}, CLAIM_BODY, True, 409, coded(409, "Conflict", "REWARD_NOT_FINAL"), None),
    ("POST", CLAIM_PATH, {}, CLAIM_BODY, True, 409, coded(409, "Conflict", "REWARD_CONFLICT"), None),
    ("POST", CLAIM_PATH, {}, CLAIM_BODY, True, 429, b"", {"Retry-After": "1"}),
]


class ContractHandler(BaseHTTPRequestHandler):
    requests_seen = 0
    failure = None

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")

    def _handle(self, method):
        index = type(self).requests_seen
        type(self).requests_seen += 1
        if index >= len(EXPECTED):
            self._reject(f"unexpected request {method} {self.path} (an unsigned or local-refused call reached the server)")
            return
        verb, path, query, body, session, status, response, headers = EXPECTED[index]
        url = urlparse(self.path)
        mismatches = []
        if (method, url.path, parse_qs(url.query)) != (verb, path, query):
            mismatches.append(f"request {index}: route {method} {self.path}")
        if self.headers.get("X-API-Key") != "project-key-720":
            mismatches.append("missing or incorrect X-API-Key")
        if session and self.headers.get("Authorization") != "Bearer session-token-720":
            mismatches.append("missing or incorrect Authorization")
        if method == "POST":
            raw = self.rfile.read(int(self.headers.get("Content-Length", "0")))
            try:
                actual = json.loads(raw)
            except json.JSONDecodeError as error:
                actual = f"invalid JSON: {error}"
            if actual != body:
                mismatches.append(f"request {index}: body={actual!r}")
        if mismatches:
            self._reject(", ".join(mismatches))
            return
        send_json(self, status, response, headers)

    def _reject(self, message):
        type(self).failure = message
        report_rejection(message)
        send_json(self, 422, {"message": message})

    def log_message(self, *_args):
        return


def main():
    server = HTTPServer(("127.0.0.1", 18720), ContractHandler)
    # The socket is bound and listening now. Tell the runner it may start Godot.
    ready_file = os.environ.get("MOCK_SERVER_READY_FILE")
    if ready_file:
        with open(ready_file, "w") as handle:
            handle.write("ready\n")
    server.timeout = 10
    for _ in EXPECTED:
        server.handle_request()
    # Grace period: no unsigned or locally refused call may reach the server.
    server.timeout = 1.5
    server.handle_request()
    if ContractHandler.failure:
        print(ContractHandler.failure, file=sys.stderr)
        return 1
    if ContractHandler.requests_seen != len(EXPECTED):
        print(f"expected {len(EXPECTED)} requests, got {ContractHandler.requests_seen}", file=sys.stderr)
        return 1
    print(f"Godot leaderboard contract server observed all {len(EXPECTED)} exact requests and no unsigned request")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
