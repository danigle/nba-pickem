"""Estimate how often a team is in a week's games at each weight. The Team weights
page shows these numbers (ODDS in site/weights.html); rerun and paste after a
change to the slate rules.

    python jobs/weight_odds.py    # a few minutes, no network or database

Each figure is the share of 3,000 made-up weeks: about 29 random games Thu-Sun,
random rankings, one weighted team, everyone else at 1.
"""
import json
import random
from datetime import datetime, timedelta
from multiprocessing import Pool

import slate

TEAMS = [f"T{i:02}" for i in range(30)]
WEIGHTS = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 5]
MODES = ["off", "one"]  # "favor" is close to "one"
THURSDAY = datetime(2026, 11, 5, tzinfo=slate.PT)


def made_up_week(rng):
    pool = []
    for day, count in enumerate(rng.choice([(4, 10, 7, 8), (5, 9, 8, 7), (3, 11, 6, 9)])):
        playing = rng.sample(TEAMS, 2 * count)  # nobody plays twice in a day
        pool += [(playing[2 * i], playing[2 * i + 1], day) for i in range(count)]
    return [slate.Game(i, home, away, THURSDAY + timedelta(days=day))
            for i, (home, away, day) in enumerate(pool)]


def percent_of_weeks(mode, size, weight, weeks=3000):
    rng = random.Random(1)  # the same weeks for every weight, so they compare fairly
    prefs = slate.Prefs.from_league({"top_mode": mode, "top_teams": 6, "team_weights": {"T00": weight}})
    seen = 0
    for week in range(weeks):
        pool, ranking = made_up_week(rng), rng.sample(TEAMS, 30)
        games, _ = slate.pick_slate(pool, ranking, prefs, week, size)
        seen += any("T00" in g.teams for g in games)
    return round(100 * seen / weeks)


if __name__ == "__main__":
    jobs = [(mode, size, weight) for mode in MODES for size in range(1, 11) for weight in WEIGHTS]
    with Pool() as p:
        results = dict(zip(jobs, p.starmap(percent_of_weeks, jobs, chunksize=1)))
    print("weights:", WEIGHTS)
    for mode in MODES:
        print(mode, json.dumps([[results[mode, size, w] for w in WEIGHTS] for size in range(1, 11)]))
