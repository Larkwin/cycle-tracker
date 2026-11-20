#!/usr/bin/env bash
# DynamoDB Local for the service tests. Needs a JDK 21.
#
#   scripts/ddb-local.sh install   download into .dynamodb-local/ (gitignored) and check its SHA-256
#   scripts/ddb-local.sh start     run it in memory on port ${PORT:-8000}
#
# `npm test` starts and stops its own copy, so `start` is only for poking at it by hand.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$HERE/.dynamodb-local"
URL="https://d1ni2b6xgvw0s0.cloudfront.net/v2.x/dynamodb_local_latest.tar.gz"

java_bin() {
  if [[ -n "${JAVA_HOME:-}" ]]; then echo "$JAVA_HOME/bin/java"
  elif [[ -x /usr/libexec/java_home ]]; then echo "$(/usr/libexec/java_home -v 21)/bin/java"
  else command -v java
  fi
}

case "${1:-}" in
  install)
    mkdir -p "$DIR"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL -o "$tmp/dynamodb_local.tar.gz" "$URL"
    expected="$(curl -fsSL "$URL.sha256" | awk '{print $1}')"
    actual="$(shasum -a 256 "$tmp/dynamodb_local.tar.gz" | awk '{print $1}')"
    if [[ -z "$expected" || "$expected" != "$actual" ]]; then
      echo "SHA-256 mismatch: expected '$expected', got '$actual'" >&2
      exit 1
    fi
    rm -rf "${DIR:?}"/*
    tar -xzf "$tmp/dynamodb_local.tar.gz" -C "$DIR"
    echo "DynamoDB Local installed in $DIR (sha256 $actual)"
    ;;
  start)
    exec "$(java_bin)" -Djava.library.path="$DIR/DynamoDBLocal_lib" -jar "$DIR/DynamoDBLocal.jar" \
      -inMemory -disableTelemetry -port "${PORT:-8000}"
    ;;
  *)
    echo "usage: $0 install|start" >&2
    exit 2
    ;;
esac
