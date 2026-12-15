#!/usr/bin/env bash
# Turns compiler/linker/CMake errors in a build log into GitHub annotations so
# failures are readable from the check-run summary without downloading logs.
# Usage: annotate-errors.sh <logfile> <title>
set -uo pipefail
log="$1"
title="${2:-Build errors}"
[ -f "$log" ] || exit 0

errors=$(grep -E '(: error: |: fatal error: |^error: |CMake Error|ld: |Undefined symbols|clang: error|xcodebuild: error|\*\* (BUILD|TEST|ARCHIVE) FAILED|Test Case .* failed|XCTAssert.*failed|: failed - )' "$log" \
  | sed -E "s#${GITHUB_WORKSPACE:-/nonexistent}/##g" \
  | awk '!seen[$0]++' | head -n 60)

[ -n "$errors" ] || exit 0

# Individual annotations (GitHub shows at most 10 per step).
echo "$errors" | head -n 10 | while IFS= read -r line; do
  if [[ "$line" =~ ^([^:]+\.(swift|mm|m|h|hpp|cpp)):([0-9]+):([0-9]+):\ (fatal\ )?error:\ (.*)$ ]]; then
    echo "::error file=${BASH_REMATCH[1]},line=${BASH_REMATCH[3]},col=${BASH_REMATCH[4]}::${BASH_REMATCH[6]}"
  else
    echo "::error title=${title}::${line}"
  fi
done

# One combined annotation with everything (newlines encoded as %0A).
combined=$(echo "$errors" | sed -e 's/%/%25/g' | awk 'BEGIN{ORS="%0A"} {print}')
echo "::error title=${title} (summary)::${combined}"
