#!/usr/bin/env bash
# Runs the project's test suite (yarn test = drizzle migrations + jest) against a
# throwaway PostgreSQL container, mirroring the project's GitHub Actions "Tests" job.
# Only Buildkite files are involved; the project's code and tests are untouched.
set -euo pipefail

JOB="${BUILDKITE_JOB_ID:-local}"
NET="ci-net-${JOB}"
PG="ci-pg-${JOB}"

cleanup() {
  docker rm -f "${PG}" >/dev/null 2>&1 || true
  docker network rm "${NET}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker network create "${NET}"

docker run -d --name "${PG}" --network "${NET}" \
  -e POSTGRES_USER=postgres \
  -e POSTGRES_PASSWORD=secret \
  -e POSTGRES_DB=test_db \
  postgres:15-alpine

echo "--- Waiting for PostgreSQL to accept connections"
ready=""
for _ in $(seq 1 30); do
  if docker exec "${PG}" pg_isready -U postgres -d test_db >/dev/null 2>&1; then
    ready="yes"
    break
  fi
  sleep 2
done
if [ -z "${ready}" ]; then
  echo "PostgreSQL did not become ready in time" >&2
  exit 1
fi

echo "--- Installing dependencies and running tests"
set +e
docker run --rm --network "${NET}" \
  -v "${PWD}:/app" -w /app \
  -e YARN_CACHE_FOLDER=/app/.yarn-cache \
  -e NODE_ENV=test \
  -e DOTENV_CONFIG_QUIET=true \
  -e HOST=0.0.0.0 \
  -e PORT=8000 \
  -e CORS_ORIGIN_ALLOWED= \
  -e JWT_SECRET=secret \
  -e LOGGER_TYPE=broken \
  -e DB_USER=postgres \
  -e DB_PASSWORD=secret \
  -e DB_HOST="${PG}" \
  -e DB_NAME=test_db \
  -e DB_PORT=5432 \
  -e DB_SSL=false \
  -e TEST_DB_HOST="${PG}" \
  -e TEST_DB_NAME=test_db \
  -e TEST_DB_PORT=5432 \
  node:24 \
  sh -c "yarn install --frozen-lockfile && yarn test"
code=$?
set -e
exit "${code}"
