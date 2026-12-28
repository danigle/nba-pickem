"""Generate each league's slate for a week. Runs Monday morning PT, after Sunday's games are final.

    python jobs/generate_slate.py              # this week (PT)
    python jobs/generate_slate.py --week 5     # a specific week
    python jobs/generate_slate.py --dry-run    # show the slate, write nothing
    python jobs/generate_slate.py --league 1   # one league only
    python jobs/generate_slate.py --force --league 1   # replace an existing slate
"""
import argparse
from datetime import date, datetime, time, timezone

import config
import slate
from db import Supabase


def iso_z(dt):
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def load_leagues(db):
    """Every league, with the games per week its commissioner set."""
    leagues = db.select("leagues", [("select", "id,slate_size"), ("order", "id")])
    if not leagues:
        raise SystemExit("No row in leagues; run supabase/migrations/008_league_settings.sql")
    return leagues


def load_prefs(league_id, config_toml):
    """(raw settings, Prefs). Only the house league has preferences; the rest are neutral."""
    raw = config.load_prefs() if league_id == config_toml["house_league_id"] else {}
    return raw, slate.Prefs.from_dict(raw)


def seed_for(league_id, season, week_num, config_toml):
    """The house league keeps its original seeds, so its past slates can be regenerated."""
    if league_id == config_toml["house_league_id"]:
        return f"{season}-{week_num}"
    return f"{league_id}-{season}-{week_num}"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--week", type=int)
    parser.add_argument("--league", type=int, help="one league's id (default: every league)")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--force", action="store_true", help="needs --league")
    args = parser.parse_args()
    if args.force and args.league is None:
        parser.error("--force needs --league, so it can't replace every league's slate")

    cfg = config.load_league()
    season = cfg["season"]
    week1 = cfg["week1_monday"]
    today = datetime.now(slate.PT).date()
    week_num = args.week or slate.week_num_for(week1, today)
    if week_num < 1:
        print(f"Season hasn't started (week {week_num}). Nothing to do.")
        return
    monday, sunday = slate.week_dates(week1, week_num)

    db = Supabase()
    leagues = load_leagues(db)
    if args.league is not None:
        leagues = [lg for lg in leagues if lg["id"] == args.league]
        if not leagues:
            raise SystemExit(f"No league with id {args.league}")

    # Safe to run more than once (the workflow retries in case GitHub can't start
    # a job): once a league's week has a slate, later runs leave it alone and succeed.
    weeks = db.select("weeks", [("select", "league_id,slate_generated_at"),
                                ("season", f"eq.{season}"), ("week_num", f"eq.{week_num}"),
                                ("order", "id")])
    done = {w["league_id"] for w in weeks if w["slate_generated_at"]}
    if not args.force and not args.dry_run:
        leagues = [lg for lg in leagues if lg["id"] not in done]
        if not leagues:
            print(f"Week {week_num} already has a slate in every league asked for. "
                  "Nothing to do. Use --force --league N to replace one.")
            return

    last_game = db.select("games", [
        ("select", "game_date"), ("season", f"eq.{season}"), ("game_type", "eq.regular"),
        ("is_test", "eq.false"), ("order", "game_date.desc"), ("limit", 1),
    ])
    if last_game and monday > date.fromisoformat(last_game[0]["game_date"]):
        print(f"Regular season is over (week {week_num}). Nothing to do.")
        return

    inputs = load_inputs(db, cfg, season, week_num, monday)
    print(f"Week {week_num} ({monday} – {sunday}) | records from {inputs['records_season']} | "
          f"pool: {len(inputs['pool'])} games")

    # One league's problem must not cost the others their slate.
    failed = []
    for league in leagues:
        try:
            generate(db, cfg, league, season, week_num, monday, sunday, inputs, args.dry_run)
        except Exception as e:
            print(f"ERROR: league {league['id']}: {e}")
            failed.append(f"league {league['id']}: {e}")
    if failed:
        raise SystemExit("Slate NOT saved for:\n  " + "\n  ".join(failed))


