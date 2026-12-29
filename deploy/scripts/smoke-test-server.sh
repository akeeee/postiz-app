#!/usr/bin/env bash
# Scheduler Hub - trimmed server smoke test. Read-only: never writes to the DB, never prints secrets.
set -euo pipefail

cd "$(dirname "$0")/../.."

ENV_FILE=deploy/env/.env.server
DC=(docker compose -p scheduler-hub-server -f docker-compose.yaml -f deploy/docker-compose.server.yml --env-file "$ENV_FILE")
EXPECTED_IMAGE=scheduler-hub-postiz:v2.30.1-local

env_value() { grep -E "^$1=" "$ENV_FILE" 2>/dev/null | tail -n1 | cut -d= -f2- || true; }
HTTP_PORT=$(env_value SERVER_HTTP_PORT)
HTTP_PORT=${HTTP_PORT:-4107}

PASSED=0
FAILED=0
SKIPPED=0
pass() { echo "PASS $*"; PASSED=$((PASSED + 1)); }
fail() { echo "FAIL $*"; FAILED=$((FAILED + 1)); }
skip() { echo "SKIP $*"; SKIPPED=$((SKIPPED + 1)); }
warn() { echo "WARN $*"; }

# 1. Tools
for tool in docker curl; do
  if command -v "$tool" >/dev/null 2>&1; then
    pass "tool: $tool found"
  else
    fail "tool: $tool not found"
  fi
done

# 2. Containers
for name in shs-postiz shs-postgres shs-redis shs-temporal shs-temporal-postgresql; do
  status=$(docker inspect -f '{{.State.Status}}' "$name" 2>/dev/null || echo "missing")
  if [ "$status" = "running" ]; then
    pass "container: $name running"
  else
    fail "container: $name is $status"
  fi
done
for name in shs-postgres shs-redis; do
  health=$(docker inspect -f '{{.State.Health.Status}}' "$name" 2>/dev/null || echo "missing")
  if [ "$health" = "healthy" ]; then
    pass "health: $name healthy"
  else
    fail "health: $name is $health"
  fi
done

# 3. Postgres (app)
if docker exec shs-postgres pg_isready -U postiz-user -d postiz-db-local >/dev/null 2>&1; then
  pass "postgres (app): pg_isready"
else
  fail "postgres (app): pg_isready failed"
fi

# 4. Postgres (Temporal)
if docker exec shs-temporal-postgresql pg_isready -U temporal >/dev/null 2>&1; then
  pass "postgres (temporal): pg_isready"
else
  fail "postgres (temporal): pg_isready failed"
fi

# 5. Redis
if [ "$(docker exec shs-redis redis-cli ping 2>/dev/null || true)" = "PONG" ]; then
  pass "redis: PONG"
else
  fail "redis: no PONG"
fi

# 6. Orchestrator health (node, because the image has no curl)
if health_body=$(docker exec shs-postiz node -e "fetch('http://localhost:3002/health/status').then(async r => { console.log(await r.text()); process.exit(r.ok ? 0 : 1); }).catch(() => process.exit(1))" 2>/dev/null) \
  && grep -q '"status":"ok"' <<<"$health_body"; then
  pass "orchestrator: $health_body"
else
  fail "orchestrator: /health/status not ok"
fi

# 7. Web UI
code=$(curl -fsS -o /dev/null -w '%{http_code}' "http://127.0.0.1:$HTTP_PORT/" 2>/dev/null || true)
if [ "$code" = "200" ]; then
  pass "web ui: 200"
else
  fail "web ui: http ${code:-none}"
fi

# 8. API
if curl -fsS "http://127.0.0.1:$HTTP_PORT/api/" 2>/dev/null | grep -q 'App is running!'; then
  pass "api: App is running!"
else
  fail "api: /api/ did not return 'App is running!'"
fi

# 9. Public URL (optional)
MAIN_URL=$(env_value MAIN_URL)
HIDDEN_PROVIDERS=$(env_value HIDDEN_PROVIDERS)
echo "MAIN_URL: ${MAIN_URL:-<unset>}"
if [[ "$MAIN_URL" == https://* ]]; then
  code=$(curl -sS -o /dev/null -w '%{http_code}' "$MAIN_URL/" 2>/dev/null || true)
  if [ "$code" = "200" ]; then
    pass "public url: $MAIN_URL/ 200"
  else
    fail "public url: $MAIN_URL/ http ${code:-none}"
  fi
else
  skip "public url (MAIN_URL is not https)"
fi

# 10. Merged config
config_json=""
if ! command -v python3 >/dev/null 2>&1; then
  skip "merged config (python3 not found)"
elif ! config_json=$("${DC[@]}" config --format json 2>/dev/null); then
  fail "merged config: docker compose config failed"
else
  q() { python3 -c "import json,sys; c=json.load(sys.stdin); print($1)" <<<"$config_json" 2>/dev/null || true; }

  merged_image=$(q 'c["services"]["postiz"].get("image","")')
  if [ "$merged_image" = "$EXPECTED_IMAGE" ]; then
    pass "merged image: $merged_image"
  else
    warn "merged image: $merged_image (expected $EXPECTED_IMAGE)"
  fi

  merged_url=$(q 'c["services"]["postiz"].get("environment",{}).get("MAIN_URL","")')
  if [ -n "$MAIN_URL" ] && [ "$merged_url" = "$MAIN_URL" ]; then
    pass "merged config: MAIN_URL matches $ENV_FILE"
  else
    fail "merged config: MAIN_URL is '$merged_url', expected '$MAIN_URL' (env precedence)"
  fi

  merged_hidden=$(q 'c["services"]["postiz"].get("environment",{}).get("HIDDEN_PROVIDERS") or ""')
  if [ "$merged_hidden" = "$HIDDEN_PROVIDERS" ]; then
    pass "merged config: HIDDEN_PROVIDERS matches $ENV_FILE"
  else
    fail "merged config: HIDDEN_PROVIDERS does not match $ENV_FILE"
  fi

  merged_es=$(q 'c["services"]["temporal"].get("environment",{}).get("ENABLE_ES","")')
  if [ "$merged_es" = "false" ]; then
    pass "merged config: temporal ENABLE_ES=false"
  else
    fail "merged config: temporal ENABLE_ES is '$merged_es', expected 'false'"
  fi

  for svc in temporal-elasticsearch temporal-ui temporal-admin-tools spotlight; do
    if [ "$(q "'$svc' in c['services']")" = "False" ]; then
      pass "merged config: $svc dropped"
    else
      fail "merged config: $svc still present"
    fi
  done
fi

echo "Smoke test: $PASSED passed, $FAILED failed, $SKIPPED skipped"
if [ "$FAILED" -gt 0 ]; then
  exit 1
fi
exit 0
