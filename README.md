# GitHub Backup (WSL-friendly Bash)

Back up all repositories owned by the authenticated GitHub user using GitHub CLI (`gh`). Downloads happen in parallel, produce a timestamped archive, and optionally encrypt the final ZIP. Outputs are stored inside a dedicated `backups/` directory that is ignored by Git.

## Features

- Enumerates all user-owned repositories via `gh api` with pagination.
- Parallel downloads with configurable `CONCURRENCY`.
- Two backup modes:
  - `zipball`: fetches source ZIP of the default branch via GitHub API.
  - `mirror`: `git clone --mirror` for full history.
- Robust retries and file-size validation (`MAX_RETRY`, `MIN_ZIP_SIZE`).
- Generates a human-readable report and TSV details.
- Creates a consolidated ZIP of the backup folder.
- Optional encryption of the final archive (`--encrypt`) using:
  - AES‑256 ZIP via `7z` if available.
  - AES‑256 symmetric via `gpg` if `7z` is unavailable.
- Cleans up the temporary backup folder, leaving only the final archive.
- Stores everything under `backups/` (added to `.gitignore`).

## Requirements

- WSL (Ubuntu or similar) or any Unix-like environment.
- Tools:
  - `gh` (GitHub CLI) and authenticated: `gh auth login`
  - `curl`
  - `zip`
  - `git` (required for `mirror` mode)
  - Optional encryption:
    - `p7zip-full` (provides `7z`), or
    - `gpg`

## Install (WSL)

```bash
sudo apt update
sudo apt install -y gh curl zip git p7zip-full gpg
gh auth login
```

## Script

- Entry point: `backup-github-wsl.sh`
- Outputs directory: `backups/`

## Quick Start

```bash
cd /mnt/c/Users/Ariana/Projects/github-backup
chmod +x backup-github-wsl.sh
./backup-github-wsl.sh
```

Result: an unencrypted archive like `backups/<USERNAME>_<YYYY-MM-DD_HH-MM>.zip` and a checksum (if `sha256sum` is available).

## Usage (Windows PowerShell)

```powershell
wsl bash -lc "cd /mnt/c/Users/Ariana/Projects/github-backup && chmod +x backup-github-wsl.sh && ./backup-github-wsl.sh"
```

## Flags and Environment Variables

- `--encrypt`
  - Enables encryption of the final archive.
  - When enabled, a random password is printed once; save it immediately.
- `BACKUP_MODE` (default: `zipball`)
  - `zipball` to download source ZIPs.
  - `mirror` to clone full Git history with `git --mirror`.
  - Example:
    ```bash
    BACKUP_MODE=mirror ./backup-github-wsl.sh
    ```
- `CONCURRENCY` (default: `4`)
  - Number of parallel downloads/clones.
  - Example:
    ```bash
    CONCURRENCY=8 ./backup-github-wsl.sh
    ```
- `BACKUPS_DIR` (default: `backups`)
  - Where all artifacts are written.
  - Example:
    ```bash
    BACKUPS_DIR="/mnt/c/Users/Ariana/Backups" ./backup-github-wsl.sh
    ```
- `MAX_RETRY` (default: `3`)
- `MIN_ZIP_SIZE` (default: `10240` bytes)

## Examples

- Unencrypted, default mode:
  ```bash
  ./backup-github-wsl.sh
  ```
- Encrypted with `7z`/`gpg`:
  ```bash
  ./backup-github-wsl.sh --encrypt
  ```
- Mirror mode with higher concurrency:
  ```bash
  BACKUP_MODE=mirror CONCURRENCY=8 ./backup-github-wsl.sh
  ```
- Custom output directory:
  ```bash
  BACKUPS_DIR="/mnt/c/Users/Ariana/Backups" ./backup-github-wsl.sh
  ```

## Outputs

Inside `backups/<USERNAME>_<TIMESTAMP>/`:

- Per-repo ZIPs or bare mirrors.
- `backup-report.txt`: summary and lists of public/private repos.
- `repo-details.tsv`: name, visibility, URL, size, status.
- `repo-list.tsv`: raw list used for processing.

Final artifacts in `backups/`:

- Unencrypted: `<USERNAME>_<TIMESTAMP>.zip` plus optional `<USERNAME>_<TIMESTAMP>.zip.sha256`.
- Encrypted with `7z`: `<USERNAME>_<TIMESTAMP>-encrypted.zip` and `<...>-encrypted.zip.sha256`.
- Encrypted with `gpg`: `<USERNAME>_<TIMESTAMP>.zip.gpg` and `<...>.zip.gpg.sha256`.

After completion, the temporary backup folder is removed; the final archive remains in `backups/`.

## Notes

- Only user-owned repositories are backed up (org repos are excluded by default).
- `zipball` mode stores source archives of the default branch (no full history).
- `mirror` mode clones full history; ensure `git` and network access are available.
- Checksums are created only if `sha256sum` exists; otherwise skipped.

## Troubleshooting

- Not authenticated:
  ```bash
  gh auth login
  ```
- Encryption requested but tool not found:
  - The script warns and keeps an unencrypted archive.
- Parallel downloads stall:
  - Adjust `CONCURRENCY` based on your network and CPU.
- Password not shown:
  - Password is printed only when `--encrypt` is used.
