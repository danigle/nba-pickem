"""Signing in and creating an account, with a stand-in for Cloudflare's bot check."""
import pytest
from playwright.sync_api import expect

pytestmark = pytest.mark.signed_out
CONTACT = "mailto:nba-pickem@dackie.com"


def fill_sign_up(page, email="new@example.com", password="long enough", confirm=None):
    page.get_by_label("Email").fill(email)
    page.get_by_label("Password", exact=True).fill(password)
    page.get_by_label("Confirm password").fill(password if confirm is None else confirm)
    page.get_by_role("button", name="Create account").click()


def test_closed_sign_up_offers_no_form_and_says_who_to_email(page, db):
    page.goto("/index.html")
    help_link = page.get_by_role("link", name="Email support")
    expect(help_link).to_have_count(2)  # forgotten password, new here
    expect(help_link.first).to_have_attribute("href", CONTACT)
    expect(page.get_by_role("button", name="Create an account")).to_have_count(0)


@pytest.mark.parametrize("settings", [
    {"disable_signup": True, "mailer_autoconfirm": True},
    {"disable_signup": False, "mailer_autoconfirm": False},  # would wait for an email nobody sends
])
def test_half_finished_setup_keeps_sign_up_closed(page, db, settings):
    db.open_sign_up()
    db.auth_settings = settings
    page.goto("/index.html")
    expect(page.locator("#new-here")).to_contain_text("for an account")
    expect(page.get_by_role("button", name="Create an account")).to_have_count(0)


def test_sign_in_sends_a_fresh_bot_check_token_each_time(page, db):
    db.open_sign_up()
    page.goto("/index.html")
    page.get_by_label("Email").fill("player@example.com")
    page.get_by_label("Password").fill("wrong")
    page.get_by_role("button", name="Sign in").click()
    expect(page.get_by_role("alert")).to_contain_text("Wrong email or password")
    expect(page.get_by_role("alert").get_by_role("link", name="email support")).to_have_attribute("href", CONTACT)
    page.get_by_label("Password").fill("right-password")
    page.get_by_role("button", name="Sign in").click()
    expect(page.locator("#subhead")).to_contain_text("Hi, Daniel")
    tokens = [body["gotrue_meta_security"]["captcha_token"] for _, body in db.auth_calls]
    assert tokens == ["token-1", "token-2"]


def test_sign_in_works_without_a_bot_check_set_up(page, db):
    page.goto("/index.html")
    expect(page.locator(".bot-check")).to_be_empty()
    page.get_by_label("Email").fill("player@example.com")
    page.get_by_label("Password").fill("right-password")
    page.get_by_role("button", name="Sign in").click()
    expect(page.locator("#subhead")).to_contain_text("Hi, Daniel")


def test_a_blocked_bot_check_is_explained(page, db):
    db.open_sign_up()
    db.bot_check = "blocked"
    page.goto("/index.html")
    page.get_by_role("button", name="Create an account").click()
    fill_sign_up(page)
    expect(page.get_by_role("alert")).to_contain_text("The bot check didn't finish")


def test_sign_up_mistakes_are_announced_and_nothing_is_sent(page, db):
    db.open_sign_up()
    page.goto("/index.html")
    page.get_by_role("button", name="Create an account").click()
    expect(page.get_by_label("Email")).to_be_focused()
    alert = page.get_by_role("alert")
    fill_sign_up(page, email="new@")
    expect(alert).to_contain_text("Enter your email address")
    fill_sign_up(page, password="short")
    expect(alert).to_contain_text("at least 8 characters")
    fill_sign_up(page, confirm="different one")
    expect(alert).to_contain_text("don't match")
    expect(page.get_by_label("Confirm password")).to_be_focused()
    assert db.auth_calls == []
    fill_sign_up(page, email="taken@example.com")
    expect(alert).to_contain_text("That email already has an account")


def test_an_invited_stranger_signs_up_picks_a_name_and_joins(page, db):
    db.open_sign_up()
    db.me = db.league = None
    page.goto("/join.html#abc123")
    page.get_by_role("button", name="Create an account").click()
    expect(page.locator("main")).to_contain_text("You're invited to a league")
    expect(page.locator("main")).not_to_contain_text("No account yet?")
    fill_sign_up(page)
    page.get_by_label("Name", exact=True).fill("Zed")
    page.get_by_role("button", name="Continue").click()
    expect(page.locator("main")).to_contain_text("Join Second League")
    expect(page.locator("main")).to_contain_text("You'll show up as Zed")
    page.get_by_role("button", name="Join league").click()
    expect(page.locator("h1")).to_have_text("🏀 Second League")
    assert db.auth_calls[0][1]["gotrue_meta_security"]["captcha_token"].startswith("token-")


def test_invite_link_sign_up_needs_no_bot_check(page, db):
    db.open_sign_up(invite_only=True)
    db.me = db.league = None
    page.goto("/join.html#abc123")
    expect(page.locator(".notice")).to_contain_text("No account yet? Choose Create an account.")
    page.get_by_role("button", name="Create an account").click()
    page.get_by_role("button", name="I have an account").click()  # there and back keeps the invite
    page.get_by_role("button", name="Create an account").click()
    fill_sign_up(page)
    page.get_by_label("Name", exact=True).fill("Zed")
    page.get_by_role("button", name="Continue").click()
    page.get_by_role("button", name="Join league").click()
    expect(page.locator("h1")).to_have_text("🏀 Second League")
    assert db.auth_calls[0][1]["data"] == {"invite_code": "abc123"}


def test_without_an_invite_link_there_is_no_sign_up_form(page, db):
    db.open_sign_up(invite_only=True)
    for path in ("/index.html", "/join.html"):
        page.goto(path)
        expect(page.locator("#new-here")).to_contain_text("Open your invite link to create an account")
        expect(page.get_by_role("button", name="Create an account")).to_have_count(0)
    page.goto("/how-it-works.html")
    expect(page.locator("main")).to_contain_text("Open the invite link from your league's commissioner")


def test_a_replaced_invite_link_is_explained(page, db):
    db.open_sign_up(invite_only=True)
    page.goto("/join.html#old")
    page.get_by_role("button", name="Create an account").click()
    fill_sign_up(page)
    expect(page.get_by_role("alert")).to_contain_text("This invite link no longer works")


def test_privacy_page_needs_no_account(page, db):
    page.goto("/index.html")
    page.get_by_role("link", name="Privacy").click()
    expect(page.get_by_role("link", name="nba-pickem@dackie.com")).to_have_attribute("href", CONTACT)