def load_inputs(db, cfg, season, week_num, monday):
    """What every league's slate is picked from: records and this week's games."""
    teams = {t["id"]: t["abbreviation"] for t in db.select("teams", [("select", "id,abbreviation")])}

    # Rule 10: weeks 1–3 rank by last season's records.
    records_season = cfg["last_season"] if week_num <= cfg["use_last_season_through_week"] else season
    records = {
        teams[r["team_id"]]: (r["wins"], r["losses"])
        for r in db.select("team_records", [("season", f"eq.{records_season}")])
    }

    start_utc, end_utc = slate.slate_window(monday)
    rows = db.select("games", [
        ("select", "id,home_team_id,away_team_id,tipoff_utc"),
        ("season", f"eq.{season}"), ("game_type", "eq.regular"),
        ("status", "eq.scheduled"), ("is_test", "eq.false"),
        ("tipoff_utc", f"gte.{iso_z(start_utc)}"), ("tipoff_utc", f"lt.{iso_z(end_utc)}"),
    ])
    pool = [
        slate.Game(r["id"], teams[r["home_team_id"]], teams[r["away_team_id"]],
                   datetime.fromisoformat(r["tipoff_utc"]))
        for r in rows
    ]

    week_start = datetime.combine(monday, time(0), slate.PT).astimezone(timezone.utc)  # Mon 00:00 PT
    games_in_week = db.select("games", [
        ("select", "id"), ("season", f"eq.{season}"), ("game_type", "eq.regular"),
        ("is_test", "eq.false"),
        ("tipoff_utc", f"gte.{iso_z(week_start)}"), ("tipoff_utc", f"lt.{iso_z(end_utc)}"),
    ])
    return {
        "teams": set(teams.values()),
        "records_season": records_season,
        "records_count": len(records),
        "ranking": slate.rank_teams(records, teams.values()),
        "pool": pool,
        "games_in_week": len(games_in_week),
    }


def generate(db, cfg, league, season, week_num, monday, sunday, inputs, dry_run):
    """Pick and save one league's slate."""
    prefs_raw, prefs = load_prefs(league["id"], cfg)
    unknown = prefs.team_names() - inputs["teams"]
    if unknown:
        raise RuntimeError(f"slate_prefs.toml has unknown teams: {sorted(unknown)}")
    seed = seed_for(league["id"], season, week_num, cfg)
    slate_size, pool, ranking = league["slate_size"], inputs["pool"], inputs["ranking"]
    chosen, notes = slate.pick_slate(pool, ranking, prefs, seed, slate_size)

    errors, warnings = slate.check_inputs(inputs["records_count"], inputs["records_season"], len(pool),
                                          inputs["games_in_week"], len(chosen))
    # League ids only, never names: these logs are public.
    print(f"\nLeague {league['id']} | seed {seed} | games per week: {slate_size}")
    for w in warnings:
        print(f"WARNING: {w}")
    if errors:
        raise RuntimeError("; ".join(errors))

    print(f"Top teams: {sorted(slate.top_teams(ranking, prefs))}")
    for g in chosen:
        print(f"  {g.tipoff_utc.astimezone(slate.PT):%a %b %d %I:%M %p} PT  {g.away} @ {g.home}")
    for n in notes:
        print(f"  note: {n}")

    if dry_run:
        print("Dry run: nothing written.")
        return

    # slate_generated_at marks the slate as done, and retries skip a done week. So
    # clear it first and set it last: if anything fails in between, a retry redoes it.
    week = db.upsert("weeks", [{
        "league_id": league["id"],
        "season": season,
        "week_num": week_num,
        "start_date": monday.isoformat(),
        "end_date": sunday.isoformat(),
        "slate_generated_at": None,
        "slate_inputs": {
            "seed": seed,
            "slate_size": slate_size,
            "records_season": inputs["records_season"],
            "ranking": ranking,
            "top_teams": sorted(slate.top_teams(ranking, prefs)),
            "prefs": prefs_raw,
            "pool_size": len(pool),
            "notes": notes,
        },
    }], on_conflict="league_id,season,week_num", returning=True)[0]

    db.delete("slate_games", [("week_id", f"eq.{week['id']}")])
    if chosen:
        db.insert("slate_games", [{"week_id": week["id"], "game_id": g.id} for g in chosen])
    saved = db.select("slate_games", [("select", "game_id"), ("week_id", f"eq.{week['id']}")])
    if len(saved) != len(chosen):
        raise RuntimeError(f"Saved {len(saved)} slate games but chose {len(chosen)}; check the database")
    db.update("weeks", [("id", f"eq.{week['id']}")],
              {"slate_generated_at": datetime.now(slate.PT).isoformat()})
    print(f"Saved week {week_num} slate: {len(chosen)} games")


if __name__ == "__main__":
    main()
