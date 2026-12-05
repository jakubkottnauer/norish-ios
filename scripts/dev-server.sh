#!/usr/bin/env bash
# A throwaway local Norish server for developing the iOS app: the published image plus
# Postgres, Valkey and a mock OIDC provider on a private Docker network, at http://localhost:3000.
#   scripts/dev-server.sh up         start it and create the test account below
#   scripts/dev-server.sh trust-sim  trust the dev CA in the booted simulator (for OIDC sign-in)
#   scripts/dev-server.sh down       stop it and delete its data
#
# OIDC: a native app can only sign in through an https provider (Better Auth's Expo proxy refuses
# anything else), so the mock provider is served over TLS with a throwaway CA in scripts/.dev-tls,
# at the Mac's LAN address, which both the Norish container and the simulator's browser reach.
set -euo pipefail

NET=norish-ios-dev
TAG="${NORISH_TAG:-latest}"
TEST_NAME="iOS Tester"
TEST_EMAIL="ios-tester@norish.test"
TEST_PASSWORD="norish-ios-dev-password"

TLS="$(cd "$(dirname "$0")" && pwd)/.dev-tls"
LAN_IP="${LAN_IP:-$(ipconfig getifaddr en0 || ipconfig getifaddr en1)}"

make_ca() {
  [ -f "$TLS/idp.p12" ] && return
  mkdir -p "$TLS" && cd "$TLS"
  openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 30 -subj "/CN=Norish iOS Dev CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -keyout idp.key -out idp.csr -subj "/CN=$LAN_IP" 2>/dev/null
  printf "subjectAltName=IP:%s,DNS:localhost\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n" "$LAN_IP" > ext.cnf
  openssl x509 -req -in idp.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out idp.pem -days 30 -extfile ext.cnf 2>/dev/null
  openssl pkcs12 -export -inkey idp.key -in idp.pem -certfile ca.pem -out idp.p12 -passout pass:devpass -name idp 2>/dev/null
  cd - >/dev/null
}

up() {
  make_ca
  docker network inspect "$NET" >/dev/null 2>&1 || docker network create "$NET" >/dev/null
  docker run -d --name norish-ios-dev-db --network "$NET" -p 55432:5432 \
    -e POSTGRES_PASSWORD=norish -e POSTGRES_DB=norish postgres:17-alpine >/dev/null
  docker run -d --name norish-ios-dev-valkey --network "$NET" -p 56379:6379 valkey/valkey:9 >/dev/null
  docker run -d --name norish-ios-dev-idp --network "$NET" -p 8443:8080 -v "$TLS:/tls:ro" -e LOG_LEVEL=WARN \
    -e JSON_CONFIG='{"interactiveLogin":false,"httpServer":{"type":"NettyWrapper","ssl":{"keyPassword":"devpass","keystoreFile":"/tls/idp.p12","keystoreType":"PKCS12","keystorePassword":"devpass"}},"tokenCallbacks":[{"issuerId":"default","tokenExpiry":3600,"requestMappings":[{"requestParam":"grant_type","match":"*","claims":{"sub":"oidc-tester","email":"oidc-tester@norish.test","email_verified":true,"name":"OIDC Tester","aud":["norish-ios"]}}]}]}' \
    ghcr.io/navikt/mock-oauth2-server:2.1.10 >/dev/null
  # OIDC_WELLKNOWN is spelled out: Norish 0.27 resolves the discovery document against an issuer
  # with a path (".../default") by replacing its last segment.
  docker run -d --name norish-ios-dev-app --network "$NET" -p 3000:3000 -v "$TLS/ca.pem:/tls/ca.pem:ro" \
    -e NODE_EXTRA_CA_CERTS=/tls/ca.pem -e PASSWORD_AUTH_ENABLED=true \
    -e OIDC_NAME="Mock IdP" -e OIDC_ISSUER="https://$LAN_IP:8443/default" \
    -e OIDC_WELLKNOWN="https://$LAN_IP:8443/default/.well-known/openid-configuration" \
    -e OIDC_CLIENT_ID=norish-ios -e OIDC_CLIENT_SECRET=norish-ios-secret \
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
  # The first account turns registration off; turn it back on so the OIDC tester can sign up.
  local cookie
  cookie=$(curl -s -D - -o /dev/null http://localhost:3000/api/auth/sign-in/email -H 'Content-Type: application/json' \
    -H 'expo-origin: norish://' -d "{\"email\":\"$TEST_EMAIL\",\"password\":\"$TEST_PASSWORD\"}" \
    | sed -n 's/^set-cookie: \([^;]*\);.*/\1/Ip' | paste -sd ';' -)
  curl -s -o /dev/null -X POST http://localhost:3000/api/trpc/admin.updateRegistration \
    -H "Cookie: $cookie" -H 'Content-Type: application/json' -d '{"json":true}'
  echo "Server: http://localhost:3000  Account: $TEST_EMAIL / $TEST_PASSWORD  OIDC: Mock IdP (https://$LAN_IP:8443)"
}

trust_sim() {
  xcrun simctl keychain booted add-root-cert "$TLS/ca.pem" && echo "Dev CA trusted in the booted simulator"
}

down() {
  docker rm -f norish-ios-dev-app norish-ios-dev-idp norish-ios-dev-valkey norish-ios-dev-db >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
}

case "${1:-up}" in
  trust-sim) trust_sim ;;
  *) "${1:-up}" ;;
esac
