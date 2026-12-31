from collections import Counter
from dataclasses import replace
from datetime import date, datetime, timedelta, timezone

import slate
from slate import Game, Prefs

TEAMS = ["ATL", "BOS", "BKN", "CHA", "CHI", "CLE", "DAL", "DEN", "DET", "GSW",
         "HOU", "IND", "LAC", "LAL", "MEM", "MIA", "MIL", "MIN", "NOP", "NYK",
         "OKC", "ORL", "PHI", "PHX", "POR", "SAC", "SAS", "TOR", "UTA", "WAS"]
T0 = datetime(2026, 10, 22, 23, 0, tzinfo=timezone.utc)


def league_prefs(weights=None, top=2):
    return Prefs.from_league({"top_weight": top, "team_weights": weights or {}})


PREFS = league_prefs({"SAC": 2, "LAL": 0})


def make_pool(pairs):
    return [Game(i + 1, h, a, T0 + timedelta(hours=i)) for i, (h, a) in enumerate(pairs)]


def full_week_pool():
    """30 games: every team plays twice across Thu–Sun."""
    pairs = [(TEAMS[i], TEAMS[(i + 1) % 30]) for i in range(30)]
    return make_pool(pairs)


def top_six_then_rest(top):
    return top + [t for t in TEAMS if t not in top]


def teams_in(games):
    return Counter(t for g in games for t in g.teams)


# ---------- Weeks ----------

def test_week_numbers():
    week1 = date(2026, 10, 19)
    assert slate.week_num_for(week1, date(2026, 10, 20)) == 1   # opening night
    assert slate.week_num_for(week1, date(2026, 10, 25)) == 1   # Sunday
    assert slate.week_num_for(week1, date(2026, 10, 26)) == 2   # next Monday
    assert slate.week_num_for(week1, date(2026, 10, 18)) == 0   # before season
    assert slate.week_dates(week1, 2) == (date(2026, 10, 26), date(2026, 11, 1))


def test_slate_window_is_thu_through_sun_pacific():
    start, end = slate.slate_window(date(2026, 10, 19))
    assert start == datetime(2026, 10, 22, 7, 0, tzinfo=timezone.utc)   # Thu 00:00 PDT
    assert end == datetime(2026, 10, 26, 7, 0, tzinfo=timezone.utc)     # Mon 00:00 PDT


def test_slate_window_handles_standard_time():
    start, _ = slate.slate_window(date(2026, 11, 30))
    assert start == datetime(2026, 12, 3, 8, 0, tzinfo=timezone.utc)    # Thu 00:00 PST


# ---------- Ranking ----------

def test_rank_teams_by_pct_then_wins():
    records = {"BOS": (10, 2), "SAC": (5, 1), "OKC": (12, 2)}
    ranking = slate.rank_teams(records, ["BOS", "SAC", "OKC", "ATL"])
    assert ranking == ["OKC", "BOS", "SAC", "ATL"]  # .857, .833 (10 W), .833 (5 W), 0-0


# ---------- Slate ----------

def test_full_week_has_seven_games_no_repeats():
    games, notes = slate.pick_slate(full_week_pool(), TEAMS, PREFS, "2026-5")
    assert len(games) == 7
    assert max(teams_in(games).values()) == 1
    assert not any("Relaxed" in n for n in notes)


def test_same_seed_same_slate():
    pool = full_week_pool()
    a, _ = slate.pick_slate(pool, TEAMS, PREFS, "2026-5")
    b, _ = slate.pick_slate(list(reversed(pool)), TEAMS, PREFS, "2026-5")
    assert [g.id for g in a] == [g.id for g in b]


def test_different_seeds_differ():
    pool = full_week_pool()
    slates = {tuple(g.id for g in slate.pick_slate(pool, TEAMS, PREFS, f"2026-{w}")[0])
              for w in range(1, 10)}
    assert len(slates) > 1


def test_a_never_team_is_never_picked():
    for week in range(1, 60):
        games, _ = slate.pick_slate(full_week_pool(), TEAMS, PREFS, f"2026-{week}")
        assert "LAL" not in teams_in(games)


