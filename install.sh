#!/usr/bin/env bash
set -Eeuo pipefail

readonly DEFAULT_REPOSITORY="dmitrijs-brujevs/docker-tls-setup"
readonly DEFAULT_REF="main"
readonly DEFAULT_INSTALL_PATH="/usr/local/sbin/docker-tls-setup"

REPOSITORY="${DOCKER_TLS_SETUP_REPOSITORY:-$DEFAULT_REPOSITORY}"
REF="${DOCKER_TLS_SETUP_REF:-$DEFAULT_REF}"
INSTALL_PATH="${DOCKER_TLS_SETUP_INSTALL_PATH:-$DEFAULT_INSTALL_PATH}"
TEMP_FILE=""

log() {
  printf '[docker-tls-installer] %s\n' "$*"
}

fail() {
  printf '[docker-tls-installer] ERROR: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [ -n "$TEMP_FILE" ]; then
    rm -f "$TEMP_FILE"
  fi
}

trap cleanup EXIT

require_root() {
  [ "$(id -u)" -eq 0 ] || fail "Run this installer as root."
}

download() {
  local url="$1"
  local destination="$2"

  if command -v curl >/dev/null 2>&1; then
    curl --fail --silent --show-error --location \
      --proto '=https' --tlsv1.2 \
      --output "$destination" \
      "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget --https-only --quiet --output-document="$destination" "$url"
  else
    fail "curl or wget is required."
  fi
}

main() {
  local script_url
  local install_dir

  require_root

  script_url="https://raw.githubusercontent.com/${REPOSITORY}/${REF}/docker-tls-setup.sh"
  install_dir=$(dirname "$INSTALL_PATH")
  TEMP_FILE=$(mktemp)

  log "Downloading docker-tls-setup from ${REPOSITORY}@${REF}."
  download "$script_url" "$TEMP_FILE"
  bash -n "$TEMP_FILE" || fail "The downloaded script failed Bash syntax validation."

  mkdir -p "$install_dir"
  install -m 0755 "$TEMP_FILE" "$INSTALL_PATH"
  rm -f "$TEMP_FILE"
  TEMP_FILE=""

  log "Installed $INSTALL_PATH."

  if [ "$#" -gt 0 ]; then
    log "Running docker-tls-setup."
    exec "$INSTALL_PATH" "$@"
  fi

  cat <<EOF_SUMMARY

Installation complete.

Run:
  sudo $INSTALL_PATH --help
EOF_SUMMARY
}

main "$@"
