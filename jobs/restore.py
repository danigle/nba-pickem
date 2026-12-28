"""Load a backup (from the `backups` branch) into a fresh database.

Run AFTER the migrations and `load-data` (picks and slates reference games).
Accounts live in Supabase Auth, not in the backup: in a new project, recreate
each player's account and run link_account() for them (README → Accounts).

    git fetch origin backups && git worktree add /tmp/bk origin/backups
    python jobs/restore.py --dir /tmp/bk

Then reset the id counters in the Supabase SQL editor (printed at the end).
"""
import argparse
import json
from pathlib import Path

from db import Supabase


def in_league(row):
    """Backups from before leagues were separate (Dec 2026) belong to league 1."""
    return {"league_id": 1, **row}


def load(folder, table):
    path = folder / f"{table}.json"
    if table == "league_members" and not path.exists():
        return [{"league_id": 1, "player_id": p["id"], "joined_at": p["created_at"]}
                for p in load(folder, "players")]
    return json.loads(path.read_text())


ORDER = [  # parents before children
    ("players", "id", lambda r: {"id": r["id"], "display_name": r["display_name"]}),
    ("leagues", "id", lambda r: r),
    ("league_members", "league_id,player_id", lambda r: r),
    ("weeks", "id", in_league),
    ("slate_games", "week_id,game_id", lambda r: r),
    ("picks", "league_id,player_id,game_id", in_league),
]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dir", required=True)
    args = parser.parse_args()
    db = Supabase()
    for table, key, shape in ORDER:
        rows = [shape(r) for r in load(Path(args.dir), table)]
        if rows:
            db.upsert(table, rows, on_conflict=key)
        print(f"{table}: restored {len(rows)} rows")
    print("\nNow run in the Supabase SQL editor so new players/weeks get fresh ids:\n"
          "  select setval('players_id_seq', (select coalesce(max(id), 1) from players));\n"
          "  select setval('leagues_id_seq', (select coalesce(max(id), 1) from leagues));\n"
          "  select setval('weeks_id_seq', (select coalesce(max(id), 1) from weeks));")


if __name__ == "__main__":
    main()
