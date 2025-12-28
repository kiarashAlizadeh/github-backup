#!/usr/bin/env bash
set -euo pipefail

MAX_RETRY=3
MIN_ZIP_SIZE=10240
CONCURRENCY="${CONCURRENCY:-4}"
BACKUP_MODE="${BACKUP_MODE:-zipball}" # zipball | mirror

ENCRYPT="${ENCRYPT:-false}"
BACKUPS_DIR="${BACKUPS_DIR:-backups}"
for arg in "$@"; do
  if [ "$arg" = "--encrypt" ]; then
    ENCRYPT="true"
  fi
done


USER="$(gh api user --jq .login)"
TIMESTAMP="$(date +'%Y-%m-%d_%H-%M')"
BACKUP_FOLDER="${BACKUPS_DIR}/${USER}_${TIMESTAMP}"
FINAL_ZIP="${BACKUPS_DIR}/${USER}_${TIMESTAMP}.zip"
ENCRYPTED_ZIP="${BACKUPS_DIR}/${USER}_${TIMESTAMP}-encrypted.zip"
REPORT_FILE="${BACKUP_FOLDER}/backup-report.txt"
DETAILS_FILE="${BACKUP_FOLDER}/repo-details.tsv"
REPO_LIST_FILE="${BACKUP_FOLDER}/repo-list.tsv"

PASSWORD="$(openssl rand -base64 32)"
if [ "$ENCRYPT" = "true" ]; then
  printf "\nZIP PASSWORD (SAVE IT NOW):\n%s\n\n" "$PASSWORD"
fi

mkdir -p "$BACKUP_FOLDER"
mkdir -p "$(dirname "$DETAILS_FILE")"
> "$DETAILS_FILE"
> "$REPO_LIST_FILE"

# Build complete owner/name/private list via API pagination (older gh may ignore large --limit)
page=1
while :; do
  lines="$(gh api -H "Accept: application/vnd.github+json" "/user/repos?per_page=100&page=$page&type=owner" --jq '.[] | "\(.owner.login)\t\(.name)\t\(.private)"' || true)"
  [ -z "$lines" ] && break
  printf "%s\n" "$lines" >> "$REPO_LIST_FILE"
  page=$((page+1))
done

total="$(wc -l < "$REPO_LIST_FILE" | tr -d ' ')"
pub_list="$(awk -F'\t' '$3=="false"{print "  "$2}' "$REPO_LIST_FILE")"
priv_list="$(awk -F'\t' '$3=="true"{print "  "$2}' "$REPO_LIST_FILE")"

cat >"$REPORT_FILE"<<EOF
GitHub Backup Report
===================
Account:
  $USER

Backup Date:
  $TIMESTAMP

Total repositories : $total

Public Repositories:
$pub_list

Private Repositories:
$priv_list

Mode:
  $BACKUP_MODE

Concurrency:
  $CONCURRENCY
EOF

token="$(gh auth token)"

if [ "$BACKUP_MODE" = "mirror" ]; then
  gh auth setup-git -h github.com >/dev/null 2>&1 || true
fi

