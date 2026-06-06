# Security Policy

## Reporting a Vulnerability

Do not open a public issue for a suspected vulnerability that could expose
Docker hosts or private keys. Use GitHub's private vulnerability reporting
feature for this repository.

Include the affected version or commit, reproduction steps, expected impact,
and any suggested mitigation. Please avoid including live credentials,
certificates, hostnames, or public IP addresses in the report.

## Scope

A valid client certificate provides unrestricted Docker API access and should
be treated as a root credential. Network-level access control remains the
operator's responsibility; this project does not configure a firewall or VPN.
