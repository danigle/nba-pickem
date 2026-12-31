"""The public rules page, and the ways a new player reaches it."""
import pytest
from playwright.sync_api import expect


@pytest.mark.signed_out
def test_readable_without_an_account_from_the_sign_in_page(page, db):
    page.goto("/index.html")
    page.get_by_role("link", name="See how it works").click()
    expect(page.get_by_role("heading", name="How it works")).to_be_visible()
    expect(page.locator("main")).to_contain_text("Email support for one")
    assert db.queries == []  # asks the database for nothing


@pytest.mark.signed_out
def test_says_to_create_an_account_once_sign_up_opens(page, db):
    db.open_sign_up()
    page.goto("/how-it-works.html")
    expect(page.locator("main")).to_contain_text("Choose Create an account on the sign-in page")
    expect(page.locator("main")).not_to_contain_text("Email support")


def test_an_invited_player_can_read_it_and_come_back(page, db):
    page.goto("/join.html#abc123")
    page.locator("main").get_by_role("link", name="How it works").click()
    expect(page.get_by_role("heading", name="How it works")).to_be_visible()
    page.go_back()
    expect(page.locator("main")).to_contain_text("Join Second League")


@pytest.mark.parametrize("path", ["index", "picks", "standings", "leagues", "settings", "weights", "join", "privacy", "how-it-works"])
def test_every_footer_links_to_it(page, db, path):
    page.goto(f"/{path}.html")
    expect(page.locator("footer").get_by_role("link", name="How it works")).to_have_attribute("href", "how-it-works.html")
