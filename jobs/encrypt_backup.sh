#!/usr/bin/env bash
# Encrypt a backup folder: encrypt_backup.sh <folder from backup.py> <output folder>
# Needs BACKUP_PASSPHRASE. Only the encrypted file and the README come out.
set -euo pipefail
in=$1 out=$2
if [ "${#BACKUP_PASSPHRASE}" -lt 20 ]; then
  echo "Set the BACKUP_PASSPHRASE secret (20+ characters) first: README, Backups. Nothing was saved."
  exit 1
fi
mkdir -p "$out"
tar -czf - -C "$in" --exclude=README.md . |
  gpg --batch --yes --pinentry-mode loopback --passphrase-fd 3 --symmetric --cipher-algo AES256 \
      -o "$out/backup.tar.gz.gpg" 3<<<"$BACKUP_PASSPHRASE"
cp "$in/README.md" "$out/README.md"
