#!/usr/bin/env bash
# Fails if an app bundle contains the non-functional engine stub instead of
# libtorrent. Checks the main executable and, for Debug builds, the debug dylib
# (Xcode puts app code there when previews are enabled).
# Usage: check-engine.sh <path/to/torrentdown.app>
#
# Note: grep runs directly on the binaries rather than `strings | grep -q`;
# with pipefail, grep -q exiting early makes the pipeline fail on a match.
set -eu
app="$1"
binaries=$(find "$app" -maxdepth 1 -type f \( -name 'torrentdown' -o -name 'torrentdown.debug.dylib' \))
[ -n "$binaries" ] || { echo "::error title=Engine::No app binary found in $app"; exit 1; }

stub=no; real=no
for b in $binaries; do
  if grep -a -q -F 'This build does not include libtorrent' "$b"; then stub=yes; fi
  if grep -a -q -F ' libtorrent/' "$b"; then real=yes; fi
done

where="$(basename "$(dirname "$app")")/$(basename "$app")"
if [ "$stub" = yes ] || [ "$real" = no ]; then
  echo "::error title=Engine::$where: stub engine present=$stub, libtorrent bridge present=$real"
  exit 1
fi
echo "::notice title=Engine::$where contains the libtorrent engine (stub absent)"