download_repo() {
  owner="$1"
  name="$2"
  visibility="$3"
  path="$4"
  attempt=1
  success=0
  while [ "$attempt" -le "$MAX_RETRY" ] && [ "$success" -eq 0 ]; do
    echo "Downloading ${owner}/${name} (Attempt $attempt)..."
    if [ "$BACKUP_MODE" = "zipball" ]; then
      if curl -sSL \
        -H "Authorization: token $token" \
        -H "User-Agent: gh-backup-script" \
        "https://api.github.com/repos/${owner}/${name}/zipball" -o "$path"; then
        if [ -f "$path" ] && [ "$(stat -c%s "$path")" -gt "$MIN_ZIP_SIZE" ]; then
          size="$(stat -c%s "$path")"
          url="https://github.com/${owner}/${name}"
          printf "%s\t%s\t%s\t%s\tSUCCESS\n" "$name" "$([ "$visibility" = "true" ] && echo "private" || echo "public")" "$url" "$size" >> "$DETAILS_FILE"
          echo "${name} downloaded successfully"
          success=1
        else
          rm -f "$path"
          sleep 2
        fi
      else
        rm -f "$path"
        sleep 2
      fi
    else
      mkdir -p "$(dirname "$path")"
      if git clone --mirror "https://github.com/${owner}/${name}.git" "$path" >/dev/null 2>&1; then
        size="$(du -sb "$path" | cut -f1)"
        url="https://github.com/${owner}/${name}"
        printf "%s\t%s\t%s\t%s\tSUCCESS\n" "$name" "$([ "$visibility" = "true" ] && echo "private" || echo "public")" "$url" "$size" >> "$DETAILS_FILE"
        echo "${name} cloned successfully"
        success=1
      else
        rm -rf "$path"
        sleep 2
      fi
    fi
    attempt=$((attempt+1))
  done
  if [ "$success" -eq 0 ]; then
    url="https://github.com/${owner}/${name}"
    printf "%s\t%s\t%s\t0\tFAILED\n" "$name" "$([ "$visibility" = "true" ] && echo "private" || echo "public")" "$url" >> "$DETAILS_FILE"
    return 1
  fi
  return 0
}

active=0
while IFS=$'\t' read -r owner name visibility; do
  if [ "$BACKUP_MODE" = "zipball" ]; then
    path="${BACKUP_FOLDER}/${name}.zip"
  else
    path="${BACKUP_FOLDER}/git-mirrors/${owner}/${name}.git"
  fi
  download_repo "$owner" "$name" "$visibility" "$path" &
  active=$((active+1))
  if [ "$active" -ge "$CONCURRENCY" ]; then
    wait -n || true
    active=$((active-1))
  fi
done < "$REPO_LIST_FILE"
wait

echo >> "$REPORT_FILE"
echo "Repository Details:" >> "$REPORT_FILE"
awk -F'\t' '{printf "  %s (%s): %s | size=%s | %s\n",$1,$2,$3,$4,$5}' "$DETAILS_FILE" >> "$REPORT_FILE"

zip -r "$FINAL_ZIP" "$BACKUP_FOLDER"

if [ "$ENCRYPT" = "true" ] && command -v 7z >/dev/null 2>&1; then
  echo "Encrypting final ZIP..."
  7z a -tzip -p"$PASSWORD" -mem=AES256 "$ENCRYPTED_ZIP" "$BACKUP_FOLDER" >/dev/null
  rm -rf "$BACKUP_FOLDER"
  rm -f "$FINAL_ZIP"
  sha256sum "$ENCRYPTED_ZIP" > "${ENCRYPTED_ZIP}.sha256"
  echo
  echo "Backup completed successfully."
  echo "Encrypted file: $ENCRYPTED_ZIP"
  echo "Report is inside the encrypted archive: $REPORT_FILE"
elif [ "$ENCRYPT" = "true" ] && command -v gpg >/dev/null 2>&1; then
  echo "Encrypting final ZIP..."
  gpg --batch --yes --passphrase "$PASSWORD" --symmetric --cipher-algo AES256 -o "${FINAL_ZIP}.gpg" "$FINAL_ZIP"
  rm -rf "$BACKUP_FOLDER"
  rm -f "$FINAL_ZIP"
  sha256sum "${FINAL_ZIP}.gpg" > "${FINAL_ZIP}.gpg.sha256"
  echo
  echo "Backup completed successfully."
  echo "Encrypted file: ${FINAL_ZIP}.gpg"
  echo "Report is inside the encrypted archive: $REPORT_FILE"
else
  if [ "$ENCRYPT" = "true" ]; then
    echo "Warning: Encryption requested but no supported tool (7z/gpg) found."
  fi
  echo "Keeping unencrypted archive: $FINAL_ZIP"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$FINAL_ZIP" > "${FINAL_ZIP}.sha256"
  else
    echo "sha256sum not found, skipping checksum generation."
  fi
  rm -rf "$BACKUP_FOLDER"
  echo "Report included inside: $REPORT_FILE"
fi
