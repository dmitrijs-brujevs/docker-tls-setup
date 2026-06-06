# Contributing

Contributions are welcome through issues and pull requests.

## Development

The project intentionally uses Bash and standard Linux utilities only. Keep
changes portable across current systemd-based Docker Engine installations.

Before submitting a change, run:

```bash
bash -n docker-tls-setup.sh
shellcheck docker-tls-setup.sh
./docker-tls-setup.sh --help
```

Do not test the script on a host where restarting Docker would interrupt
production workloads. Never commit generated certificates, private keys,
passphrase files, or client archives.

## Pull Requests

- Keep changes focused and document user-visible behavior.
- Update `README.md` when flags, defaults, or security assumptions change.
- Add user-visible changes to the `Unreleased` section of `CHANGELOG.md` under
  `Added`, `Changed`, `Fixed`, or `Security` as appropriate.
- Explain how rollback behavior was tested when changing activation logic.
- Use clear commit messages written in the imperative mood.
