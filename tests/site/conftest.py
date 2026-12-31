"""Browser tests for site/: the real pages in Chromium, with a fake Supabase.

    pip install -r tests/site/requirements.txt
    playwright install chromium
    pytest tests/site

Nothing here reaches the internet: every request that isn't for the local site
is answered by FakeSupabase or blocked.
"""
import functools
import json
import os
import re
import threading
import time
from datetime import datetime, timedelta, timezone
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import pytest
from playwright.sync_api import sync_playwright

SITE = Path(__file__).resolve().parents[2] / "site"
CONFIG = (SITE / "config.js").read_text()
SUPABASE_URL = re.search(r'supabaseUrl: "([^"]+)"', CONFIG).group(1)
PROJECT_REF = urlparse(SUPABASE_URL).hostname.split(".")[0]

SAC, BOS, LAL, DEN = 1, 2, 3, 4
TEAMS = [
    {"id": SAC, "abbreviation": "SAC", "name": "Kings", "full_name": "Sacramento Kings"},
    {"id": BOS, "abbreviation": "BOS", "name": "Celtics", "full_name": "Boston Celtics"},
    {"id": LAL, "abbreviation": "LAL", "name": "Lakers", "full_name": "Los Angeles Lakers"},
    {"id": DEN, "abbreviation": "DEN", "name": "Nuggets", "full_name": "Denver Nuggets"},
]


def fake_session(email):
    return {"access_token": "fake", "refresh_token": "fake", "token_type": "bearer",
            "expires_in": 86400, "expires_at": int(time.time()) + 86400,
            "user": {"id": "u1", "email": email}}


