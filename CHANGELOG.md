# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

### Changed

### Fixed

### Security

## [1.0.0] - 2026-06-06

### Added

- Bash utility for configuring Docker Engine remote access with mutual TLS.
- Generation of a private CA, server certificate, and client certificate bundle.
- Server certificate SANs for the configured DNS name, server IPv4 address, and
  `127.0.0.1`.
- Optional encrypted CA private key through `--passphrase-file`.
- Configurable bind address, port, certificate root, validity period, CA subject,
  and client name.
- Certificate rotation with timestamped storage of replaced credentials.
- Docker systemd drop-in installation while preserving the local `fd://` socket.
- Rollback of certificates and the systemd override when Docker fails to start.
- HTTPS installer for installing the command into `/usr/local/sbin` and optionally
  running setup immediately.
- Documentation for remote access by DNS or IP, client certificate installation,
  Docker contexts, security assumptions, and network restrictions.
- Repository metadata including contribution guidelines, security policy,
  editor settings, line-ending rules, and secret-aware ignore rules.

### Security

- Docker TCP access requires a client certificate signed by the generated CA.
- Private keys and client archives are created with restrictive permissions.
- Existing Docker systemd drop-ins require explicit `--force` confirmation.
- Installer downloads use HTTPS and validate the downloaded script's Bash
  syntax before installation.

[Unreleased]: https://github.com/dmitrijs-brujevs/docker-tls-setup/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/dmitrijs-brujevs/docker-tls-setup/releases/tag/v1.0.0
