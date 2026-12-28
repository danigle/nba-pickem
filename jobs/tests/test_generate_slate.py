import sys

import pytest

import generate_slate


class FakeDb:
    def __init__(self):
        self.calls = []

    def select(self, table, params=()):
        self.calls.append(table)
        if table == "weeks":
            return [{"id": 3, "slate_generated_at": "2026-10-19T06:40:00-07:00"}]
        raise AssertionError(f"should not read {table} once the slate exists")

    def upsert(self, *a, **k):
        raise AssertionError("must not write")

    insert = delete = upsert


def test_rerun_with_existing_slate_is_a_quiet_success(monkeypatch, capsys):
    db = FakeDb()
    monkeypatch.setattr(generate_slate, "Supabase", lambda: db)
    monkeypatch.setattr(sys, "argv", ["generate_slate.py", "--week", "1"])
    generate_slate.main()  # no SystemExit
    assert db.calls == ["weeks"]
    assert "already has a slate" in capsys.readouterr().out


class MemoryDb:
    """Enough of a database to generate week 9. Set fail_on = (method, table) to
    make the next such write fail, like a dropped connection."""

    def __init__(self):
        self.week = None
        self.slate = []
        self.slate_size = 7
        self.fail_on = None
        self.teams = [{"id": i, "abbreviation": a} for i, a in enumerate(TEAMS, start=1)]
        self.games = [
            {"id": 100 + i, "home_team_id": 2 * i + 1, "away_team_id": 2 * i + 2,
             "tipoff_utc": f"2026-12-{18 + i % 3}T03:00:00+00:00", "game_date": "2027-04-11"}
            for i in range(15)
        ]

    def _write(self, method, table):
        if self.fail_on == (method, table):
            self.fail_on = None
            raise RuntimeError(f"{method} {table} failed (503)")

    def select(self, table, params=()):
        return {
            "weeks": [self.week] if self.week else [],
            "teams": self.teams,
            "leagues": [{"slate_size": self.slate_size}] if self.slate_size else [],
            "team_records": [{"team_id": t["id"], "wins": t["id"], "losses": 10} for t in self.teams],
            "games": self.games,
            "slate_games": self.slate,
        }[table]

    def upsert(self, table, rows, on_conflict=None, returning=False):
        self._write("upsert", table)
        self.week = {**(self.week or {"id": 9, "slate_generated_at": None}), **rows[0]}
        return [self.week]

    def update(self, table, params, values):
        self._write("update", table)
        self.week.update(values)
        return [self.week]

    def delete(self, table, params):
        self._write("delete", table)
        self.slate = []

    def insert(self, table, rows):
        self._write("insert", table)
        self.slate = rows


TEAMS = ("ATL BOS BKN CHA CHI CLE DAL DEN DET GSW HOU IND LAC LAL MEM "
         "MIA MIL MIN NOP NYK OKC ORL PHI PHX POR SAC SAS TOR UTA WAS").split()


def run(monkeypatch, db, *args):
    monkeypatch.setattr(generate_slate, "Supabase", lambda: db)
    monkeypatch.setattr(sys, "argv", ["generate_slate.py", "--week", "9", *args])
    generate_slate.main()


@pytest.mark.parametrize("fail_on", [
    ("upsert", "weeks"), ("delete", "slate_games"), ("insert", "slate_games"), ("update", "weeks"),
])
@pytest.mark.parametrize("args", [(), ("--force",)])
def test_retry_repairs_a_slate_whose_save_failed(monkeypatch, fail_on, args):
    db = MemoryDb()
    if args:  # --force replaces a slate that's already there
        run(monkeypatch, db)
    db.fail_on = fail_on
    with pytest.raises(RuntimeError):
        run(monkeypatch, db, *args)

    run(monkeypatch, db)  # the scheduled retry never uses --force
    assert len(db.slate) == 7
    assert db.week["slate_generated_at"]


@pytest.mark.parametrize("size", [1, 5, 10])
def test_slate_uses_the_leagues_games_per_week(monkeypatch, size):
    db = MemoryDb()
    db.slate_size = size
    run(monkeypatch, db)
    assert len(db.slate) == size
    assert db.week["slate_inputs"]["slate_size"] == size


def test_changing_games_per_week_leaves_an_existing_slate_alone(monkeypatch):
    db = MemoryDb()
    run(monkeypatch, db)
    before = list(db.slate)
    db.slate_size = 3
    run(monkeypatch, db)
    assert db.slate == before


def test_missing_league_settings_fail_loudly(monkeypatch):
    db = MemoryDb()
    db.slate_size = None
    with pytest.raises(SystemExit, match="008_league_settings"):
        run(monkeypatch, db)
    assert not db.week
