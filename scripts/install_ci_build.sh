#!/usr/bin/env bash
set -euo pipefail

# Install a CI-built AntiDive.app locally and re-sign it with a stable identity so macOS keeps
# its privacy permissions across updates.
# Usage: scripts/install_ci_build.sh <run-id>   (or no argument for the latest run on this branch)

IDENTITY="${ANTIDIVE_SIGN_IDENTITY:-AntiDive Local Signing}"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
RUN_ID="${1:-$(gh run list --branch "${BRANCH}" --status success --limit 1 --json databaseId -q '.[0].databaseId')}"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

if ! security find-identity -p codesigning | grep -q "\"${IDENTITY}\""; then
  echo "ERROR: signing identity \"${IDENTITY}\" not found in the keychain." >&2
  exit 1
fi

echo "==> Downloading AntiDive from CI run ${RUN_ID}"
gh run download "${RUN_ID}" -n AntiDive-macos-arm64 -D "${WORK}"
(cd "${WORK}" && shasum -a 256 -c SHA256SUMS)
ditto -x -k "${WORK}"/AntiDive-v*.zip "${WORK}/unpacked"

echo "==> Re-signing with \"${IDENTITY}\""
codesign --force --deep --sign "${IDENTITY}" "${WORK}/unpacked/AntiDive.app"
codesign --verify --deep --strict "${WORK}/unpacked/AntiDive.app"

echo "==> Installing to /Applications/AntiDive.app"
pkill -f 'AntiDive.app/Contents/MacOS/AntiDive' || true
sleep 1
rm -rf /Applications/AntiDive.app
ditto "${WORK}/unpacked/AntiDive.app" /Applications/AntiDive.app
open /Applications/AntiDive.app
echo "==> Done. Permissions granted to this identity carry over."
