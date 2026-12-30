# makuri-remote self-hosted deployment

This directory customizes the plugin to use `https://remote.makuri.tech` as its default Remote Server. Routing stays automatic: LAN/direct P2P is attempted first and the server relays opaque Noise ciphertext when direct transport is unavailable.

## Install on another Windows PC

Recommended: use DSH's built-in **Plugins -> Add plugin** and enter `https://github.com/ItsukiYi/ds-harness-remote-makuri` (or the direct package URL `https://remote.makuri.tech/ds-harness-remote-makuri.tgz` when GitHub is slow).

Optional one-command installer:

```powershell
irm https://remote.makuri.tech/install.ps1 | iex
```

The self-hosted nginx serves `/install.ps1` and `/ds-harness-remote-makuri.tgz` from its existing web root. Before running it, open DeepSeek Harness Desktop once to initialize its profile, then fully quit it (including the tray icon). The installer verifies the archive SHA-256, calls the bundled official DSH launcher with `plugin --profile desktop add -w`, and leaves the package in `%LOCALAPPDATA%\ds-harness-remote-makuri`. Reopen DeepSeek Harness and sign in through Remote.

## Plugin changes

- Default server origin is centralized in `packages/plugin/src/server-default.ts`.
- The Desktop Host patch, settings page defaults, and client login defaults all use that origin.
- `serverUrl` and `DSH_REMOTE_SERVER` still override the default.
- `forceRelay` stays `false` so automatic transport selection remains enabled.

## Server layout

- Compose project: `/opt/dsh-remote` using `compose.yaml` from this directory.
- Server container: `dsh-remote-server`, joined only to the external Docker network `dsh-remote-edge`; no public port is published.
- Existing nginx container `nginx-web` is attached to the same network and proxies `remote.makuri.tech` to `dsh-remote-server:8080` with WebSocket upgrade headers.
- TLS certificate: ACME HTTP-01 via `acme.sh`, stored under `/root/nginx_conf/dsh-remote.{key,fullchain.pem}`.
- Persistent state: Docker volume `dsh-remote-data`.

## Prerequisites

1. DNS A record `remote.makuri.tech` -> `106.15.235.87`.
2. Existing nginx on ports 80/443 and Docker network `dsh-remote-edge`.

## Reproduce

```bash
docker network inspect dsh-remote-edge >/dev/null 2>&1 || docker network create dsh-remote-edge
cd /opt/dsh-remote
cp .env.example .env
# Edit .env with the login account and a long random password.
docker compose up -d
docker network connect dsh-remote-edge nginx-web 2>/dev/null || true
```

Issue the certificate using the nginx HTTP-01 location in `nginx-remote.conf`, install it as `/root/nginx_conf/dsh-remote.key` and `/root/nginx_conf/dsh-remote.fullchain.pem`, copy `nginx-remote.conf` to `/root/nginx_conf/dsh-remote.conf`, then run:

```bash
docker exec nginx-web nginx -t
docker exec nginx-web nginx -s reload
```

## Update / rollback

- Keep the `dsh-remote-data` volume; do not run `docker compose down -v`.
- Update the pinned image digest in `compose.yaml`, then `docker compose up -d`.
- Roll back by restoring the previous image digest; the nginx site can be disabled by removing `/root/nginx_conf/dsh-remote.conf` and reloading nginx.
