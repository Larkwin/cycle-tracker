#!/usr/bin/env bash
# Download GRDB at a fixed tag and apply the GRDB+SQLCipher Package.swift patch.
#
# Usage: scripts/fetch-grdb-sqlcipher.sh [destination]
# Default destination: Vendor/GRDB.swift next to this spike's Package.swift.
#
# The result is a trimmed source tree with no .git folder (Package.swift,
# LICENSE, GRDB/, Sources/), so it can be committed as a local package.
# SwiftPM does not load the test targets of a dependency, so the missing
# Tests/ folder is not an error.
set -euo pipefail

GRDB_VERSION="7.12.0"
SPIKE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PATCH="$SPIKE_DIR/grdb-sqlcipher.patch"
DEST="${1:-$SPIKE_DIR/Vendor/GRDB.swift}"

if [ -e "$DEST" ]; then
  if patch -p1 -R --dry-run -s -f -d "$DEST" < "$PATCH" > /dev/null 2>&1; then
    echo "GRDB $GRDB_VERSION with the SQLCipher patch is already at $DEST"
    exit 0
  fi
  echo "error: $DEST exists but does not have the SQLCipher patch applied" >&2
  exit 1
fi

TOP="GRDB.swift-$GRDB_VERSION"
mkdir -p "$DEST"
curl -fsSL "https://codeload.github.com/groue/GRDB.swift/tar.gz/refs/tags/v$GRDB_VERSION" \
  | tar -xz -C "$DEST" --strip-components=1 \
      "$TOP/Package.swift" "$TOP/LICENSE" "$TOP/GRDB" "$TOP/Sources"
patch -p1 -s -d "$DEST" < "$PATCH"
echo "GRDB $GRDB_VERSION written to $DEST with the SQLCipher patch applied"
