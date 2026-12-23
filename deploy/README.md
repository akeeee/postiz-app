# Scheduler Hub - local deploy (Phase 1)

## 1. What this is

The local Phase 1 stack for Scheduler Hub (Mac + ngrok). Upstream files are untouched except the 1-line cookie patch in `libraries/helpers/src/subdomain/subdomain.management.ts`; everything custom is in `deploy/`.

## 2. Prerequisites (Mac)

- A clone of the fork `akeeee/postiz-app` (plain `git clone`; no submodules needed).
- Docker Desktop with at least 6 GB RAM allocated (recommended; the image build lets Node use up to 4 GB).
- Docker Compose v2.24.4+ (needed for `ports: !override`).
- ngrok CLI installed and logged in (`ngrok config add-authtoken <token>`; never commit the token).
- The account's static dev domain (ngrok dashboard → Domains, e.g. `<name>.ngrok-free.app`).

## 3. Configure

```bash
cp deploy/env/local.env.example deploy/env/.env.local
openssl rand -hex 32      # JWT_SECRET
openssl rand -base64 32   # ENCRYPTION_KEY
```

Put the static domain into `MAIN_URL`, `FRONTEND_URL`, `NEXT_PUBLIC_BACKEND_URL` (`/api` suffix). Leave `NOT_SECURED` commented out.

Fill in `JWT_SECRET` and `ENCRYPTION_KEY`; they are empty on purpose, so compose fails fast until they are set.

Upstream hard-codes some keys under `environment:` in `docker-compose.yaml`; any key not re-declared in `deploy/docker-compose.local.yml` (e.g. LinkedIn, Reddit, Stripe, OpenAI) must be added to that override before its `.env.local` value takes effect.

## 4. Build and start

Only with Akkhawut's approval. The `postiz` image is built locally from the fork, which includes the cookie patch:

```bash
docker compose -f docker-compose.yaml -f deploy/docker-compose.local.yml --env-file deploy/env/.env.local build postiz
docker compose -f docker-compose.yaml -f deploy/docker-compose.local.yml --env-file deploy/env/.env.local up -d
# or in one step:
docker compose -f docker-compose.yaml -f deploy/docker-compose.local.yml --env-file deploy/env/.env.local up -d --build
ngrok http --url=https://<static-domain> http://localhost:4007
```

The first build takes a while. On Apple Silicon it builds native arm64; no platform flag is needed. Rebuild (`build postiz`) after pulling changes to the fork.

`--domain` is deprecated in current ngrok CLI versions; `--url` is current. Plain `ngrok http 4007` also uses the dev domain.

## 5. First login

Open `https://<static-domain>`, click "Visit Site" on the ngrok warning, and create the owner account. `DISABLE_REGISTRATION` stays `true`; the first owner signup is still allowed while no organization exists.

## 6. Smoke test

```bash
deploy/scripts/smoke-test.sh
```

## 7. Stop

```bash
docker compose -f docker-compose.yaml -f deploy/docker-compose.local.yml --env-file deploy/env/.env.local down
```

Never add `-v`, it deletes data. Stop ngrok with Ctrl+C.

## 8. OAuth callback URLs

`<static-domain>` = the ngrok dev domain.

| Provider | Callback URL |
|---|---|
| YouTube | `https://<static-domain>/integrations/social/youtube` |
| Facebook Page | `https://<static-domain>/integrations/social/facebook` |
| Instagram (via Facebook Page) | `https://<static-domain>/integrations/social/instagram` |
| Instagram Standalone | `https://<static-domain>/integrations/social/instagram-standalone` |
| Threads | `https://<static-domain>/integrations/social/threads` |
| X | `https://<static-domain>/integrations/social/x` |
| TikTok | `https://<static-domain>/integrations/social/tiktok` |
| TikTok Business | `https://<static-domain>/integrations/social/tiktok-business/` (trailing slash required) |

TikTok: choose `content_posting_method=UPLOAD` (draft/inbox) per post until the TikTok app is audited.

## 9. ngrok gotchas

- Free-tier warning (`ERR_NGROK_6024`): shown to browsers once; after "Visit Site" it is hidden for 7 days in that browser. OAuth redirects work after clicking through. Scripts and server-to-server webhooks don't get the warning.
- Host header: ngrok forwards to `127.0.0.1:4007` with the public Host. nginx in the container accepts any host (`server_name _`) and routes `/`, `/api/`, `/uploads/`. No host rewrite needed.
- Cookie domain: the fork's 1-line patch makes login work on the free `*.ngrok-free.app` / `*.ngrok-free.dev` domains.
- Restarting ngrok or Mac sleep takes the tunnel offline; the static domain stays the same. Scheduled posts don't run while the Mac sleeps.
- Stop ngrok when not testing. The URL is public.

## 10. Localhost fallback

Use the commented localhost URLs in `local.env.example` instead of the ngrok URLs. Set `NOT_SECURED=true` only there, and only if login loops.
