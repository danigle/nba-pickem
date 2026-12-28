"""Change name: any player, from the account menu."""
import pytest
from playwright.sync_api import expect


def open_form(page, path="/index.html"):
    page.goto(path)
    page.get_by_role("button", name="Account menu").click()
    page.get_by_role("button", name="Change name").click()
    expect(page.get_by_label("Name", exact=True)).to_be_focused()


def test_player_changes_their_name(page, db):
    open_form(page)
    field = page.get_by_label("Name", exact=True)
    expect(field).to_have_value("Daniel")
    field.fill("  <b>Dunk</b>   Lord ")
    field.press("Enter")
    expect(page.get_by_role("status")).to_contain_text("Name saved. You're now <b>Dunk</b> Lord.")
    assert db.me["display_name"] == "<b>Dunk</b> Lord"
    expect(field).to_have_value("<b>Dunk</b> Lord")  # as the database stored it
    expect(page.get_by_role("button", name="Account menu")).to_contain_text("<b>Dunk</b> Lord")
    expect(page.get_by_role("button", name="Save name")).to_be_focused()

    page.get_by_role("button", name="Done").click()
    expect(page.locator("#subhead")).to_contain_text("Hi, <b>Dunk</b> Lord")


def test_blank_taken_and_failed_names_are_announced(page, db):
    open_form(page)
    field = page.get_by_label("Name", exact=True)
    alert = page.get_by_role("alert")
    save = page.get_by_role("button", name="Save name")

    field.fill("   ")
    save.click()
    expect(alert).to_contain_text("Enter a name")
    expect(field).to_be_focused()

    field.fill("matt")
    save.click()
    expect(alert).to_contain_text("Name NOT saved: Another player already has that name")
    expect(field).to_be_focused()
    expect(field).to_have_value("matt")
    expect(page.get_by_role("button", name="Account menu")).to_contain_text("Daniel")

    db.fail("change_name")
    field.fill("Dunk Lord")
    save.click()
    expect(alert).to_contain_text("Name NOT saved: database is down")

    db.failing.clear()
    save.click()
    expect(page.get_by_role("status")).to_contain_text("Name saved")
    expect(alert).to_be_empty()


def test_account_without_a_player_picks_a_name_first(page, db):
    db.me = None
    page.goto("/index.html")
    expect(page.get_by_role("button", name="Account menu: player@example.com")).to_be_visible()
    field = page.get_by_label("Name", exact=True)
    expect(field).to_be_focused()
    page.get_by_role("button", name="Continue").click()
    expect(page.get_by_role("alert")).to_contain_text("Enter a name")
    db.fail("create_player")
    field.fill("Zed")
    field.press("Enter")
    expect(page.get_by_role("alert")).to_contain_text("Name NOT saved: database is down")
    db.failing.clear()
    field.press("Enter")
    expect(page.locator("#subhead")).to_contain_text("Hi, Zed")


@pytest.mark.parametrize("path", ["/index.html", "/picks.html", "/standings.html", "/settings.html"])
def test_longest_name_fits_a_small_phone(page, db, path):
    db.me["display_name"] = "W" * 20
    db.league["name"] = "W" * 40
    page.set_viewport_size({"width": 320, "height": 700})
    if path == "/picks.html":  # the pinned name column leaves room for the games
        page.goto(path)
        name = page.locator("td.player-col").bounding_box()
        assert name["width"] <= 190, name
    open_form(page, path)
    expect(page.locator("#account-name")).to_have_text("W" * 20)
    width = page.evaluate("document.documentElement.scrollWidth")
    assert width <= 320, f"{path} scrolls sideways: {width}px"
