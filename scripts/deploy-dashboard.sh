#!/usr/bin/env bash
# Builds the coco.gradii.ai dashboard, ready to deploy, with its config made from the Keychain.
#
#   ./scripts/deploy-dashboard.sh            → prints the folder to deploy (a fresh temp folder)
#
# The secrets never live in the repo or in a long-lived file: they are in the login Keychain,
# service "coco-dashboard":
#   db-password     the MySQL password of u840295705_coco
#   admin-password  the dashboard's admin password (only its hash goes to the server)
# Deploy the printed folder to coco.gradii.ai (Hostinger, static/PHP), then delete it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DB_NAME="u840295705_coco"
DB_USER="u840295705_coco"

secret() { security find-generic-password -s coco-dashboard -a "$1" -w 2>/dev/null; }
DB_PASS="$(secret db-password)" || { echo "No db-password in the Keychain (service coco-dashboard)" >&2; exit 1; }
ADMIN_PASS="$(secret admin-password)" || { echo "No admin-password in the Keychain (service coco-dashboard)" >&2; exit 1; }
command -v php >/dev/null || { echo "php is needed to hash the admin password (brew install php)" >&2; exit 1; }

OUT="$(mktemp -d -t coco-dashboard)"
cp -R "$ROOT/dashboard/public/." "$OUT/"
rm -f "$OUT/private/config.example.php"

ADMIN_HASH="$(ADMIN_PASS="$ADMIN_PASS" php -r 'echo password_hash(getenv("ADMIN_PASS"), PASSWORD_DEFAULT);')"
php_str() { printf "%s" "$1" | php -r 'echo var_export(stream_get_contents(STDIN), true);'; }

umask 077
cat > "$OUT/private/config.php" <<EOF
<?php
// Written by scripts/deploy-dashboard.sh from the Keychain. Never commit this file.
const DB_HOST = '127.0.0.1';
const DB_NAME = '$DB_NAME';
const DB_USER = '$DB_USER';
const DB_PASS = $(php_str "$DB_PASS");
// Only per-employee codes are accepted (no shared token).
const INGEST_TOKEN_SHA256 = '';
const ADMIN_USER = 'admin';
const ADMIN_PASSWORD_HASH = $(php_str "$ADMIN_HASH");
EOF
php -l "$OUT/private/config.php" >/dev/null
echo "$OUT"
