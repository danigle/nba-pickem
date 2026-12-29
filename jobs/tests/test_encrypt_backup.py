"""What reaches the public backups branch: nothing readable without the passphrase."""
import os
import subprocess
from pathlib import Path

SCRIPT = Path(__file__).parents[1] / "encrypt_backup.sh"
PASS = "a long enough passphrase"


def run(src, out, passphrase):
    return subprocess.run(["bash", SCRIPT, src, out], capture_output=True, text=True,
                          env={**os.environ, "BACKUP_PASSPHRASE": passphrase})


def test_round_trip_and_nothing_in_the_clear(tmp_path):
    src, out, back = tmp_path / "src", tmp_path / "out", tmp_path / "back"
    src.mkdir(), back.mkdir()
    (src / "players.json").write_text('[{"display_name": "Secret Sam"}]')
    (src / "README.md").write_text("Encrypted")
    assert run(src, out, PASS).returncode == 0
    assert sorted(p.name for p in out.iterdir()) == ["README.md", "backup.tar.gz.gpg"]
    assert b"Secret Sam" not in (out / "backup.tar.gz.gpg").read_bytes()
    # The restore command from the README.
    subprocess.run(f"gpg --batch --pinentry-mode loopback --passphrase '{PASS}' -d {out}/backup.tar.gz.gpg | tar -xz -C {back}",
                   shell=True, check=True, capture_output=True)
    assert (back / "players.json").read_text() == (src / "players.json").read_text()


def test_no_passphrase_means_no_backup_at_all(tmp_path):
    (tmp_path / "players.json").write_text("[]")
    result = run(tmp_path, tmp_path / "out", "")
    assert result.returncode == 1 and "BACKUP_PASSPHRASE" in result.stdout
    assert not (tmp_path / "out").exists()
