#!/usr/bin/env bash
# Polls the public GitHub API until all check runs for a commit complete, then
# prints conclusions and annotations. Usage: wait-for-ci.sh <sha> [interval]
sha="$1"; interval="${2:-180}"
api="https://api.github.com/repos/Chayce22315/torrentdown"
while true; do
  json=$(curl -s "$api/commits/$sha/check-runs")
  pending=$(echo "$json" | python -I -c "import json,sys; d=json.load(sys.stdin); r=d.get('check_runs',[]); print(sum(1 for c in r if c['status']!='completed') if r else 1)")
  if [ "$pending" = "0" ]; then break; fi
  sleep "$interval"
done
echo "$json" | python -I -c "
import json,sys
for c in json.load(sys.stdin)['check_runs']: print(c['id'], c['name'], c['conclusion'], c['output']['annotations_count'])"
for id in $(echo "$json" | python -I -c "import json,sys; print(' '.join(str(c['id']) for c in json.load(sys.stdin)['check_runs'] if c['output']['annotations_count']>0))"); do
  echo "=== annotations for $id"
  curl -s "$api/check-runs/$id/annotations?per_page=50" | python -I -c "
import json,sys
for a in json.load(sys.stdin):
    if 'Node.js' in a['message'] or 'capacity' in a['message']: continue
    print('---', a.get('path'), a.get('start_line'), a.get('title')); print(a['message'][:6000])"
done