class FakeSupabase:
    """Canned league data. Tests can hold a request open or make it fail.

    hold(name) keeps matching requests waiting until release(name).
    fail(name) answers them with a 500. Names look like "submit_pick:2" (team id),
    "weekly_standings:1" or "get_week_picks:1" (week id).
    """

    def __init__(self):
        today = datetime.now(timezone.utc).date()
        self.weeks = [
            {"id": n, "league_id": 1, "season": 2026, "week_num": n, "is_test": False,
             "start_date": str(today - timedelta(days=30 - 7 * n)),
             "end_date": str(today - timedelta(days=24 - 7 * n))}
            for n in (1, 2, 3)
        ]
        tipoff = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
        self.games = [self.game(10, SAC, BOS, tipoff), self.game(11, LAL, DEN, tipoff)]
        self.league = {"league_id": 1, "name": "NBA Pick'em", "slate_size": 7, "is_commissioner": False}
        self.weights = {"top_weight": 2, "team_weights": {"LAL": 0.25, "SAC": 2}}
        self.me = {"player_id": 1, "display_name": "Daniel", "must_change_password": False}
        self.others = []      # the player's other leagues, shaped like self.league
        self.players = [{"id": 1, "display_name": "Daniel"}]
        self.invites = {"abc123": {"league_id": 2, "name": "Second League", "players": 4, "is_member": False}}
        self.code = "firstcode"
        self.invite_only = True
        self.site_key = ""    # Turnstile's; empty = sign-up closed, as in config.js until launch
        self.auth_settings = {"disable_signup": True, "mailer_autoconfirm": False}
        self.auth_calls = []  # (path, body) for every sign-in and sign-up
        self.bot_check = "ok"
        self.queries = []     # every data request: "name?query" or "name {body}"
        self.records = [{"team_id": SAC, "wins": 18, "losses": 12}, {"team_id": BOS, "wins": 24, "losses": 7}]
        self.picks = {}
        self.saves = []       # submit_pick calls the "database" accepted, in order
        self.failing = set()
        self.held = {}        # name -> routes waiting for release()

    @staticmethod
    def game(game_id, away, home, tipoff):
        return {"id": game_id, "season": 2026, "away_team_id": away, "home_team_id": home,
                "away_score": None, "home_score": None, "tipoff_utc": tipoff, "status": "scheduled"}

    def hold(self, name):
        self.held[name] = []

    def fail(self, name):
        self.failing.add(name)

    def release(self, name):
        for route in self.held.pop(name):
            self.answer(route, name)

    def handle(self, route):
        r = route.request
        self.queries.append(f"{r.url.split('/rest/v1/')[1]} {r.post_data or ''}".strip())
        name = self.name_of(r)
        if name in self.held:
            self.held[name].append(route)
        else:
            self.answer(route, name)

    @staticmethod
    def name_of(request):
        url = urlparse(request.url)
        resource = url.path.split("/")[-1]
        body = json.loads(request.post_data or "{}")
        week = parse_qs(url.query).get("week_id", ["eq."])[0].removeprefix("eq.")
        key = body.get("p_team_id") or body.get("p_week_id") or week
        return f"{resource}:{key}" if key else resource

    # ---------- Accounts ----------
    def open_sign_up(self, invite_only=False):
        """Invite links only, with no bot check (how it launches), or to everyone, with one."""
        self.invite_only = invite_only
        self.site_key = "" if invite_only else "test-key"
        self.auth_settings = {"disable_signup": False, "mailer_autoconfirm": True}

    def handle_config(self, route):
        route.fulfill(content_type="text/javascript",
                      body=CONFIG.replace('turnstileSiteKey: ""', f'turnstileSiteKey: "{self.site_key}"')
                      .replace("inviteOnly: true", f"inviteOnly: {str(self.invite_only).lower()}"))

    def handle_turnstile(self, route):
        """A stand-in bot check: a new token right away, or nothing if self.bot_check fails."""
        if self.bot_check == "blocked":
            route.abort()
            return
        route.fulfill(content_type="text/javascript", body="""
            let n = 0, opts;
            window.turnstile = {
              render(box, o) { opts = o; box.textContent = "bot check"; this.reset(); return "w1"; },
              reset() { setTimeout(() => opts.callback("token-" + ++n), 50); },
            };""")

    def handle_auth(self, route):
        path = urlparse(route.request.url).path.split("/auth/v1/")[1]
        if path == "settings":
            route.fulfill(json=self.auth_settings)
            return
        body = json.loads(route.request.post_data or "{}")
        self.auth_calls.append((path, body))
        token = body.get("gotrue_meta_security", {}).get("captcha_token")
        if self.site_key and not token:
            route.fulfill(status=400, json={"code": "captcha_failed", "message": "captcha protection: request disallowed (no captcha_token found)"})
        elif path == "signup" and self.invite_only and body["data"]["invite_code"] not in self.invites:
            route.fulfill(status=403, json={"code": "hook_error", "message": "This invite link no longer works. Ask the commissioner for a new one."})
        elif path == "signup" and body["email"] == "taken@example.com":
            route.fulfill(status=422, json={"code": "user_already_exists", "message": "User already registered"})
        elif path == "token" and body["password"] != "right-password":
            route.fulfill(status=400, json={"code": "invalid_credentials", "message": "Invalid login credentials"})
        else:
            route.fulfill(json=fake_session(body["email"]))

    def league_action(self, route, resource, args):
        if resource == "create_league":
            if len(self.others) >= 3:
                route.fulfill(status=400, json={"message": "You already run 3 leagues, which is the limit"})
                return
            self.others.append({"league_id": 9, "name": args["p_name"], "slate_size": args["p_slate_size"], "is_commissioner": True})
            route.fulfill(json=9)
        elif resource == "preview_invite":
            route.fulfill(json=[self.invites[args["p_code"]]] if args["p_code"] in self.invites else [])
        elif resource == "join_league":
            lg = self.invites[args["p_code"]]
            self.others.append({"league_id": lg["league_id"], "name": lg["name"], "slate_size": 7, "is_commissioner": False})
            route.fulfill(json=lg["league_id"])
        else:
            if resource == "remove_member":
                self.players = [p for p in self.players if p["id"] != args["p_player_id"]]
            self.code = "secondcode"
            route.fulfill(json=self.code)

    def answer(self, route, name):
        if name in self.failing:
            route.fulfill(status=500, json={"message": "database is down"})
            return
        resource, _, key = name.partition(":")
        if resource == "submit_pick":
            game_id = json.loads(route.request.post_data)["p_game_id"]
            self.picks[game_id] = int(key)
            self.saves.append((game_id, int(key)))
        if resource == "update_league":
            args = json.loads(route.request.post_data)
            self.league |= {"name": args["p_name"], "slate_size": args["p_slate_size"]}
        if resource == "update_team_weights":
            args = json.loads(route.request.post_data)
            self.weights = {k: args[f"p_{k}"] for k in self.weights}
        if resource == "create_player":
            self.me = {"player_id": 1, "must_change_password": False,
                       "display_name": json.loads(route.request.post_data)["p_name"]}
        if resource == "change_name":
            name = json.loads(route.request.post_data)["p_name"]
            if name.lower() == "matt":
                route.fulfill(status=400, json={"message": "Another player already has that name"})
                return
            self.me["display_name"] = " ".join(name.split())
        if resource in ("create_league", "join_league", "preview_invite", "replace_invite", "remove_member"):
            self.league_action(route, resource, json.loads(route.request.post_data))
            return
        # Weeks are recognizable: standings name the week, and Daniel's Weekly Picks
        # points are 1 in week 1, 2 in week 2 and 0 in week 3.
        correct = {"1": self.games[:1], "2": self.games[:2]}.get(key, [])
        data = {
            "get_me": [self.me] if self.me else [],
            "create_player": self.me and self.me["display_name"],
            "change_name": self.me and self.me["display_name"],
            "get_my_leagues": [lg for lg in [self.league, *self.others] if lg],
            "get_invite": self.code,
            "get_team_weights": [self.weights],
            "teams": TEAMS,
            "team_records": self.records,
            "weeks": self.weeks,
            "players_public": [{"id": 1, "display_name": self.me["display_name"] if self.me else "Daniel"}, *self.players[1:]],
            "season_standings": [{"display_name": "Daniel", "points": 50}],
            "weekly_standings": [{"display_name": f"Leader of week {key}", "points": 1}],
            "slate_games": [{"game_id": g["id"]} for g in self.games],
            "games": self.games,
            "get_my_picks": [{"game_id": g, "picked_team_id": t} for g, t in self.picks.items()],
            "get_week_picks": [{"player_id": 1, "game_id": g["id"], "is_correct": True,
                                "picked_team_id": g["away_team_id"]} for g in correct],
        }
        route.fulfill(json=data.get(resource))


class QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


@pytest.fixture(scope="session")
def site_url():
    server = ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(QuietHandler, directory=str(SITE)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{server.server_port}"
    server.shutdown()


@pytest.fixture(scope="session")
def browser():
    with sync_playwright() as p:
        # CHROMIUM_PATH: use a Chromium that's already on the machine.
        browser = p.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH"))
        yield browser
        browser.close()


@pytest.fixture
def db():
    return FakeSupabase()


@pytest.fixture
def page(browser, site_url, db, request):
    """A signed-in player's tab. Use page.goto("/index.html").
    Mark a test with @pytest.mark.signed_out to start without a session."""
    context = browser.new_context(base_url=site_url, viewport={"width": 375, "height": 800})
    context.route(lambda url: not url.startswith(site_url), lambda route: route.abort())
    context.route(f"{SUPABASE_URL}/rest/v1/**", db.handle)
    context.route(f"{SUPABASE_URL}/auth/v1/**", db.handle_auth)
    context.route("**/turnstile/v0/api.js*", db.handle_turnstile)
    context.route("**/config.js", db.handle_config)
    session = fake_session("player@example.com")
    if not request.node.get_closest_marker("signed_out"):
        context.add_init_script(
            f"localStorage.setItem('sb-{PROJECT_REF}-auth-token', {json.dumps(json.dumps(session))})")
    page = context.new_page()
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    yield page
    context.close()
    assert not errors, f"uncaught errors on the page: {errors}"
