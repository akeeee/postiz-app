# Scheduler Hub - trimmed server setup

A lean Compose override for running Scheduler Hub on a **fresh server**. It is a separate
compose project (`scheduler-hub-server`, containers `shs-*`, network
`scheduler-hub-server-temporal`, own volumes). The local Mac setup (`deploy/README.md`,
`deploy/docker-compose.local.yml`) is unchanged.

## What is trimmed

- No Elasticsearch: Temporal runs with `ENABLE_ES=false` and uses Postgres visibility.
  `temporalio/auto-setup` creates the `temporal_visibility` database on first start.
- No Temporal UI, Spotlight or `temporal-admin-tools` (given a never-enabled `disabled` profile).
- Temporal port 7233 is not published on the host. The app listens on
  `127.0.0.1:${SERVER_HTTP_PORT:-4107}`; put a reverse proxy with TLS in front.

## Prerequisites

- Docker Engine with the Compose v2 plugin (the override uses `!override`).
- A domain, e.g. `hub.<domain>`, proxied to `127.0.0.1:4107`.
- Disk: the image is built on the server and the build needs several GB free.

## Configure

```bash
cp deploy/env/server.env.example deploy/env/.env.server
openssl rand -hex 32     # -> JWT_SECRET
openssl rand -base64 32  # -> ENCRYPTION_KEY (keep it safe)
```

Set `MAIN_URL`, `FRONTEND_URL`, `NEXT_PUBLIC_BACKEND_URL` to your domain. Compose fails fast
while a required value is empty.

## Build / start / stop

```bash
DC="docker compose -p scheduler-hub-server -f docker-compose.yaml -f deploy/docker-compose.server.yml --env-file deploy/env/.env.server"
$DC build postiz
$DC up -d
$DC ps
$DC logs -f postiz
$DC down          # never `down -v`: it deletes the databases and uploads
```

## Smoke test

```bash
deploy/scripts/smoke-test-server.sh
```

Read-only. Prints PASS/FAIL/SKIP per check and exits non-zero on any FAIL.

## Providers

`HIDDEN_PROVIDERS` only hides providers from the add-channel screen (exact identifier match).
It saves little or no RAM. Kept visible: facebook, x, linkedin, linkedin-page, instagram,
instagram-standalone, youtube, tiktok, tiktok-business, threads.

- `instagram-standalone` stays visible (needs `INSTAGRAM_APP_ID` / `INSTAGRAM_APP_SECRET`).
- LinkedIn stays visible but will not connect until LinkedIn keys are added to the override
  and the env file (not in this pass).

## Migration note

This setup is for a fresh server. Pending schedules live as Temporal workflows in the Temporal
Postgres persistence DB. Moving an existing install means copying the Temporal Postgres data
(plus the app Postgres and the uploads volume). Visibility data from Elasticsearch is not
carried over; Temporal offers dual visibility for migrating visibility stores.
