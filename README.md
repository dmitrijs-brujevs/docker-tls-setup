# Docker Engine Mutual TLS Setup

A small Bash utility that enables authenticated remote access to Docker Engine
through mutual TLS (mTLS) on a systemd-based Linux host.

The script creates a private certificate authority, issues one server and one
client certificate, installs a Docker systemd override, and restarts Docker. It
is intended for administrators who need direct Docker API access to a dedicated,
trusted server without exposing an unauthenticated TCP socket.

> [!WARNING]
> A Docker client certificate is equivalent to root access on the host. Anyone
> who obtains the generated client key can control containers, mount host paths,
> and access host data. Restrict the port with a firewall or VPN and protect the
> client archive as a privileged credential.

## Features

- Enables Docker's TLS-verified TCP endpoint while preserving the local socket.
- Creates a new 4096-bit RSA CA, server certificate, and client certificate.
- Adds the DNS name, public IPv4 address, and `127.0.0.1` as server SANs.
- Supports an encrypted CA private key through a root-only passphrase file.
- Archives the client certificate bundle for secure transfer.
- Refuses to overwrite existing Docker systemd drop-ins unless `--force` is set.
- Restores the previous certificates and service override when Docker fails to
  start with the new configuration.

## Requirements

- Linux with systemd
- Docker Engine installed as `docker.service`
- Bash 4 or newer
- OpenSSL
- GNU core utilities and `tar`
- Root access

The generated override follows the conventional Debian/Ubuntu Docker service
layout and uses `/run/containerd/containerd.sock`. Review the generated unit on
other distributions before using it in production.

## Installation

### Install from GitHub

Install the command into `/usr/local/sbin/docker-tls-setup`:

```bash
curl -fsSL https://raw.githubusercontent.com/dmitrijs-brujevs/docker-tls-setup/main/install.sh \
  | sudo bash
```

Install it and immediately configure Docker by passing arguments after
`bash -s --`:

```bash
curl -fsSL https://raw.githubusercontent.com/dmitrijs-brujevs/docker-tls-setup/main/install.sh \
  | sudo bash -s -- \
      --server-ip 203.0.113.10 \
      --client-name project-admin
```

For reproducible installation, replace `main` in the installer URL and set the
same released tag or commit SHA for the downloaded script:

```bash
curl -fsSL https://raw.githubusercontent.com/dmitrijs-brujevs/docker-tls-setup/YOUR_COMMIT_SHA/install.sh \
  | sudo env DOCKER_TLS_SETUP_REF=YOUR_COMMIT_SHA bash
```

Running code directly from a URL grants it root access. Pin a reviewed release
or download and inspect `install.sh` before executing it on a production host.

### Install from a Clone

Clone the repository and review the scripts:

```bash
git clone https://github.com/dmitrijs-brujevs/docker-tls-setup.git
cd docker-tls-setup
./docker-tls-setup.sh --help
```

No package installation step is required. The installer needs `curl` or `wget`.

## Usage

```bash
sudo docker-tls-setup \
  --server-dns docker.example.com \
  --server-ip 203.0.113.10 \
  --client-name project-admin \
  --passphrase-file /root/docker-ca-passphrase
```

Create the passphrase file without leaving the secret in shell history:

```bash
sudo install -m 0600 /dev/null /root/docker-ca-passphrase
sudo bash -c 'read -rsp "CA passphrase: " secret; printf "%s" "$secret" > /root/docker-ca-passphrase; echo'
```

### Options

| Option | Description | Default |
| --- | --- | --- |
| `--server-dns` | DNS name placed in the server certificate | `localhost` |
| `--server-ip` | IPv4 address placed in the server certificate | required |
| `--client-name` | Client certificate and archive name | `project-admin` |
| `--bind-address` | Address used by the Docker TCP listener | `0.0.0.0` |
| `--port` | Docker TLS port | `2376` |
| `--cert-root` | Certificate storage directory | `/etc/docker/tls` |
| `--valid-days` | Certificate validity period | `365` |
| `--ca-subject` | OpenSSL subject for the private CA | `/CN=Docker Private CA` |
| `--passphrase-file` | File containing the CA key passphrase | none |
| `--force` | Proceed when Docker systemd drop-ins already exist | disabled |
| `--help`, `-h` | Print help and exit | |
| `--version` | Print the script version and exit | |
When `--server-dns` is omitted, connect to the endpoint using `--server-ip`.
Set a real DNS name when clients will connect through that hostname.

## Generated Files

Active credentials are stored under `/etc/docker/tls/active/` by default:

```text
ca.pem                 CA certificate distributed to clients
ca-key.pem             CA private key; never distribute
server-cert.pem        Docker server certificate
server-key.pem         Docker server private key
cert.pem                Client certificate
key.pem                 Client private key
<client-name>-docker-client.tar.gz  Client certificate bundle
```

The script installs this systemd drop-in:

```text
/etc/systemd/system/docker.service.d/10-docker-tls.conf
```

Existing active credentials are moved to a timestamped directory under
`/etc/docker/tls/releases/`. These copies are retained for operational recovery
and remain sensitive.

## Connect a Client

Transfer the generated archive over a secure channel, extract it into a private
directory, and configure the Docker CLI:

```bash
mkdir -m 0700 "$HOME/.docker/remote-server"
tar -xzf project-admin-docker-client.tar.gz \
  -C "$HOME/.docker/remote-server"
chmod 0600 "$HOME/.docker/remote-server/key.pem"

export DOCKER_HOST=tcp://docker.example.com:2376
export DOCKER_TLS_VERIFY=1
export DOCKER_CERT_PATH="$HOME/.docker/remote-server"
docker version
```

Alternatively, extract the client bundle into
`/etc/docker/certs/current` and connect to the server IP directly:

```bash
sudo install -d -m 0700 /etc/docker/certs/current
sudo tar -xzf project-admin-docker-client.tar.gz \
  -C /etc/docker/certs/current

export DOCKER_HOST=tcp://203.0.113.10:2376 DOCKER_TLS_VERIFY=1 DOCKER_CERT_PATH=/etc/docker/certs/current
docker version
```

The value must match the IP passed to `--server-ip` during setup.

A Docker context is a convenient persistent alternative:

```bash
docker context create remote-server \
  --docker "host=tcp://docker.example.com:2376,ca=$HOME/.docker/remote-server/ca.pem,cert=$HOME/.docker/remote-server/cert.pem,key=$HOME/.docker/remote-server/key.pem"
docker context use remote-server
```

## Rotation and Rollback

Every successful run creates a completely new CA. As soon as Docker restarts,
all client certificates issued by the previous CA become invalid. There is no
overlap period and no certificate revocation list.

If Docker does not start with the generated configuration, the script removes
the failed active set, restores the previous active set when one exists,
restores or removes its systemd drop-in, reloads systemd, and attempts to start
Docker again.

`--force` is deliberately explicit. Existing drop-ins may contain distribution-
or operator-specific flags; inspect them with the following command before
allowing replacement:

```bash
systemctl cat docker.service
```

## Network Security

This project does not modify firewall rules. Before running the script, allow
the configured TCP port only from a trusted source network, bastion host, or VPN.
Do not expose the endpoint to the unrestricted public Internet.

mTLS authenticates clients but does not provide per-user, per-project, or
per-container authorization. Use a Docker authorization plugin or a more
restricted deployment interface when different clients require different
permissions.

## Development

```bash
bash -n docker-tls-setup.sh
shellcheck docker-tls-setup.sh
./docker-tls-setup.sh --help
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines and
[SECURITY.md](SECURITY.md) for vulnerability reporting.

## License

Licensed under the [MIT License](LICENSE).
