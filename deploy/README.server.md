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

- Docker Engine with Docker Compose v2.24.4+ (needed for `!override`).
- A domain, e.g. `hub.<domain>`, proxied to `127.0.0.1:4107`.
- Disk: the image is built on the server and the build needs several GB free.
- Memory: building the image from source can run out of memory on a small server; build the image elsewhere or use a bigger machine.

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

This setup is for a fresh server with empty volumes. Leave the existing local stack and its
data untouched.

Elasticsearch visibility data is not carried over. If you copy only the Temporal persistence DB
and start with an empty Postgres visibility store, existing workflows still run but are missing
from visibility queries. `deletePost` and `startWorkflow` in
`libraries/nestjs-libraries/src/database/prisma/posts/posts.service.ts` find running workflows
with `workflow.list` (`postId="..." AND ExecutionStatus="Running"`) to terminate them, and
swallow errors. Deleting a migrated post or moving it to draft would leave its workflow
running, and it could still publish.

**Do not migrate by copying the Temporal persistence DB plus an empty visibility store.**

Recommended: either let all pending schedules finish on the old install before switching, or
cancel those pending posts on the old install (while it still works) and recreate them on the
new server. Never run both installs with the same pending posts, or they may publish twice.

Postiz's `missingPostWorkflow` / `searchForMissingThreeHoursPosts` is not a full migration: it
only starts if `RUN_CRON` is set and only picks up queued posts whose publish date is already
past (within the last 2 days).
