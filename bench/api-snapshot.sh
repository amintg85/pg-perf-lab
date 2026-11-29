#!/usr/bin/env bash
# Saves the API's responses for a fixed set of requests, so you can prove an optimization
# didn't change what clients receive.
#
#   ./bench/api-snapshot.sh before      # run BEFORE optimizing
#   ./bench/api-snapshot.sh after       # run AFTER optimizing
#   diff -r results/api-before results/api-after && echo "API responses identical"

set -euo pipefail
NAME="${1:?usage: api-snapshot.sh <name>}"
BASE="${BASE_URL:-http://localhost:8081}"
OUT="results/api-$NAME"
mkdir -p "$OUT"

requests=(
  "by-id-1|/api/customers/1"
  "by-id-424242|/api/customers/424242"
  "by-id-missing|/api/customers/99999999"
  "by-email|/api/customers/by-email?email=user424242@example.com"
  "by-email-missing|/api/customers/by-email?email=nobody@example.com"
  "search-berlin-p0|/api/customers/search?city=Berlin&status=ACTIVE&page=0&size=20"
  "search-berlin-p50|/api/customers/search?city=Berlin&status=ACTIVE&page=50&size=20"
  "search-oslo-banned|/api/customers/search?city=Oslo&status=BANNED&page=0&size=50"
  "feed-berlin-first|/api/customers/feed?city=Berlin&status=ACTIVE&size=20"
  "stats-active|/api/customers/stats/by-country?status=ACTIVE"
)

for entry in "${requests[@]}"; do
  name="${entry%%|*}"
  path="${entry#*|}"
  # Save status code + pretty-printed, key-sorted JSON so the diff is readable
  code=$(curl -s -o "$OUT/$name.raw" -w '%{http_code}' "$BASE$path")
  { echo "HTTP $code"; jq -S . "$OUT/$name.raw" 2>/dev/null || cat "$OUT/$name.raw"; } > "$OUT/$name.json"
  rm -f "$OUT/$name.raw"
  echo "$code  $name"
done
echo "saved to $OUT/"
