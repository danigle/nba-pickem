"""League settings: the commissioner's page."""
import re
from datetime import datetime, timedelta, timezone

from playwright.sync_api import expect


def open_as_commissioner(page, db):
    db.league["is_commissioner"] = True
    page.goto("/settings.html")
    expect(page.get_by_label("League name")).to_be_visible()


def test_commissioner_gets_there_from_the_menu_and_saves(page, db):
    db.league["is_commissioner"] = True
    page.goto("/index.html")
    page.get_by_role("button", name="Account menu").click()
    page.get_by_role("button", name="League settings").click()
    expect(page.get_by_label("League name")).to_have_value("NBA Pick'em")
    expect(page.get_by_label("Games per week")).to_have_value("7")

    page.get_by_label("League name").fill("  <b>Dunk</b> Dynasty ")
    page.get_by_label("Games per week").select_option("5")
    page.get_by_role("button", name="Save settings").click()
    expect(page.locator("#form-status")).to_contain_text("Settings saved")
    assert (db.league["name"], db.league["slate_size"]) == ("<b>Dunk</b> Dynasty", 5)
    expect(page.locator("h1")).to_have_text("🏀 <b>Dunk</b> Dynasty")
    expect(page.get_by_role("button", name="Save settings")).to_be_focused()

    page.goto("/standings.html")
    expect(page.locator("h1")).to_have_text("🏀 <b>Dunk</b> Dynasty")


def test_other_players_get_no_link_and_no_form(page, db):
    page.goto("/settings.html")
    expect(page.locator("main")).to_contain_text("Only the commissioner")
    expect(page.locator("form")).to_have_count(0)
    page.get_by_role("button", name="Account menu").click()
    expect(page.get_by_role("button", name="Change password")).to_be_visible()
    expect(page.get_by_role("button", name="League settings")).to_have_count(0)


def test_blank_name_and_failed_save_are_announced(page, db):
    open_as_commissioner(page, db)
    page.get_by_label("League name").fill("   ")
    page.get_by_role("button", name="Save settings").click()
    expect(page.get_by_role("alert")).to_contain_text("Enter a league name")
    expect(page.get_by_label("League name")).to_be_focused()

    db.fail("update_league")
    page.get_by_label("League name").fill("New name")
    page.get_by_role("button", name="Save settings").click()
    expect(page.get_by_role("alert")).to_contain_text("Settings NOT saved: database is down")
    expect(page.locator("h1")).to_have_text("🏀 NBA Pick'em")
    expect(page.get_by_label("League name")).to_have_value("New name")

    db.failing.clear()
    page.get_by_role("button", name="Save settings").click()
    expect(page.locator("#form-status")).to_contain_text("Settings saved")
    expect(page.get_by_role("alert")).to_be_empty()


def test_says_when_a_new_game_count_starts(page, db):
    today = datetime.now(timezone.utc).date()
    db.weeks = [{"week_num": 11, "start_date": str(today - timedelta(days=2)),
                 "end_date": str(today + timedelta(days=4)), "slate_generated_at": "2026-12-28T10:00:00Z"}]
    open_as_commissioner(page, db)
    expect(page.locator("#size-hint")).to_have_text(re.compile("Week 11's games are already set.*starts with Week 12"))
    db.weeks[0]["slate_generated_at"] = None
    page.reload()
    expect(page.locator("#size-hint")).to_contain_text("next slate that's picked")


def test_picks_still_work_when_league_settings_cannot_load(page, db):
    db.fail("get_my_leagues")
    page.goto("/index.html")
    expect(page.locator(".game")).to_have_count(2)
    expect(page.locator("h1")).to_have_text("🏀 NBA Pick'em")