def test_kings_weight_favors_kings():
    kings_weeks = 0
    for week in range(1, 201):
        games, _ = slate.pick_slate(full_week_pool(), TEAMS, PREFS, f"2026-{week}")
        kings_weeks += "SAC" in teams_in(games)
    neutral = league_prefs({"LAL": 0})
    neutral_weeks = sum(
        "SAC" in teams_in(slate.pick_slate(full_week_pool(), TEAMS, neutral, f"2026-{w}")[0])
        for w in range(1, 201))
    assert kings_weeks > neutral_weeks


def test_light_week_uses_every_eligible_game():
    pool = make_pool([("SAC", "BOS"), ("CHI", "CLE"), ("DAL", "DEN"), ("DET", "GSW")])
    games, notes = slate.pick_slate(pool, TEAMS, PREFS, "2026-20")
    assert len(games) == 4


def test_light_week_still_excludes_lakers():
    pool = make_pool([("LAL", "BOS"), ("CHI", "CLE"), ("DAL", "DEN")])
    games, _ = slate.pick_slate(pool, TEAMS, PREFS, "2026-20")
    assert len(games) == 2 and "LAL" not in teams_in(games)


def test_empty_week():
    games, notes = slate.pick_slate([], TEAMS, PREFS, "2026-18")
    assert games == []


def test_relaxing_prefers_kings():
    # Only 6 games avoid repeats; 7th must repeat a team. SAC is priority.
    pairs = [("ATL", "BOS"), ("CHA", "CHI"), ("CLE", "DAL"), ("DEN", "DET"),
             ("GSW", "HOU"), ("SAC", "IND"),
             ("SAC", "ATL"), ("CHA", "DEN")]
    games, notes = slate.pick_slate(make_pool(pairs), TEAMS, PREFS, "2026-9")
    assert len(games) == 7
    assert teams_in(games)["SAC"] == 2
    assert any("Relaxed" in n for n in notes)


# ---------- Team weights ----------

def count_weeks(prefs, team, weeks=200):
    return sum(team in teams_in(slate.pick_slate(full_week_pool(), TEAMS, prefs, f"2026-{w}")[0])
               for w in range(weeks))


def test_never_means_never_even_for_the_best_team():
    assert count_weeks(league_prefs({"ATL": 0}), "ATL") == 0  # TEAMS doubles as the ranking: ATL is 1st
    assert count_weeks(league_prefs({"ATL": 0}, top=3), "ATL") == 0


def test_low_and_high_weights():
    low, normal, high = (count_weeks(league_prefs(w), "SAC") for w in ({"SAC": 0.25}, {}, {"SAC": 3}))
    assert low < normal < high


# ---------- "Always" teams ----------

ALWAYS = league_prefs({"SAC": "always"})


def test_always_means_every_week_with_a_game():
    assert count_weeks(ALWAYS, "SAC") == 200
    assert count_weeks(league_prefs({"SAC": "always"}, top=1), "SAC") == 200
    games, notes = slate.pick_slate(make_pool([("ATL", "BOS")]), TEAMS, ALWAYS, "2026-5")
    assert len(games) == 1 and "No game for always-include teams: SAC" in notes


def test_three_always_teams_without_repeats():
    prefs = league_prefs({"SAC": "always", "DEN": "always", "MIA": "always"})
    for week in range(100):
        games, _ = slate.pick_slate(full_week_pool(), TEAMS, prefs, f"2026-{week}")
        teams = teams_in(games)
        assert len(games) == 7 and max(teams.values()) == 1
        assert {"SAC", "DEN", "MIA"} <= teams.keys()


def test_two_always_teams_playing_each_other_use_one_game():
    pool = make_pool([("SAC", "DEN"), ("SAC", "ATL"), ("DEN", "BOS"), ("CHI", "CLE")])
    prefs = league_prefs({"SAC": "always", "DEN": "always"})
    for week in range(20):  # either their game together, or one each: never the same team twice
        games, _ = slate.pick_slate(pool, TEAMS, prefs, f"2026-{week}", 2)
        assert {"SAC", "DEN"} <= teams_in(games).keys() and max(teams_in(games).values()) == 1


