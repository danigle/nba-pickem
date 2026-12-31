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
    expect(page.get_by_label("Weight for the top 6 teams")).to_have_value("2")
    expect(page.get_by_label("Weight for the Sacramento Kings")).to_have_value("2")
    expect(page.get_by_label("Weight for the Los Angeles Lakers")).to_have_value("0.25")
    expect(page.locator("#effect-SAC")).to_have_text("In about 62% of weeks. A 1× team: 43%.")
    page.get_by_role("link", name="League settings").click()
    expect(page.get_by_label("League name")).to_be_visible()


def test_other_players_see_no_form(page, db):
    page.goto("/weights.html")
    expect(page.locator("main")).to_contain_text("Only the commissioner")
    expect(page.locator("form")).to_have_count(0)
    assert not any("get_team_weights" in q for q in db.queries)


def test_saves_every_choice(weights_page, db):
    page = weights_page
    page.get_by_label("Weight for the top 6 teams").select_option("3")
    page.get_by_label("Weight for the Sacramento Kings").select_option("always")
    expect(page.locator("#effect-SAC")).to_have_text("Every week they play Thursday to Sunday.")
    page.get_by_label("Weight for the Los Angeles Lakers").select_option("0")
    expect(page.locator("#effect-LAL")).to_have_text("Never picked.")
    save(page)
    assert db.weights == {"top_weight": 3, "team_weights": {"LAL": 0, "SAC": "always"}}
    expect(page.get_by_role("button", name="Save weights")).to_be_focused()


def test_the_top_team_weight_changes_everyones_odds(weights_page, db):
    page = weights_page
    expect(page.locator("#effect-top")).to_contain_text("Each is in about 62% of weeks. A 1× team: 43%.")
    page.get_by_label("Weight for the top 6 teams").select_option("1")
    expect(page.locator("#effect-top")).to_contain_text("No extra chances")
    expect(page.locator("#effect-SAC")).to_have_text("In about 66% of weeks. A 1× team: 47%.")
    page.get_by_role("button", name="Remove Sacramento Kings").click()  # redraws the list
    expect(page.get_by_label("Weight for the top 6 teams")).to_have_value("1")


def test_three_teams_at_most_and_removing_one_makes_room(weights_page, db):
    page = weights_page
    page.get_by_role("button", name="Add team").click()
    expect(page.locator("#team-status")).to_contain_text("Choose a team")
    add(page, "Denver Nuggets")
    expect(page.get_by_label("Weight for the Denver Nuggets")).to_be_focused()
    expect(page.locator("#add")).to_contain_text("3 of 3 teams added")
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
    page.get_by_label("Weight for the Sacramento Kings").select_option("3")
    page.get_by_role("button", name="Save weights").click()
    expect(page.get_by_role("alert")).to_contain_text("Weights NOT saved: database is down")
    expect(page.get_by_label("Weight for the Sacramento Kings")).to_have_value("3")
    db.failing.clear()
    save(page)
    expect(page.get_by_role("alert")).to_be_empty()
    assert db.weights["team_weights"]["SAC"] == 3


def test_says_when_always_teams_cannot_all_fit(page, db):
    db.league |= {"is_commissioner": True, "slate_size": 1}
    db.weights["team_weights"] = {"LAL": "always", "SAC": "always"}
    page.goto("/weights.html")
    expect(page.locator("#effect-SAC")).to_contain_text("fits in 1 game a week")
    page.get_by_label("Weight for the Los Angeles Lakers").select_option("0.5")
    expect(page.locator("#effect-SAC")).to_have_text("Every week they play Thursday to Sunday.")
