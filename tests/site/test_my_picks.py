from playwright.sync_api import expect


def card(page, n=0):
    return page.locator(".game").nth(n)


def team(page, abbr):
    return page.locator(".team-btn", has_text=abbr)


def test_failed_change_after_quick_retap_shows_the_pick_that_was_saved(page, db):
    db.hold("submit_pick:1")
    db.fail("submit_pick:2")
    page.goto("/index.html")
    team(page, "SAC").click()
    team(page, "BOS").click()
    db.release("submit_pick:1")

    expect(page.locator("#message")).to_contain_text("BOS NOT saved")
    assert db.picks == {10: 1}
    expect(team(page, "SAC")).to_have_attribute("aria-pressed", "true")
    expect(team(page, "BOS")).to_have_attribute("aria-pressed", "false")
    expect(card(page)).to_contain_text("✓ SAC is still your pick")


def test_tapping_back_and_forth_says_saving_until_the_last_save_lands(page, db):
    db.hold("submit_pick:2")
    page.goto("/index.html")
    for abbr in ("SAC", "BOS", "SAC"):
        team(page, abbr).click()
    page.wait_for_function("saved[10] === 1")  # the first tap is stored; two are still queued
    expect(card(page)).to_contain_text("Saving…")

    db.release("submit_pick:2")
    expect(card(page)).to_contain_text("✓ Pick saved")
    assert db.saves == [(10, 1), (10, 2), (10, 1)]
    expect(team(page, "SAC")).to_have_attribute("aria-pressed", "true")


def test_failed_first_pick_does_not_claim_an_earlier_pick(page, db):
    db.fail("submit_pick:1")
    page.goto("/index.html")
    team(page, "SAC").click()
    expect(page.locator("#message")).to_contain_text("SAC NOT saved")
    expect(page.locator("#message")).to_contain_text("no pick for this game yet")
    expect(card(page)).to_contain_text("No pick yet")


def test_failed_change_is_visible_on_the_card_when_the_banner_is_off_screen(page, db):
    db.games = [db.game(20 + i, 3, 4, db.games[0]["tipoff_utc"]) for i in range(6)] + [db.games[0]]
    db.picks = {10: 1}
    db.fail("submit_pick:2")
    page.goto("/index.html")
    team(page, "BOS").click()
    last = card(page, 6)
    expect(last.get_by_text("BOS not saved")).to_be_in_viewport()
    expect(last).to_contain_text("✓ SAC is still your pick")
    expect(page.locator("#message .notice")).not_to_be_in_viewport()

    db.failing.clear()  # a tap that works clears the error
    team(page, "BOS").click()
    expect(last).to_contain_text("✓ Pick saved")
    expect(last).not_to_contain_text("not saved")


def test_keyboard_focus_stays_on_the_team_after_a_pick(page, db):
    page.goto("/index.html")
    team(page, "SAC").focus()
    page.keyboard.press("Enter")
    expect(card(page)).to_contain_text("✓ Pick saved")
    expect(team(page, "SAC")).to_be_focused()
    page.evaluate("render()")  # what the 30-second refresh runs
    expect(team(page, "SAC")).to_be_focused()
    page.keyboard.press("Tab")
    expect(team(page, "BOS")).to_be_focused()


def test_saves_and_failures_are_announced(page, db):
    db.fail("submit_pick:4")
    page.goto("/index.html")
    status = page.get_by_role("status")
    team(page, "SAC").click()
    expect(status).to_contain_text("SAC saved at")
    team(page, "DEN").click()
    expect(status).to_contain_text("DEN NOT saved")


def test_game_locks_on_refresh_after_tipoff(page, db):
    page.goto("/index.html")
    expect(team(page, "SAC")).to_be_enabled()
    page.evaluate("games[0].tipoff_utc = new Date(Date.now() - 1000).toISOString(); render()")
    expect(team(page, "SAC")).to_be_disabled()
    expect(card(page)).to_contain_text("Locked")
    expect(team(page, "DEN")).to_be_enabled()


def test_each_team_shows_its_record_this_season(page, db):
    page.goto("/index.html")
    expect(team(page, "SAC").locator(".record")).to_contain_text("18-12")
    expect(page.get_by_role("button", name="BOS Celtics 24 wins, 7 losses")).to_be_visible()
    expect(team(page, "DEN").locator(".record")).to_contain_text("0-0")  # no finished games yet
    assert "team_records?select=team_id,wins,losses&season=eq.2026" in db.queries


def test_picks_still_work_when_records_do_not_load(page, db):
    db.fail("team_records")
    page.goto("/index.html")
    team(page, "SAC").click()
    expect(card(page)).to_contain_text("✓ Pick saved")
    expect(page.locator(".record")).to_have_count(0)
