#!/usr/bin/env bash
# A throwaway local Norish server for developing the iOS app: the published image plus
# Postgres and Valkey on a private Docker network, reachable at http://localhost:3000.
#   scripts/dev-server.sh up     start it and create the test account below
#   scripts/dev-server.sh down   stop it and delete its data
set -euo pipefail

NET=norish-ios-dev
TAG="${NORISH_TAG:-latest}"
TEST_NAME="iOS Tester"
TEST_EMAIL="ios-tester@norish.test"
TEST_PASSWORD="norish-ios-dev-password"

up() {
  docker network inspect "$NET" >/dev/null 2>&1 || docker network create "$NET" >/dev/null
  docker run -d --name norish-ios-dev-db --network "$NET" -p 55432:5432 \
    -e POSTGRES_PASSWORD=norish -e POSTGRES_DB=norish postgres:17-alpine >/dev/null
  docker run -d --name norish-ios-dev-valkey --network "$NET" -p 56379:6379 valkey/valkey:9 >/dev/null
  docker run -d --name norish-ios-dev-app --network "$NET" -p 3000:3000 \
    -e AUTH_URL=http://localhost:3000 \
    -e DATABASE_URL=postgres://postgres:norish@norish-ios-dev-db:5432/norish \
    -e VALKEY_URL=valkey://norish-ios-dev-valkey:6379 \
    -e MASTER_KEY="$(openssl rand -base64 32)" \
    "norishapp/norish:$TAG" >/dev/null
  echo -n "Waiting for Norish"
  until curl -sf http://localhost:3000/api/v1/health/ready >/dev/null; do echo -n .; sleep 2; done
  echo
  seed
}

seed() {
  curl -s -o /dev/null -w "sign-up: %{http_code}\n" http://localhost:3000/api/auth/sign-up/email \
    -H 'Content-Type: application/json' -H 'Origin: http://localhost:3000' \
    -d "{\"name\":\"$TEST_NAME\",\"email\":\"$TEST_EMAIL\",\"password\":\"$TEST_PASSWORD\"}"
  echo "Server: http://localhost:3000  Account: $TEST_EMAIL / $TEST_PASSWORD"
}

down() {
  docker rm -f norish-ios-dev-app norish-ios-dev-valkey norish-ios-dev-db >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
}

"${1:-up}"
