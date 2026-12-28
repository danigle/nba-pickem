from datetime import datetime, timezone

import backup
from backup import locked_picks

NOW = datetime(2026, 10, 24, 3, 0, tzinfo=timezone.utc)
GAMES = [
    {"id": 1, "tipoff_utc": "2026-10-23T02:00:00+00:00", "is_test": False},  # tipped off
    {"id": 2, "tipoff_utc": "2026-10-25T02:00:00+00:00", "is_test": False},  # still open
    {"id": -1, "tipoff_utc": "2026-10-20T02:00:00+00:00", "is_test": True},  # test data
    {"id": 3, "tipoff_utc": None, "is_test": False},                         # no time yet
]
PICKS = [{"player_id": 1, "game_id": g} for g in (1, 2, -1, 3)]


def test_only_real_tipped_off_picks_are_backed_up():
    assert [p["game_id"] for p in locked_picks(PICKS, GAMES, NOW)] == [1]


def test_every_backup_read_has_a_fixed_order(monkeypatch, tmp_path):
    # Reads are paged; without an order, Postgres can skip rows between pages.
    queries = []

    class FakeDb:
        def select(self, table, params=()):
            queries.append((table, dict(params)))
            return []

    monkeypatch.setattr(backup, "Supabase", FakeDb)
    monkeypatch.setattr("sys.argv", ["backup.py", "--out", str(tmp_path)])
    backup.main()
    assert {t for t, _ in queries} == {"weeks", "games", "players", "leagues", "league_members", "slate_games", "picks"}
    assert [t for t, p in queries if "order" not in p] == []


def test_restore_puts_an_older_backup_in_league_1(monkeypatch, tmp_path):
    # Backups from before leagues were separate have no league_members or league_id.
    import json
    import restore
    old = {"players": [{"id": 1, "display_name": "Daniel", "created_at": "2026-10-01T00:00:00+00:00"}],
           "leagues": [{"id": 1, "name": "NBA Pick'em"}], "weeks": [{"id": 5, "season": 2026}],
           "slate_games": [{"week_id": 5, "game_id": 9}], "picks": [{"player_id": 1, "game_id": 9}]}
    for table, rows in old.items():
        (tmp_path / f"{table}.json").write_text(json.dumps(rows))
    saved = {}

    class FakeDb:
        def upsert(self, table, rows, on_conflict=None):
            saved[table] = (rows, on_conflict)

    monkeypatch.setattr(restore, "Supabase", FakeDb)
    monkeypatch.setattr("sys.argv", ["restore.py", "--dir", str(tmp_path)])
    restore.main()
    assert saved["league_members"][0] == [
        {"league_id": 1, "player_id": 1, "joined_at": "2026-10-01T00:00:00+00:00"}]
    assert saved["weeks"][0][0]["league_id"] == 1
    assert saved["picks"] == ([{"league_id": 1, "player_id": 1, "game_id": 9}], "league_id,player_id,game_id")
