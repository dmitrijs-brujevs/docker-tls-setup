#!/usr/bin/env bash
set -Eeuo pipefail

# Configure Docker Engine remote access over mutual TLS for a dedicated server.
# Every run creates a new CA, immediately invalidating all previous clients.
# A generated client certificate grants root-equivalent access to this host.

readonly DEFAULT_CERT_ROOT="/etc/docker/tls"
readonly DEFAULT_VALID_DAYS="365"
readonly DEFAULT_BIND_ADDRESS="0.0.0.0"
readonly DEFAULT_PORT="2376"
readonly DEFAULT_SERVER_DNS="localhost"
readonly DOCKER_OVERRIDE="/etc/systemd/system/docker.service.d/10-docker-tls.conf"
readonly PROGRAM_NAME="${0##*/}"
readonly VERSION="1.0.0"

CERT_ROOT="$DEFAULT_CERT_ROOT"
VALID_DAYS="$DEFAULT_VALID_DAYS"
BIND_ADDRESS="$DEFAULT_BIND_ADDRESS"
PORT="$DEFAULT_PORT"
SERVER_DNS="$DEFAULT_SERVER_DNS"
SERVER_IP=""
CLIENT_NAME="project-admin"
CA_SUBJECT="/CN=Docker Private CA"
FORCE=0
PASSPHRASE_FILE=""
STAGING_DIR=""
BACKUP_DIR=""
DOCKERD_PATH=""

usage() {
  cat <<'USAGE'
Usage:
  sudo ./docker-tls-setup.sh \
    --server-ip 203.0.113.10 \
    [--server-dns localhost] \
    [--client-name project-admin] \
    [--bind-address 0.0.0.0] \
    [--port 2376] \
    [--cert-root /etc/docker/tls] \
    [--valid-days 365] \
    [--ca-subject '/CN=Docker Private CA'] \
    [--passphrase-file /root/docker-ca-passphrase] \
    [--force]

Options:
  --server-dns       DNS name included in the certificate (default: localhost).
  --server-ip        IPv4 address included in the server certificate (required).
  --client-name      Client certificate name (default: project-admin).
  --bind-address     IPv4 address used by dockerd (default: 0.0.0.0).
  --port             TLS port (default: 2376).
  --cert-root        Certificate storage directory (default: /etc/docker/tls).
  --valid-days       Certificate lifetime in days (default: 365).
  --ca-subject       OpenSSL subject for the private CA.
  --passphrase-file  File containing the CA private-key passphrase.
  --force            Replace this script's override or proceed with other
                     Docker systemd drop-ins after explicit review.
  --version          Print the script version.
  --help, -h         Show this help.

Every run replaces the active CA. Previously issued client certificates stop
working as soon as Docker restarts with the new certificate set.

The client certificate grants full, root-equivalent Docker access. Restrict TCP
port 2376 with a firewall or VPN.
USAGE
}

log() {
  printf '[docker-tls] %s\n' "$*"
}

fail() {
  printf '[docker-tls] ERROR: %s\n' "$*" >&2
  exit 1
}

argument_value() {
  local option="$1"
  local value="${2-}"

  [ -n "$value" ] || fail "Missing value for $option."
  printf '%s\n' "$value"
}

require_root() {
  [ "$(id -u)" -eq 0 ] || fail "This script must run as root."
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || fail "Required command is missing: $1"
}

validate_name() {
  case "$1" in
    ""|*[!A-Za-z0-9._-]*) fail "Invalid client name: $1" ;;
  esac
}

validate_dns_name() {
  local name="$1"

  [ "${#name}" -le 253 ] || fail "--server-dns must not exceed 253 characters."
  [[ "$name" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] ||
    fail "--server-dns is not a valid DNS name: $name"
  [[ "$name" != *..* ]] || fail "--server-dns must not contain empty labels."
}

validate_ipv4() {
  local option="$1"
  local address="$2"
  local octets=()
  local octet

  IFS=. read -r -a octets <<< "$address"
  [ "${#octets[@]}" -eq 4 ] || fail "$option is not a valid IPv4 address: $address"

  for octet in "${octets[@]}"; do
    [[ "$octet" =~ ^[0-9]{1,3}$ ]] ||
      fail "$option is not a valid IPv4 address: $address"
    [ "$((10#$octet))" -le 255 ] ||
      fail "$option is not a valid IPv4 address: $address"
  done
}

validate_integer() {
  case "$2" in
    ""|*[!0-9]*) fail "$1 must be a positive integer." ;;
  esac
  [ "$2" -gt 0 ] || fail "$1 must be greater than zero."
}

