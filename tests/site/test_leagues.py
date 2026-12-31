"""My leagues, invite links, and switching between leagues."""
import pytest
from playwright.sync_api import expect

SECOND = {"league_id": 2, "name": "Second League", "slate_size": 5, "is_commissioner": False}


def test_create_a_league_then_get_its_invite_link(page, db):
    page.goto("/index.html")
    page.get_by_role("button", name="Account menu").click()
    page.get_by_role("button", name="My leagues").click()
    create = page.get_by_role("button", name="Create league")
    create.click()
    expect(page.get_by_role("alert")).to_contain_text("Enter a league name")
    expect(page.get_by_label("League name")).to_be_focused()

    page.get_by_label("League name").fill(" <i>Hoop</i> Dreams ")
    page.get_by_label("Games per week").select_option("5")
    db.fail("create_league")
    create.click()
    expect(page.get_by_role("alert")).to_contain_text("League NOT created: database is down")
    db.failing.clear()
    create.click()
    expect(page.locator("h1")).to_have_text("🏀 <i>Hoop</i> Dreams")
    expect(page.locator("main")).to_contain_text("<i>Hoop</i> Dreams is ready")
    expect(page.get_by_label("Invite link")).to_have_value(page.url.split("/settings")[0] + "/join.html#firstcode")
    assert page.url.endswith("/settings.html")


def test_switching_leagues_changes_every_page_and_sticks(page, db):
    db.others = [SECOND]
    db.weeks += [{**w, "id": w["id"] + 10, "league_id": 2} for w in db.weeks]
    page.goto("/leagues.html")
    expect(page.get_by_text("Showing now")).to_have_count(1)
    page.get_by_role("button", name="Switch to Second League").click()
    expect(page.locator("h1")).to_have_text("🏀 Second League")
    expect(page.locator(".game")).to_have_count(2)
    page.locator(".team-btn").first.click()
    expect(page.locator(".pick-state.ok")).to_have_count(1)
    assert '"p_league_id":2' in [q for q in db.queries if q.startswith("rpc/submit_pick")][-1]

    for path, resource in (("/picks.html", "players_public"), ("/standings.html", "season_standings")):
        db.queries.clear()
        page.goto(path)
        expect(page.locator("h1")).to_have_text("🏀 Second League")
        expect(page.locator("table").first).to_be_visible()
        assert "league_id=eq.2" in next(q for q in db.queries if q.startswith(resource))


def test_a_league_the_player_left_falls_back_to_their_first(page, db):
    page.goto("/index.html")
    page.evaluate("localStorage.setItem('pickem_league', '77')")
    page.reload()
    expect(page.locator("h1")).to_have_text("🏀 NBA Pick'em")
    expect(page.locator(".game")).to_have_count(2)


def test_if_leagues_cannot_load_two_leagues_never_mix(page, db):
    db.fail("get_my_leagues")
    db.weeks += [{**w, "id": w["id"] + 10, "league_id": 2} for w in db.weeks]
    page.goto("/standings.html")
    expect(page.locator("#week option")).to_have_count(3)


def test_join_with_an_invite_link(page, db):
    page.goto("/join.html#abc123")
    expect(page.locator("main")).to_contain_text("Join Second League")
    db.fail("join_league")
    page.get_by_role("button", name="Join league").click()
    expect(page.get_by_role("alert")).to_contain_text("Not joined: database is down")
    db.failing.clear()
    db.weeks += [{**w, "id": w["id"] + 10, "league_id": 2} for w in db.weeks]
    page.get_by_role("button", name="Join league").click()
    expect(page.locator("h1")).to_have_text("🏀 Second League")


def test_dead_and_already_used_links(page, db):
    page.goto("/join.html#nope")
    expect(page.locator("main")).to_contain_text("This invite link doesn't work")
    db.invites["abc123"]["is_member"] = True
    page.goto("/join.html#abc123")
    expect(page.locator("main")).to_contain_text("You're already in Second League")
    expect(page.get_by_role("button", name="Open league")).to_be_visible()


