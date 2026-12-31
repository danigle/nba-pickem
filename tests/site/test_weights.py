"""Team weights: how the commissioner's weekly games are picked."""
import pytest
from playwright.sync_api import expect


@pytest.fixture
def weights_page(page, db):
    db.league["is_commissioner"] = True
    page.goto("/weights.html")
    expect(page.get_by_role("button", name="Save weights")).to_be_visible()
    return page


def save(page):
    page.get_by_role("button", name="Save weights").click()
    expect(page.locator("#form-status")).to_contain_text("Weights saved")


def add(page, team):
    page.get_by_label("Add a team").select_option(label=team)
    page.get_by_role("button", name="Add team").click()


def test_reached_from_league_settings_and_shows_what_is_saved(page, db):
    db.league["is_commissioner"] = True
    page.goto("/settings.html")
    page.get_by_role("link", name="Change team weights").click()
    expect(page.get_by_label("At least one top-team game")).to_be_checked()
    expect(page.get_by_label("Which teams count")).to_have_value("6")
    expect(page.get_by_label("Weight for the Sacramento Kings")).to_have_value("2")
    expect(page.get_by_label("Weight for the Los Angeles Lakers")).to_have_value("top3")
    expect(page.locator("#effect-SAC")).to_have_text("In about 64% of weeks. A normal team: 47%.")
    page.get_by_role("link", name="League settings").click()
    expect(page.get_by_label("League name")).to_be_visible()


def test_other_players_see_no_form(page, db):
    page.goto("/weights.html")
    expect(page.locator("main")).to_contain_text("Only the commissioner")
    expect(page.locator("form")).to_have_count(0)
    assert not any("get_team_weights" in q for q in db.queries)


def test_saves_every_choice(weights_page, db):
    page = weights_page
    page.get_by_label("At least one, and favor top teams").check()
    page.get_by_label("Which teams count").select_option("2")
    page.get_by_label("Weight for the Sacramento Kings").select_option("0.25")
    expect(page.locator("#effect-LAL")).to_contain_text("ranked in the top 2")
    save(page)
    assert db.weights == {"top_mode": "favor", "top_teams": 2, "team_weights": {"LAL": "top3", "SAC": 0.25}}
    expect(page.get_by_role("button", name="Save weights")).to_be_focused()


def test_no_special_treatment_hides_the_top_teams_menu(weights_page, db):
    page = weights_page
    page.get_by_label("No special treatment").check()
    expect(page.get_by_label("Which teams count")).to_be_hidden()
    expect(page.locator("#effect-LAL")).to_contain_text("Never picked while")
    save(page)
    assert (db.weights["top_mode"], db.weights["top_teams"]) == ("off", 6)
    page.get_by_label("At least one top-team game").check()
    expect(page.get_by_label("Which teams count")).to_be_visible()


def test_three_teams_at_most_and_removing_one_makes_room(weights_page, db):
    page = weights_page
    page.get_by_role("button", name="Add team").click()
    expect(page.locator("#team-status")).to_contain_text("Choose a team")
    add(page, "Denver Nuggets")
    expect(page.get_by_label("Weight for the Denver Nuggets")).to_be_focused()
    expect(page.locator("#add")).to_contain_text("3 of 3 used")
    expect(page.get_by_label("Add a team")).to_have_count(0)

    page.get_by_role("button", name="Remove Los Angeles Lakers").click()
    expect(page.locator("#team-status")).to_contain_text("Lakers removed")
    expect(page.get_by_label("Add a team")).to_be_visible()
    expect(page.get_by_label("Add a team").locator("option", has_text="Sacramento")).to_have_count(0)
    save(page)
    assert db.weights["team_weights"] == {"SAC": 2, "DEN": 2}


def test_a_failed_save_is_announced_and_keeps_the_choices(weights_page, db):
    page = weights_page
    db.fail("update_team_weights")
    page.get_by_label("Weight for the Sacramento Kings").select_option("5")
    page.get_by_role("button", name="Save weights").click()
    expect(page.get_by_role("alert")).to_contain_text("Weights NOT saved: database is down")
    expect(page.get_by_label("Weight for the Sacramento Kings")).to_have_value("5")
    db.failing.clear()
    save(page)
    expect(page.get_by_role("alert")).to_be_empty()
    assert db.weights["team_weights"]["SAC"] == 5


def test_one_game_a_week_says_weights_do_nothing(page, db):
    db.league |= {"is_commissioner": True, "slate_size": 1}
    page.goto("/weights.html")
    expect(page.locator("#effect-SAC")).to_contain_text("No effect")
    page.get_by_label("No special treatment").check()
    expect(page.locator("#effect-SAC")).to_have_text("In about 14% of weeks. A normal team: 7%.")
