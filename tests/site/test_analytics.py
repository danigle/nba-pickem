"""The events sent to Umami. In every other test Umami is blocked, as with an ad blocker."""
import pytest
from playwright.sync_api import expect


@pytest.fixture
def events(page):
    """Everything passed to umami.track(), kept across page loads."""
    sent = []
    page.expose_function("recordEvent", lambda args: sent.append(args))
    page.add_init_script("window.umami = { track: (...args) => { recordEvent(args); } };")
    return sent


def test_each_stored_pick_counts_and_a_failed_one_does_not(page, db, events):
    page.goto("/index.html")
    message = page.locator("#message")
    page.locator(".team-btn", has_text="SAC").click()
    expect(message).to_contain_text("SAC saved")
    page.locator(".team-btn", has_text="BOS").click()
    expect(message).to_contain_text("BOS saved")
    db.fail("submit_pick:3")
    page.locator(".team-btn", has_text="LAL").click()
    expect(message).to_contain_text("LAL NOT saved")
    assert events == [["Pick saved"], ["Pick saved"]]


@pytest.mark.parametrize("path", ["/picks.html", "/standings.html"])
def test_only_choosing_a_week_counts_as_a_change(page, db, events, path):
    page.goto(path)
    expect(page.locator("table").first).to_be_visible()
    assert events == []
    page.locator("#week").select_option("1")
    expect(page.locator("table").first).to_be_visible()
    assert events == [["Week changed"]]


def test_league_created(page, db, events):
    page.goto("/leagues.html")
    page.get_by_label("League name").fill("Secret Name")
    db.fail("create_league")
    page.get_by_role("button", name="Create league").click()
    expect(page.get_by_role("alert")).to_contain_text("NOT created")
    assert events == []
    db.failing.clear()
    page.get_by_role("button", name="Create league").click()
    expect(page.locator("main")).to_contain_text("Secret Name is ready")
    assert events == [["League created"]]


def test_league_joined(page, db, events):
    page.goto("/join.html#abc123")
    page.get_by_role("button", name="Join league").click()
    expect(page.locator("h1")).to_have_text("🏀 Second League")
    assert events == [["League joined"]]


@pytest.mark.signed_out
def test_signed_in(page, db, events):
    page.goto("/index.html")
    page.get_by_label("Email").fill("player@example.com")
    page.get_by_label("Password").fill("wrong")
    page.get_by_role("button", name="Sign in").click()
    expect(page.get_by_role("alert")).to_contain_text("Wrong email or password")
    assert events == []
    page.get_by_label("Password").fill("right-password")
    page.get_by_role("button", name="Sign in").click()
    expect(page.locator("#subhead")).to_contain_text("Hi, Daniel")
    assert events == [["Signed in"]]


@pytest.mark.signed_out
def test_account_created(page, db, events):
    db.open_sign_up()
    db.me = db.league = None
    page.goto("/index.html")
    page.get_by_role("button", name="Create an account").click()
    page.get_by_label("Email").fill("new@example.com")
    page.get_by_label("Password", exact=True).fill("long enough")
    page.get_by_label("Confirm password").fill("long enough")
    page.get_by_role("button", name="Create account").click()
    expect(page.get_by_label("Name", exact=True)).to_be_visible()
    assert events == [["Account created"]]
