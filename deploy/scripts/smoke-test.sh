#!/usr/bin/env bash
# Scheduler Hub - Phase 1 local smoke test. Read-only: never writes to the DB, never prints secrets.
set -euo pipefail

cd "$(dirname "$0")/../.."

ENV_FILE=deploy/env/.env.local
DC=(docker compose -f docker-compose.yaml -f deploy/docker-compose.local.yml --env-file "$ENV_FILE")
EXPECTED_IMAGE=scheduler-hub-postiz:v2.30.1-local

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
for name in postiz postiz-postgres postiz-redis temporal temporal-postgresql temporal-elasticsearch temporal-ui temporal-admin-tools; do
  status=$(docker inspect -f '{{.State.Status}}' "$name" 2>/dev/null || echo "missing")
  if [ "$status" = "running" ]; then
    pass "container: $name running"
  else
    fail "container: $name is $status"
  fi
done
for name in postiz-postgres postiz-redis; do
  health=$(docker inspect -f '{{.State.Health.Status}}' "$name" 2>/dev/null || echo "missing")
  if [ "$health" = "healthy" ]; then
    pass "health: $name healthy"
  else
    fail "health: $name is $health"
  fi
done

# 3. Postgres (app)
if docker exec postiz-postgres pg_isready -U postiz-user -d postiz-db-local >/dev/null 2>&1; then
  pass "postgres (app): pg_isready"
else
  fail "postgres (app): pg_isready failed"
fi

# 4. Postgres (Temporal)
if docker exec temporal-postgresql pg_isready -U temporal >/dev/null 2>&1; then
  pass "postgres (temporal): pg_isready"
else
  fail "postgres (temporal): pg_isready failed"
fi

# 5. Redis
if [ "$(docker exec postiz-redis redis-cli ping 2>/dev/null || true)" = "PONG" ]; then
  pass "redis: PONG"
else
  fail "redis: no PONG"
fi

# 6. Temporal search attributes (organizationId + postId)
if sa_out=$(docker exec temporal-admin-tools temporal operator search-attribute list 2>&1); then
  missing=""
  for attr in organizationId postId; do
    if ! grep -q "$attr" <<<"$sa_out"; then
      missing="$missing $attr"
    fi
  done
  if [ -z "$missing" ]; then
    pass "temporal: search attributes organizationId, postId listed"
  else
    warn "temporal: search attribute(s)$missing not listed (normal right after first start)"
  fi
else
  fail "temporal: search-attribute list failed"
fi

# 7. Orchestrator health (node, because the image has no curl)
if health_body=$(docker exec postiz node -e "fetch('http://localhost:3002/health/status').then(async r => { console.log(await r.text()); process.exit(r.ok ? 0 : 1); }).catch(() => process.exit(1))" 2>/dev/null) \
  && grep -q '"status":"ok"' <<<"$health_body"; then
  pass "orchestrator: $health_body"
else
  fail "orchestrator: /health/status not ok"
fi

# 8. Web UI
code=$(curl -fsS -o /dev/null -w '%{http_code}' http://127.0.0.1:4007/ 2>/dev/null || true)
if [ "$code" = "200" ]; then
  pass "web ui: 200"
else
  fail "web ui: http ${code:-none}"
fi

# 9. API
if curl -fsS http://127.0.0.1:4007/api/ 2>/dev/null | grep -q 'App is running!'; then
  pass "api: App is running!"
else
  fail "api: /api/ did not return 'App is running!'"
fi

# 10. Temporal UI
code=$(curl -fsS -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/ 2>/dev/null || true)
if [ "$code" = "200" ]; then
  pass "temporal ui: 200"
else
  fail "temporal ui: http ${code:-none}"
fi

# 11. ngrok (optional) + merged config MAIN_URL
MAIN_URL=$(grep -E '^MAIN_URL=' "$ENV_FILE" 2>/dev/null | cut -d= -f2- || true)
echo "MAIN_URL: ${MAIN_URL:-<unset>}"
if [[ "$MAIN_URL" == https://* ]]; then
  code=$(curl -sS -o /dev/null -w '%{http_code}' -H 'ngrok-skip-browser-warning: true' "$MAIN_URL/" 2>/dev/null || true)
  if [ "$code" = "200" ]; then
    pass "ngrok: $MAIN_URL/ 200"
  else
    fail "ngrok: $MAIN_URL/ http ${code:-none}"
  fi
else
  skip "ngrok (MAIN_URL is not https)"
fi

config_json=""
if ! command -v python3 >/dev/null 2>&1; then
  skip "merged config MAIN_URL (python3 not found)"
  skip "merged image (python3 not found)"
elif ! config_json=$("${DC[@]}" config --format json 2>/dev/null); then
  fail "merged config: docker compose config failed"
  skip "merged image (docker compose config failed)"
else
  merged_url=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["services"]["postiz"].get("environment",{}).get("MAIN_URL",""))' <<<"$config_json" || true)
  if [ -n "$MAIN_URL" ] && [ "$merged_url" = "$MAIN_URL" ]; then
    pass "merged config: MAIN_URL matches $ENV_FILE"
  else
    fail "merged config: MAIN_URL is '$merged_url', expected '$MAIN_URL' (env precedence)"
  fi

  # 12. Merged image
  merged_image=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["services"]["postiz"].get("image",""))' <<<"$config_json" || true)
  if [ "$merged_image" = "$EXPECTED_IMAGE" ]; then
    pass "merged image: $merged_image"
  else
    warn "merged image: $merged_image (expected $EXPECTED_IMAGE)"
  fi
fi

echo "Smoke test: $PASSED passed, $FAILED failed, $SKIPPED skipped"
if [ "$FAILED" -gt 0 ]; then
  exit 1
fi
exit 0
