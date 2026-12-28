"""Changing weeks on Standings and Weekly Picks."""
import pytest
from playwright.sync_api import expect


def test_standings_slow_week_does_not_replace_a_newer_choice(page, db):
    page.goto("/standings.html")
    weekly = page.locator("#weekly")
    expect(weekly).to_contain_text("Leader of week 3")
    db.hold("weekly_standings:1")
    page.locator("#week").select_option("1")
    page.locator("#week").select_option("2")
    expect(weekly).to_contain_text("Leader of week 2")
    with page.expect_response("**/weekly_standings*week_id=eq.1*"):
        db.release("weekly_standings:1")
    page.wait_for_timeout(100)  # time for a stale response to do its damage
    expect(weekly).to_contain_text("Leader of week 2")


def test_weekly_picks_slow_week_does_not_replace_a_newer_choice(page, db):
    page.goto("/picks.html")
    points = page.locator("td.pts-col")
    expect(points).to_have_text("0")
    db.hold("get_week_picks:1")
    page.locator("#week").select_option("1")
    page.locator("#week").select_option("2")
    expect(points).to_have_text("2")
    with page.expect_response("**/get_week_picks"):
        db.release("get_week_picks:1")
    page.wait_for_timeout(100)
    expect(points).to_have_text("2")


@pytest.mark.parametrize("path, table, request_name", [
    ("/standings.html", "#weekly table", "weekly_standings"),
    ("/picks.html", "#grid table", "get_week_picks"),
])
def test_failed_week_change_says_so_and_recovers(page, db, path, table, request_name):
    page.goto(path)
    expect(page.locator(table)).to_be_visible()
    db.fail(f"{request_name}:1")
    page.locator("#week").select_option("1")
    error = page.get_by_role("status").filter(has_text="Couldn't load this week")
    expect(error).to_be_visible()
    expect(page.locator(table)).to_have_count(0)  # not last week's table under this week's label

    page.locator("#week").select_option("2")
    expect(page.locator(table)).to_be_visible()
    expect(error).to_have_count(0)


@pytest.mark.parametrize("path, table, request_name", [
    ("/standings.html", "#weekly table", "weekly_standings"),
    ("/picks.html", "#grid table", "get_week_picks"),
])
def test_old_week_is_not_shown_while_the_new_one_loads(page, db, path, table, request_name):
    page.goto(path)
    expect(page.locator(table)).to_be_visible()
    db.hold(f"{request_name}:1")
    page.locator("#week").select_option("1")
    expect(page.get_by_text("Loading…")).to_be_visible()
    expect(page.locator(table)).to_have_count(0)
    db.release(f"{request_name}:1")
    expect(page.locator(table)).to_be_visible()
