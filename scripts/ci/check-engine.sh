#!/usr/bin/env bash
# Fails if an app bundle contains the non-functional engine stub instead of
# libtorrent. Checks the main executable and, for Debug builds, the debug dylib
# (Xcode puts app code there when previews are enabled).
# Usage: check-engine.sh <path/to/torrentdown.app>
set -euo pipefail
app="$1"
binaries=$(find "$app" -maxdepth 1 -type f \( -name 'torrentdown' -o -name 'torrentdown.debug.dylib' \))
[ -n "$binaries" ] || { echo "::error title=Engine::No app binary found in $app"; exit 1; }

stub=0; real=0
for b in $binaries; do
  if strings -a "$b" | grep -q 'This build does not include libtorrent'; then stub=1; fi
  if strings -a "$b" | grep -q ' libtorrent/'; then real=1; fi
done

if [ "$stub" = 1 ] || [ "$real" = 0 ]; then
  echo "::error title=Engine::$(basename "$(dirname "$app")")/$(basename "$app") contains the engine stub, not libtorrent"
  exit 1
fi
echo "libtorrent engine is compiled into $app"
