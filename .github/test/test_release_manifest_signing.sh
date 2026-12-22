#!/usr/bin/env bash
# Tests for signed release-manifest publication.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/.github/scripts/sign_json_ed25519.sh"
PUB="$ROOT/.github/scripts/release-ed25519.pub.pem"
WORKFLOW="$ROOT/.github/workflows/main.yml"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

test -x "$SCRIPT" || { echo "FAIL: signer missing/executable"; exit 1; }
test -s "$PUB" || { echo "FAIL: public trust anchor missing"; exit 1; }
openssl genpkey -algorithm ED25519 -out "$tmp/key.pem" >/dev/null 2>&1
cat > "$tmp/manifest.json" <<'JSON'
{"schema_version":1,"tag":"v1.0","assets":[{"arch":"x86","sha256":"abc"}]}
JSON
bash "$SCRIPT" "$tmp/manifest.json" "$tmp/key.pem" signature > "$tmp/signed.json"
sig=$(jq -r '.signature // empty' "$tmp/signed.json")
[[ "$sig" == ed25519:* ]] || { echo "FAIL: signature missing"; exit 1; }
printf '%s' "$(jq -cS 'del(.signature)' "$tmp/signed.json")" > "$tmp/message"
printf '%s' "${sig#ed25519:}" | openssl enc -base64 -d -A -out "$tmp/sig"
openssl pkey -in "$tmp/key.pem" -pubout -out "$tmp/pub.pem" >/dev/null 2>&1
openssl pkeyutl -verify -pubin -inkey "$tmp/pub.pem" -rawin -in "$tmp/message" -sigfile "$tmp/sig" >/dev/null
# Workflow must sign before checksums and upload, and fail closed on a missing secret.
python3 - "$WORKFLOW" <<'PY'
import sys
s=open(sys.argv[1],encoding='utf-8').read()
for needle in ('name: Sign release manifest (fail closed)', 'secrets.IDLELEO_RELEASE_ED25519_KEY',
               'sign_json_ed25519.sh', 'release-ed25519.pub.pem', 'release-manifest.json > SHA256SUMS'):
    assert needle in s, needle
assert s.index('name: Sign release manifest (fail closed)') < s.index('sha256sum xray-nginx-custom-*.tar.gz release-manifest.json > SHA256SUMS')
assert s.index('sha256sum xray-nginx-custom-*.tar.gz release-manifest.json > SHA256SUMS') < s.index('name: Upload release assets')
assert 'refusing to publish an unsigned manifest' in s
assert s.index('name: Checkout repository') < s.index('name: Sign release manifest (fail closed)')
PY
echo "PASS: release manifest signing contract"