@pytest.mark.signed_out
def test_signed_out_invite_asks_to_sign_in_and_keeps_the_link(page, db):
    page.goto("/join.html#abc123")
    expect(page.locator("main")).to_contain_text("You're invited to a league. Once you're signed in, you can join it.")
    expect(page.locator(".notice")).to_contain_text("No account yet? Email support to get one, then open this link again.")
    expect(page.get_by_label("Email")).to_be_visible()
    assert page.url.endswith("#abc123")


def test_settings_say_who_the_invite_link_works_for(page, db):
    db.league["is_commissioner"] = True
    page.goto("/settings.html")
    expect(page.locator("#invite")).to_contain_text("only works for people who already have an account")
    db.open_sign_up()
    page.reload()
    expect(page.locator("#invite")).to_contain_text("New players can create an account from it")
    expect(page.locator("#invite")).not_to_contain_text("already have an account")


def test_a_player_in_no_league_is_told_what_to_do(page, db):
    db.league = None
    for path in ("/index.html", "/picks.html", "/standings.html", "/settings.html"):
        page.goto(path)
        expect(page.locator("main")).to_contain_text("You're not in a league yet")
    page.get_by_role("link", name="create your own league").click()
    expect(page.get_by_label("League name")).to_be_visible()


def test_a_new_league_has_no_games_yet(page, db):
    db.weeks = []
    for path in ("/index.html", "/picks.html"):
        page.goto(path)
        expect(page.locator("main")).to_contain_text("first games are picked on a Monday")
    page.goto("/standings.html")
    expect(page.locator("main")).to_contain_text("No standings yet")


def test_commissioner_replaces_the_link_and_removes_a_player(page, db):
    db.players.append({"id": 2, "display_name": "Matt"})
    db.league["is_commissioner"] = True
    page.goto("/settings.html")
    link = page.get_by_label("Invite link")
    page.get_by_role("button", name="Replace link").click()
    expect(page.get_by_role("button", name="Cancel")).to_be_focused()
    page.keyboard.press("Escape")
    expect(page.get_by_role("button", name="Replace link")).to_be_focused()
    assert db.code == "firstcode"
    page.get_by_role("button", name="Replace link").click()
    page.get_by_role("button", name="Yes, replace it").click()
    expect(link).to_have_value(page.url.split("/settings")[0] + "/join.html#secondcode")
    expect(page.locator("#invite-status")).to_contain_text("New link ready")

    expect(page.locator("#players li")).to_have_count(2)
    page.get_by_role("button", name="Remove Matt").click()
    db.fail("remove_member")
    page.get_by_role("button", name="Yes, remove").click()
    expect(page.locator("#players-status")).to_contain_text("Matt NOT removed")
    expect(page.get_by_role("button", name="Remove Matt")).to_be_focused()
    db.failing.clear()
    page.get_by_role("button", name="Remove Matt").click()
    page.get_by_role("button", name="Yes, remove").click()
    expect(page.locator("#players-status")).to_contain_text("Matt removed")
    expect(page.locator("#players-title")).to_be_focused()
    expect(page.locator("#players li")).to_have_count(1)
    assert [p["display_name"] for p in db.players] == ["Daniel"]


@pytest.mark.parametrize("path", ["/leagues.html", "/join.html#abc123", "/settings.html"])
def test_long_names_fit_a_small_phone(page, db, path):
    db.league |= {"name": "W" * 40, "is_commissioner": True}
    db.others = [{**SECOND, "name": "M" * 40}]
    db.invites["abc123"]["name"] = "W" * 40
    db.players.append({"id": 2, "display_name": "W" * 20})
    page.set_viewport_size({"width": 320, "height": 700})
    page.goto(path)
    expect(page.locator(".card").first).to_be_visible()
    if path == "/settings.html":
        page.get_by_role("button", name="Remove W").click()
    width = page.evaluate("document.documentElement.scrollWidth")
    assert width <= 320, f"{path} scrolls sideways: {width}px"
