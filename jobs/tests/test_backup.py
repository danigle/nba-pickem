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
    assert {t for t, _ in queries} == {"weeks", "games", "players", "leagues", "slate_games", "picks"}
    assert [t for t, p in queries if "order" not in p] == []
