import sys

import pytest

import generate_slate


def league_row(league_id, slate_size=7, top_mode="one", top_teams=6, team_weights=None):
    return {"id": league_id, "slate_size": slate_size, "top_mode": top_mode,
            "top_teams": top_teams, "team_weights": team_weights or {}}


class FakeDb:
    def __init__(self):
        self.calls = []

    def select(self, table, params=()):
        self.calls.append(table)
        if table == "leagues":
            return [league_row(1)]
        if table == "weeks":
            return [{"league_id": 1, "slate_generated_at": "2026-10-19T06:40:00-07:00"}]
        raise AssertionError(f"should not read {table} once the slate exists")

    def upsert(self, *a, **k):
        raise AssertionError("must not write")

    insert = delete = upsert


def test_rerun_with_existing_slate_is_a_quiet_success(monkeypatch, capsys):
    db = FakeDb()
    monkeypatch.setattr(generate_slate, "Supabase", lambda: db)
    monkeypatch.setattr(sys, "argv", ["generate_slate.py", "--week", "1"])
    generate_slate.main()  # no SystemExit
    assert db.calls == ["leagues", "weeks"]
    assert "already has a slate" in capsys.readouterr().out


class MemoryDb:
    """Enough of a database to generate week 9. Set fail_on = (method, table) to
    make the next such write fail, like a dropped connection."""

    def __init__(self, sizes=None):
        self.sizes = {1: 7} if sizes is None else sizes  # league id -> games per week
        self.settings = {}  # league id -> team weights settings
        self.weeks = {}   # league id -> week (week id = league id * 10)
        self.slates = {}  # week id -> slate_games rows
        self.fail_on = None
        self.teams = [{"id": i, "abbreviation": a} for i, a in enumerate(TEAMS, start=1)]
        self.games = [
            {"id": 100 + i, "home_team_id": 2 * i + 1, "away_team_id": 2 * i + 2,
             "tipoff_utc": f"2026-12-{18 + i % 3}T03:00:00+00:00", "game_date": "2027-04-11"}
            for i in range(15)
        ]

    def slate(self, league_id=1):
        return self.slates.get(league_id * 10, [])

    def _write(self, method, table):
        if self.fail_on == (method, table):
            self.fail_on = None
            raise RuntimeError(f"{method} {table} failed (503)")

    @staticmethod
    def _id(params, key):
        return int(dict(params)[key].removeprefix("eq."))

    def select(self, table, params=()):
        if table == "slate_games":
            return self.slates.get(self._id(params, "week_id"), [])
        return {
            "weeks": list(self.weeks.values()),
            "teams": self.teams,
            "leagues": [league_row(i, n, **self.settings.get(i, {})) for i, n in self.sizes.items()],
            "team_records": [{"team_id": t["id"], "wins": t["id"], "losses": 10} for t in self.teams],
            "games": self.games,
        }[table]

    def upsert(self, table, rows, on_conflict=None, returning=False):
        self._write("upsert", table)
        assert on_conflict == "league_id,season,week_num"
        league = rows[0]["league_id"]
        self.weeks[league] = {"id": league * 10, **self.weeks.get(league, {}), **rows[0]}
        return [self.weeks[league]]

    def update(self, table, params, values):
        self._write("update", table)
        self.weeks[self._id(params, "id") // 10].update(values)

    def delete(self, table, params):
        self._write("delete", table)
        self.slates.pop(self._id(params, "week_id"), None)

    def insert(self, table, rows):
        self._write("insert", table)
        self.slates[rows[0]["week_id"]] = rows


TEAMS = ("ATL BOS BKN CHA CHI CLE DAL DEN DET GSW HOU IND LAC LAL MEM "
         "MIA MIL MIN NOP NYK OKC ORL PHI PHX POR SAC SAS TOR UTA WAS").split()


def run(monkeypatch, db, *args):
    monkeypatch.setattr(generate_slate, "Supabase", lambda: db)
    monkeypatch.setattr(sys, "argv", ["generate_slate.py", "--week", "9", *args])
    generate_slate.main()


@pytest.mark.parametrize("fail_on", [
    ("upsert", "weeks"), ("delete", "slate_games"), ("insert", "slate_games"), ("update", "weeks"),
])
@pytest.mark.parametrize("args", [(), ("--force", "--league", "1")])
def test_retry_repairs_a_slate_whose_save_failed(monkeypatch, fail_on, args):
    db = MemoryDb()
    if args:  # --force replaces a slate that's already there
        run(monkeypatch, db)
    db.fail_on = fail_on
    with pytest.raises(SystemExit, match="503"):
        run(monkeypatch, db, *args)

    run(monkeypatch, db)  # the scheduled retry never uses --force
    assert len(db.slate()) == 7
    assert db.weeks[1]["slate_generated_at"]


@pytest.mark.parametrize("size", [1, 5, 10])
def test_slate_uses_the_leagues_games_per_week(monkeypatch, size):
    db = MemoryDb({1: size})
    run(monkeypatch, db)
    assert len(db.slate()) == size
    assert db.weeks[1]["slate_inputs"]["slate_size"] == size


def test_changing_games_per_week_leaves_an_existing_slate_alone(monkeypatch):
    db = MemoryDb()
    run(monkeypatch, db)
    before = list(db.slate())
    db.sizes[1] = 3
    run(monkeypatch, db)
    assert db.slate() == before


def test_missing_league_settings_fail_loudly(monkeypatch):
    db = MemoryDb({})
    with pytest.raises(SystemExit, match="008_league_settings"):
        run(monkeypatch, db)
    assert not db.weeks


def test_each_league_gets_its_own_slate(monkeypatch):
    db = MemoryDb({1: 7, 2: 7, 3: 4})
    run(monkeypatch, db)
    picked = {i: {g["game_id"] for g in db.slate(i)} for i in (1, 2, 3)}
    assert [len(p) for p in picked.values()] == [7, 7, 4]
    assert picked[1] != picked[2]
    assert [db.weeks[i]["slate_inputs"]["seed"] for i in (1, 2, 3)] == ["2026-9", "2-2026-9", "3-2026-9"]


def test_each_league_uses_its_own_weights(monkeypatch):
    db = MemoryDb({1: 7, 2: 7})
    db.settings[2] = {"top_mode": "off", "team_weights": {"WAS": 0, "UTA": 0, "TOR": 0}}
    run(monkeypatch, db)
    assert db.weeks[1]["slate_inputs"]["prefs"] == {"top_mode": "one", "top_teams": 6, "team_weights": {}}
    assert db.weeks[2]["slate_inputs"]["prefs"] == {**db.settings[2], "top_teams": 6}
    assert db.weeks[1]["slate_inputs"]["top_teams"] and not db.weeks[2]["slate_inputs"]["top_teams"]
    blocked = {g["id"] for g in db.games if {g["home_team_id"], g["away_team_id"]} & {28, 29, 30}}
    assert not blocked & {g["game_id"] for g in db.slate(2)}


def test_a_week_with_only_blocked_teams_is_saved_empty(monkeypatch, capsys):
    db = MemoryDb()
    db.games = db.games[:1]  # ATL v BOS
    db.settings[1] = {"team_weights": {"ATL": 0}}
    run(monkeypatch, db)
    assert db.weeks[1]["slate_generated_at"] and db.slate() == []
    assert "never picks" in capsys.readouterr().out


def test_other_leagues_never_change_the_house_leagues_slate(monkeypatch):
    alone, together = MemoryDb(), MemoryDb({1: 7, 2: 5})
    run(monkeypatch, alone)
    run(monkeypatch, together)
    assert alone.slate() == together.slate()


def test_one_leagues_failure_leaves_the_others_alone_and_a_retry_finishes(monkeypatch):
    db = MemoryDb({1: 7, 2: 7})
    db.fail_on = ("insert", "slate_games")  # league 1's save
    with pytest.raises(SystemExit, match="league 1"):
        run(monkeypatch, db)
    second = list(db.slate(2))
    assert len(second) == 7

    run(monkeypatch, db)
    assert len(db.slate(1)) == 7
    assert db.slate(2) == second


def test_a_league_added_later_gets_a_slate_without_touching_the_rest(monkeypatch):
    db = MemoryDb()
    run(monkeypatch, db)
    before = list(db.slate())
    db.sizes[2] = 5
    run(monkeypatch, db)
    assert db.slate() == before
    assert len(db.slate(2)) == 5


def test_force_must_name_a_league(monkeypatch):
    with pytest.raises(SystemExit):
        run(monkeypatch, MemoryDb(), "--force")
