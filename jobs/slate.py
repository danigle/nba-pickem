"""Slate selection rules. Pure logic, no network or database.

The job that feeds this real data lives in generate_slate.py.
Teams are identified by abbreviation (e.g. "SAC") throughout.
"""
import random
from collections import Counter
from dataclasses import dataclass, field, replace
from datetime import date, datetime, time, timedelta
from zoneinfo import ZoneInfo

PT = ZoneInfo("America/Los_Angeles")
FILL_ATTEMPTS = 200
TOP_TEAM_BOOST = 2  # top_mode "favor": what a top team's weight is multiplied by in the draw


@dataclass(frozen=True)
class Game:
    id: int
    home: str
    away: str
    tipoff_utc: datetime

    @property
    def teams(self):
        return (self.home, self.away)


@dataclass(frozen=True)
class Prefs:
    """How one league's games are picked."""
    top_teams: int = 6          # how many teams count as top teams; 0 = no special treatment
    favor_top_teams: bool = False
    weights: dict = field(default_factory=dict)            # team -> weight; the rest are 1
    top_team_max_rank: dict = field(default_factory=dict)  # team -> rank it needs to be a top team
    boosted: frozenset = frozenset()                       # this week's favored top teams

    @classmethod
    def from_league(cls, league):
        """From the league's settings (supabase/migrations/015_team_weights.sql)."""
        weights, max_rank = {}, {}
        for team, weight in league["team_weights"].items():
            if weight == "top3":  # only as the top-team game, and only in the top 3
                weights[team], max_rank[team] = 0.0, 3
            else:
                weights[team] = float(weight)
                if weight == 0:   # never, not even as the top-team game
                    max_rank[team] = 0
        return cls(
            top_teams=0 if league["top_mode"] == "off" else league["top_teams"],
            favor_top_teams=league["top_mode"] == "favor",
            weights=weights,
            top_team_max_rank=max_rank,
        )

    def weight(self, team):
        return self.weights.get(team, 1.0) * (TOP_TEAM_BOOST if team in self.boosted else 1)

    def game_weight(self, game):
        return self.weight(game.home) * self.weight(game.away)


# ---------- Weeks ----------

def week_dates(week1_monday, week_num):
    """(Monday, Sunday) for a week number. Week 1 starts on week1_monday."""
    monday = week1_monday + timedelta(weeks=week_num - 1)
    return monday, monday + timedelta(days=6)


def week_num_for(week1_monday, day):
    """Week number containing `day`. Can be <= 0 before the season."""
    return (day - week1_monday).days // 7 + 1


def slate_window(monday):
    """UTC [start, end) for Thu 00:00 through Sun 23:59 PT of the week."""
    start = datetime.combine(monday + timedelta(days=3), time(0), PT)
    end = datetime.combine(monday + timedelta(days=7), time(0), PT)
    return start.astimezone(ZoneInfo("UTC")), end.astimezone(ZoneInfo("UTC"))


# ---------- Ranking ----------

def rank_teams(records, all_teams):
    """Teams ordered best to worst by win %, then wins, then abbreviation.

    records: {abbr: (wins, losses)}. Teams with no record rank as 0-0.
    """
    def key(team):
        wins, losses = records.get(team, (0, 0))
        pct = wins / (wins + losses) if wins + losses else 0.0
        return (-pct, -wins, team)
    return sorted(all_teams, key=key)


def top_teams(ranking, prefs):
    tops = set()
    for rank, team in enumerate(ranking, start=1):
        cutoff = min(prefs.top_teams, prefs.top_team_max_rank.get(team, prefs.top_teams))
        if rank <= cutoff:
            tops.add(team)
    return tops


# ---------- Slate ----------

def pick_slate(pool, ranking, prefs, seed, size=7):
    """Choose up to `size` games. Returns (games sorted by tip-off, notes)."""
    pool = sorted(pool, key=lambda g: g.id)  # stable order → reproducible
    rng = random.Random(seed)
    notes = []

    # Rule 3: one game featuring a top team. Weights don't apply, but a
    # weight-0 team may only appear here if it is itself a top team.
    tops = top_teams(ranking, prefs)
    top_games = [
        g for g in pool
        if tops & set(g.teams)
        and all(prefs.weight(t) > 0 or t in tops for t in g.teams)
    ]
    slate = []
    if top_games:
        slate.append(rng.choice(top_games))
    elif pool:
        if prefs.top_teams:
            notes.append("No top-team game available")

    if prefs.favor_top_teams:
        prefs = replace(prefs, boosted=frozenset(tops))

    # Rules 4–5: weighted random fill, no team twice.
    slate = _fill_without_repeats(slate, pool, prefs, rng, size)

    # Rule 7: still short → allow repeats, teams weighted above 1 first.
    if len(slate) < size:
        slate = _fill_with_repeats(slate, pool, prefs, rng, size, notes)

    if len(slate) < size:
        notes.append(f"Only {len(slate)} eligible games (pool had {len(pool)})")

    return sorted(slate, key=lambda g: (g.tipoff_utc, g.id)), notes


def _fill_without_repeats(base, pool, prefs, rng, size):
    best = list(base)
    for _ in range(FILL_ATTEMPTS):
        chosen = list(base)
        used = {t for g in chosen for t in g.teams}
        while len(chosen) < size:
            candidates = [
                g for g in pool
                if g not in chosen
                and prefs.game_weight(g) > 0
                and not used & set(g.teams)
            ]
            if not candidates:
                break
            game = rng.choices(candidates, weights=[prefs.game_weight(g) for g in candidates])[0]
            chosen.append(game)
            used |= set(game.teams)
        if len(chosen) > len(best):
            best = chosen
        if len(best) >= size or len(chosen) == len(base):
            break
    return best


def _fill_with_repeats(slate, pool, prefs, rng, size, notes):
    slate = list(slate)
    while len(slate) < size:
        counts = Counter(t for g in slate for t in g.teams)
        candidates = [
            g for g in pool
            if g not in slate
            and prefs.game_weight(g) > 0
        ]
        if not candidates:
            break

        # Teams the commissioner weighted above 1 come first, highest weight first.
        preferred = []
        for favored in sorted({w for w in prefs.weights.values() if w > 1}, reverse=True):
            preferred = [g for g in candidates if any(prefs.weights.get(t) == favored for t in g.teams)]
            if preferred:
                break
        group = preferred or candidates

        # Fewest repeated teams first, then weighted random.
        fewest = min(sum(1 for t in g.teams if counts[t]) for g in group)
        group = [g for g in group if sum(1 for t in g.teams if counts[t]) == fewest]
        game = rng.choices(group, weights=[prefs.game_weight(g) for g in group])[0]

        repeated = [t for t in game.teams if counts[t]]
        notes.append(f"Relaxed no-repeat: {', '.join(repeated)} appear twice")
        slate.append(game)
    return slate


# ---------- Sanity checks (the Monday job fails loudly instead of saving junk) ----------

def check_inputs(records_count, records_season, pool_size, games_in_week, chosen_count):
    """Return (errors, warnings) for a slate run. Any error should fail the job."""
    errors, warnings = [], []
    if records_count == 0:
        errors.append(f"No team records for season {records_season}; was its data loaded?")
    if pool_size == 0 and games_in_week == 0:
        errors.append("No regular-season games at all this week; the schedule data looks missing")
    elif pool_size == 0:
        warnings.append("No Thu–Sun games this week (All-Star break?); saving an empty week")
    if pool_size > 0 and chosen_count == 0:
        warnings.append(f"All {pool_size} games feature a team this league never picks; saving an empty week")
    return errors, warnings
