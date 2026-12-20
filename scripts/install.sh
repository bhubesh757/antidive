#!/usr/bin/env bash
set -euo pipefail

# Zero-sudo AntiDive macOS installer modeled on Freefall's SHA256-verified release flow.
# Verifies download against SHA256SUMS before extracting anything.

REPO="${ANTIDIVE_REPO:-bhubesh757/antidive}"
VERSION="${ANTIDIVE_VERSION:-0.1.0}"
ARCH="$(uname -m)"
OS="$(uname -s)"

if [[ "${OS}" != "Darwin" ]]; then
  echo "ERROR: This installer currently supports macOS (Darwin) only." >&2
  exit 1
fi

ARCHIVE="AntiDive-v${VERSION}-macos-${ARCH}.zip"
BASE_URL="https://github.com/${REPO}/releases/download/v${VERSION}"
INSTALL_DIR="${ANTIDIVE_INSTALL_DIR:-/Applications}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "==> Downloading ${ARCHIVE} and SHA256SUMS from v${VERSION}"
curl -fsSL "${BASE_URL}/${ARCHIVE}" -o "${TMP_DIR}/${ARCHIVE}"
curl -fsSL "${BASE_URL}/SHA256SUMS" -o "${TMP_DIR}/SHA256SUMS"

echo "==> Verifying SHA-256 checksum"
EXPECTED="$(grep "  ${ARCHIVE}$" "${TMP_DIR}/SHA256SUMS" | awk '{print $1}')"
if [[ -z "${EXPECTED}" ]]; then
  echo "ERROR: Checksum entry for ${ARCHIVE} not found in SHA256SUMS." >&2
  exit 1
fi
ACTUAL="$(shasum -a 256 "${TMP_DIR}/${ARCHIVE}" | awk '{print $1}')"
if [[ "${EXPECTED}" != "${ACTUAL}" ]]; then
  echo "ERROR: SHA-256 mismatch! Expected ${EXPECTED}, got ${ACTUAL}" >&2
  exit 1
fi

echo "==> Extracting to ${INSTALL_DIR}/AntiDive.app"
mkdir -p "${INSTALL_DIR}"
ditto -x -k "${TMP_DIR}/${ARCHIVE}" "${TMP_DIR}/unpacked"
if [[ -e "${INSTALL_DIR}/AntiDive.app" && "${ANTIDIVE_FORCE:-0}" != "1" ]]; then
  if [[ -r /dev/tty ]]; then
    read -r -p "Replace existing ${INSTALL_DIR}/AntiDive.app? [y/N] " REPLY < /dev/tty
  else
    echo "ERROR: existing app found and no TTY; re-run with ANTIDIVE_FORCE=1" >&2
    exit 1
  fi
  if [[ ! "${REPLY}" =~ ^[Yy]$ ]]; then
    echo "Aborted without modifying ${INSTALL_DIR}/AntiDive.app."
    exit 0
  fi
fi
rm -rf "${INSTALL_DIR}/AntiDive.app"
mv "${TMP_DIR}/unpacked/AntiDive.app" "${INSTALL_DIR}/AntiDive.app"

echo "==> Installed: ${INSTALL_DIR}/AntiDive.app"
echo "Note: Because dev releases are unsigned, macOS Gatekeeper may ask you to allow the app"
echo "      under System Settings -> Privacy & Security -> Open Anyway (first launch only)."
echo "Next:"
echo "  1. Start bundled brain: \"${INSTALL_DIR}/AntiDive.app/Contents/Resources/run_brain.sh\""
echo "  2. Launch menu bar app: open \"${INSTALL_DIR}/AntiDive.app\""
echo "  3. Grant Screen Recording, Accessibility, and Input Monitoring permissions."