def test_always_teams_share_an_opponent_if_they_must():
    pool = make_pool([("SAC", "ATL"), ("DEN", "ATL"), ("CHI", "CLE")])
    games, _ = slate.pick_slate(pool, TEAMS, league_prefs({"SAC": "always", "DEN": "always"}), "2026-5", 2)
    assert {"SAC", "DEN"} <= teams_in(games).keys()


def test_more_always_teams_than_games():
    prefs = league_prefs({"SAC": "always", "DEN": "always", "MIA": "always"})
    picked = set()
    for week in range(60):
        games, notes = slate.pick_slate(full_week_pool(), TEAMS, prefs, f"2026-{week}", 1)
        assert len(games) == 1 and any("always-include" in n for n in notes)
        picked |= {"SAC", "DEN", "MIA"} & teams_in(games).keys()
    assert picked == {"SAC", "DEN", "MIA"}  # they take turns


def test_always_never_brings_in_a_never_team():
    pool = make_pool([("SAC", "LAL"), ("CHI", "CLE")])
    games, _ = slate.pick_slate(pool, TEAMS, league_prefs({"SAC": "always", "LAL": 0}), "2026-5")
    assert "LAL" not in teams_in(games)


def test_same_seed_same_slate_with_always_teams():
    prefs = league_prefs({"SAC": "always", "DEN": "always", "ATL": 0.25})
    a, _ = slate.pick_slate(full_week_pool(), TEAMS, prefs, "2026-5")
    b, _ = slate.pick_slate(list(reversed(full_week_pool())), TEAMS, prefs, "2026-5")
    assert [g.id for g in a] == [g.id for g in b]


# ---------- Top teams ----------

def test_top_teams_get_more_chances():
    ranking = top_six_then_rest(["OKC", "UTA", "DEN", "CHI", "MIA", "SAC"])
    def weeks_with(team, prefs):
        return sum(team in teams_in(slate.pick_slate(full_week_pool(), ranking, prefs, f"2026-{w}")[0])
                   for w in range(300))
    for team, helped in (("OKC", True), ("SAC", True), ("PHX", False)):  # 1st, 6th, and not a top team
        normal, double = weeks_with(team, league_prefs(top=1)), weeks_with(team, league_prefs(top=2))
        assert (double > normal + 20) == helped, team


def test_a_listed_team_uses_its_own_weight_not_the_top_team_weight():
    prefs = replace(league_prefs({"ATL": 0.25}, top=3), tops=frozenset(TEAMS[:6]))
    assert (prefs.weight("ATL"), prefs.weight("BOS"), prefs.weight("WAS")) == (0.25, 3, 1)


def test_repeats_go_to_the_highest_weight_first():
    # Six games without a repeat; the 7th must repeat SAC (2) or CHI (3).
    pairs = [("ATL", "BOS"), ("CHA", "CHI"), ("CLE", "DAL"), ("DEN", "DET"), ("GSW", "HOU"), ("SAC", "IND"),
             ("SAC", "ATL"), ("CHI", "DEN")]
    for week in range(20):
        games, _ = slate.pick_slate(make_pool(pairs), ["OKC"], league_prefs({"SAC": 2, "CHI": 3}), f"2026-{week}")
        twice = [t for t, n in teams_in(games).items() if n == 2]
        if len(games) == 7 and not {"SAC", "CHI"} <= set(twice):
            assert "CHI" in twice


# ---------- Sanity checks ----------

def test_check_inputs_normal_week():
    assert slate.check_inputs(30, 2025, 29, 50, 7) == ([], [])


def test_check_inputs_all_star_week_is_a_warning():
    errors, warnings = slate.check_inputs(30, 2026, 0, 12, 0)
    assert errors == [] and "All-Star" in warnings[0]


def test_check_inputs_missing_data_fails():
    errors, _ = slate.check_inputs(0, 2025, 0, 0, 0)
    assert len(errors) == 2  # no records + no games at all


def test_check_inputs_every_game_blocked_by_weights_is_a_warning():
    errors, warnings = slate.check_inputs(30, 2026, 2, 20, 0)
    assert errors == [] and "never picks" in warnings[0]
