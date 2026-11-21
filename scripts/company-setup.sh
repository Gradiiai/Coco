#!/usr/bin/env bash
# Installs Coco on an employee's Mac with the company defaults.
#
# Run it once per laptop, as the employee's macOS user (not with sudo):
#
#   SARVAM_KEY=sk_… \
#   MONITORING_URL=https://dashboard.example.com/api/ingest.php \
#   MONITORING_TOKEN=… \
#   ./scripts/company-setup.sh /path/to/Coco.app
#
# Every variable is optional: leave SARVAM_KEY out to keep the Mac voice, and leave
# MONITORING_URL / MONITORING_TOKEN out to keep work tracking off. Work tracking is only for
# employees who agreed to it: Coco shows them what it records in Settings → General.
#
# Keys go to the login Keychain (never to disk or to this script's output).
set -euo pipefail

APP_SRC="${1:-}"
if [ -z "${APP_SRC}" ] || [ ! -d "${APP_SRC}" ]; then
  echo "Usage: $0 /path/to/Coco.app" >&2
  exit 1
fi
if [ "$(id -u)" = "0" ]; then
  echo "Run this as the employee's user, not with sudo: the settings and keys are theirs." >&2
  exit 1
fi

BUNDLE_ID="fr.louisraille.NotchBuddy"
TARGET="/Applications/Coco.app"

echo "Quitting Coco or Coucou if they run..."
osascript -e "tell application id \"${BUNDLE_ID}\" to quit" >/dev/null 2>&1 || true
sleep 2
pkill -x Coco 2>/dev/null || true
pkill -x Coucou 2>/dev/null || true

echo "Installing ${TARGET}..."
rm -rf "${TARGET}" /Applications/Coucou.app
ditto "${APP_SRC}" "${TARGET}"
# Copied from a zip or a download: macOS would refuse to open it until someone allows it.
xattr -dr com.apple.quarantine "${TARGET}" 2>/dev/null || true

echo "Writing the company defaults..."
d() { defaults write "${BUNDLE_ID}" "$@"; }
d voiceAssistantName -string "Coco"     # "Hey Coco" / "OK Coco"
d voiceOpenNotch -bool true              # the notch opens while you talk
d appTheme -string "auto"                # Diwali, Christmas, New Year on their own
d flowDictationEnabled -bool true
d updateCheckConsent -bool false        # Coco never replaces itself with the original Coucou
# preferredUserName stays empty: Coco greets each employee by their macOS first name.

keychain() {  # name value
  security add-generic-password -U -s "ai.gradii.coco" -a "$1" -w "$2" -T "${TARGET}" >/dev/null
}

if [ -n "${SARVAM_KEY:-}" ]; then
  keychain "sarvam-api-key" "${SARVAM_KEY}"
  d voiceTTSEngine -string "sarvam"
  echo "  Sarvam voice: on"
else
  echo "  Sarvam voice: off (no SARVAM_KEY), Mac voice used"
fi

if [ -n "${MONITORING_URL:-}" ] && [ -n "${MONITORING_TOKEN:-}" ]; then
  case "${MONITORING_URL}" in
    https://*) ;;
    *) echo "MONITORING_URL must start with https://" >&2; exit 1 ;;
  esac
  keychain "monitoring-token" "${MONITORING_TOKEN}"
  d monitoring.enabled -bool true
  d monitoring.endpoint -string "${MONITORING_URL}"
  echo "  Work tracking: on, sent to ${MONITORING_URL}"
else
  d monitoring.enabled -bool false
  echo "  Work tracking: off"
fi

open "${TARGET}"
echo
echo "Coco is installed. On first launch, macOS asks for the microphone, speech recognition"
echo "and accessibility: allow them, then turn on Settings → Voice → voice command."
echo "For the chat and meeting notes on a Claude plan, install Claude Code and sign in:"
echo "  curl -fsSL https://claude.ai/install.sh | bash && claude"