validate_absolute_path() {
  local option="$1"
  local path="$2"

  [[ "$path" == /* ]] || fail "$option must be an absolute path."
  [[ "$path" =~ ^/[A-Za-z0-9._/-]+$ ]] ||
    fail "$option contains characters that are unsafe in a systemd command."
}

parse_arguments() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --server-dns) SERVER_DNS=$(argument_value "$1" "${2-}"); shift 2 ;;
      --server-ip) SERVER_IP=$(argument_value "$1" "${2-}"); shift 2 ;;
      --client-name) CLIENT_NAME=$(argument_value "$1" "${2-}"); shift 2 ;;
      --bind-address) BIND_ADDRESS=$(argument_value "$1" "${2-}"); shift 2 ;;
      --port) PORT=$(argument_value "$1" "${2-}"); shift 2 ;;
      --cert-root) CERT_ROOT=$(argument_value "$1" "${2-}"); shift 2 ;;
      --valid-days) VALID_DAYS=$(argument_value "$1" "${2-}"); shift 2 ;;
      --ca-subject) CA_SUBJECT=$(argument_value "$1" "${2-}"); shift 2 ;;
      --passphrase-file) PASSPHRASE_FILE=$(argument_value "$1" "${2-}"); shift 2 ;;
      --force) FORCE=1; shift ;;
      --version) printf '%s %s\n' "$PROGRAM_NAME" "$VERSION"; exit 0 ;;
      --help|-h) usage; exit 0 ;;
      *) fail "Unknown argument: $1" ;;
    esac
  done
}

validate_arguments() {
  local existing_dropins

  [ -n "$SERVER_IP" ] || fail "--server-ip is required."
  validate_dns_name "$SERVER_DNS"
  validate_ipv4 "--server-ip" "$SERVER_IP"
  validate_ipv4 "--bind-address" "$BIND_ADDRESS"
  validate_name "$CLIENT_NAME"
  validate_integer "--port" "$PORT"
  validate_integer "--valid-days" "$VALID_DAYS"
  [ "$PORT" -le 65535 ] || fail "--port must not exceed 65535."
  validate_absolute_path "--cert-root" "$CERT_ROOT"
  [[ "$CA_SUBJECT" != *$'\n'* && "$CA_SUBJECT" != *$'\r'* ]] ||
    fail "--ca-subject must not contain line breaks."

  if [ -n "$PASSPHRASE_FILE" ]; then
    validate_absolute_path "--passphrase-file" "$PASSPHRASE_FILE"
    [ -f "$PASSPHRASE_FILE" ] || fail "Passphrase file does not exist."
    [ -r "$PASSPHRASE_FILE" ] || fail "Passphrase file is not readable."
  fi

  if [ -e "$DOCKER_OVERRIDE" ] && [ "$FORCE" -ne 1 ]; then
    fail "$DOCKER_OVERRIDE already exists. Review it or rerun with --force."
  fi

  existing_dropins=$(systemctl show --property=DropInPaths --value docker.service 2>/dev/null || true)
  if [ -n "$existing_dropins" ] && [ "$FORCE" -ne 1 ]; then
    fail "Docker already has systemd overrides: $existing_dropins. Review them or rerun with --force."
  fi
}

cleanup() {
  if [ -n "$STAGING_DIR" ] && [ -d "$STAGING_DIR" ]; then
    rm -rf "$STAGING_DIR"
  fi
}

trap cleanup EXIT

generate_certificates() {
  local ca_key_args=() passin_args=()

  STAGING_DIR=$(mktemp -d "$CERT_ROOT/.staging.XXXXXX")

  if [ -n "$PASSPHRASE_FILE" ]; then
    ca_key_args=(-aes256 -pass "file:$PASSPHRASE_FILE")
    passin_args=(-passin "file:$PASSPHRASE_FILE")
  fi

  log "Generating a new private CA. Previous clients will be revoked on activation."
  openssl genpkey \
    -algorithm RSA \
    -pkeyopt rsa_keygen_bits:4096 \
    "${ca_key_args[@]}" \
    -out "$STAGING_DIR/ca-key.pem"

  openssl req \
    -new \
    -x509 \
    -sha256 \
    -days "$VALID_DAYS" \
    -key "$STAGING_DIR/ca-key.pem" \
    "${passin_args[@]}" \
    -subj "$CA_SUBJECT" \
    -out "$STAGING_DIR/ca.pem"

  cat > "$STAGING_DIR/server.ext" <<EOF_SERVER_EXT
subjectAltName=DNS:${SERVER_DNS},IP:${SERVER_IP},IP:127.0.0.1
extendedKeyUsage=serverAuth
keyUsage=critical,digitalSignature,keyEncipherment
EOF_SERVER_EXT

  log "Generating Docker server certificate."
  openssl genpkey \
    -algorithm RSA \
    -pkeyopt rsa_keygen_bits:4096 \
    -out "$STAGING_DIR/server-key.pem"
  openssl req \
    -new \
    -sha256 \
    -key "$STAGING_DIR/server-key.pem" \
    -subj "/CN=$SERVER_DNS" \
    -out "$STAGING_DIR/server.csr"
  openssl x509 \
    -req \
    -sha256 \
    -days "$VALID_DAYS" \
    -in "$STAGING_DIR/server.csr" \
    -CA "$STAGING_DIR/ca.pem" \
    -CAkey "$STAGING_DIR/ca-key.pem" \
    "${passin_args[@]}" \
    -CAcreateserial \
    -extfile "$STAGING_DIR/server.ext" \
    -out "$STAGING_DIR/server-cert.pem"

  cat > "$STAGING_DIR/client.ext" <<'EOF_CLIENT_EXT'
extendedKeyUsage=clientAuth
keyUsage=critical,digitalSignature
EOF_CLIENT_EXT

  log "Generating client certificate for $CLIENT_NAME."
  openssl genpkey \
    -algorithm RSA \
    -pkeyopt rsa_keygen_bits:4096 \
    -out "$STAGING_DIR/key.pem"
  openssl req \
    -new \
    -sha256 \
    -key "$STAGING_DIR/key.pem" \
    -subj "/CN=$CLIENT_NAME" \
    -out "$STAGING_DIR/client.csr"
  openssl x509 \
    -req \
    -sha256 \
    -days "$VALID_DAYS" \
    -in "$STAGING_DIR/client.csr" \
    -CA "$STAGING_DIR/ca.pem" \
    -CAkey "$STAGING_DIR/ca-key.pem" \
    "${passin_args[@]}" \
    -CAcreateserial \
    -extfile "$STAGING_DIR/client.ext" \
    -out "$STAGING_DIR/cert.pem"

  openssl verify -CAfile "$STAGING_DIR/ca.pem" "$STAGING_DIR/server-cert.pem"
  openssl verify -CAfile "$STAGING_DIR/ca.pem" "$STAGING_DIR/cert.pem"

  rm -f \
    "$STAGING_DIR/server.csr" \
    "$STAGING_DIR/client.csr" \
    "$STAGING_DIR/server.ext" \
    "$STAGING_DIR/client.ext" \
    "$STAGING_DIR/ca.srl"

  chmod 0600 "$STAGING_DIR/ca-key.pem" "$STAGING_DIR/server-key.pem" "$STAGING_DIR/key.pem"
  chmod 0644 "$STAGING_DIR/ca.pem" "$STAGING_DIR/server-cert.pem" "$STAGING_DIR/cert.pem"
  chown -R root:root "$STAGING_DIR"

  tar \
    --directory="$STAGING_DIR" \
    --create \
    --gzip \
    --file="$STAGING_DIR/${CLIENT_NAME}-docker-client.tar.gz" \
    ca.pem cert.pem key.pem
  chmod 0600 "$STAGING_DIR/${CLIENT_NAME}-docker-client.tar.gz"
}

activate_certificates() {
  local active_dir="$CERT_ROOT/active"
  local timestamp

  timestamp=$(date -u +%Y%m%dT%H%M%SZ)

  if [ -d "$active_dir" ]; then
    BACKUP_DIR="$CERT_ROOT/releases/replaced-$timestamp"
    mv "$active_dir" "$BACKUP_DIR"
  fi

  mv "$STAGING_DIR" "$active_dir"
  STAGING_DIR=""

  log "New certificate authority activated in $active_dir."
}

restore_certificates() {
  local active_dir="$CERT_ROOT/active"
  local failed_dir

  if [ -d "$active_dir" ]; then
    failed_dir="$CERT_ROOT/releases/failed-$(date -u +%Y%m%dT%H%M%SZ)"
    mv "$active_dir" "$failed_dir"
  fi

  if [ -n "$BACKUP_DIR" ] && [ -d "$BACKUP_DIR" ]; then
    mv "$BACKUP_DIR" "$active_dir"
    BACKUP_DIR=""
  fi
}

configure_docker_service() {
  local override_dir override_backup=""

  override_dir=$(dirname "$DOCKER_OVERRIDE")
  mkdir -p "$override_dir"

  if [ -e "$DOCKER_OVERRIDE" ]; then
    override_backup="$DOCKER_OVERRIDE.backup.$(date -u +%Y%m%dT%H%M%SZ)"
    cp --preserve=mode,ownership,timestamps "$DOCKER_OVERRIDE" "$override_backup"
  fi

  cat > "$DOCKER_OVERRIDE" <<EOF_OVERRIDE
[Service]
ExecStart=
ExecStart=${DOCKERD_PATH} \\
  --host=fd:// \\
  --host=tcp://${BIND_ADDRESS}:${PORT} \\
  --tlsverify \\
  --tlscacert=${CERT_ROOT}/active/ca.pem \\
  --tlscert=${CERT_ROOT}/active/server-cert.pem \\
  --tlskey=${CERT_ROOT}/active/server-key.pem \\
  --containerd=/run/containerd/containerd.sock
EOF_OVERRIDE

  chmod 0644 "$DOCKER_OVERRIDE"
  chown root:root "$DOCKER_OVERRIDE"

  systemctl daemon-reload
  if ! systemctl restart docker || ! systemctl is-active --quiet docker; then
    log "Docker failed to start; restoring the previous configuration."
    restore_certificates

    if [ -n "$override_backup" ]; then
      cp --preserve=mode,ownership,timestamps "$override_backup" "$DOCKER_OVERRIDE"
    else
      rm -f "$DOCKER_OVERRIDE"
    fi

    systemctl daemon-reload
    systemctl restart docker || true
    fail "Docker failed to start with TLS configuration. The previous configuration was restored."
  fi
}

print_summary() {
  cat <<EOF_SUMMARY

Docker mutual TLS is configured.

Remote endpoint (IP):
  tcp://${SERVER_IP}:${PORT}

Client archive:
  ${CERT_ROOT}/active/${CLIENT_NAME}-docker-client.tar.gz

Example client environment after securely copying and extracting the archive:
  export DOCKER_HOST=tcp://${SERVER_IP}:${PORT}
  export DOCKER_TLS_VERIFY=1
  export DOCKER_CERT_PATH=/path/to/client-certs
  docker version

SECURITY WARNING:
  All client certificates issued by the previous CA are now invalid.
  The new client key grants root-equivalent control over this server. Keep it
  encrypted at rest, never commit it, and restrict TCP ${PORT} with a firewall
  or VPN before exposing the endpoint.
EOF_SUMMARY
}

main() {
  parse_arguments "$@"
  require_root
  require_command openssl
  require_command systemctl
  require_command tar
  require_command mktemp
  require_command dockerd
  DOCKERD_PATH=$(command -v dockerd)
  validate_arguments

  umask 077
  mkdir -p "$CERT_ROOT/releases"
  chmod 0700 "$CERT_ROOT" "$CERT_ROOT/releases"

  generate_certificates
  activate_certificates
  configure_docker_service
  print_summary
}

main "$@"
