#!/usr/bin/env bash
# Fetch from ESPN, build the site and publish it to the gh-pages branch (which GitHub Pages serves).
# Refreshes are started on time by cron-job.org (see README), so each run refreshes once.
#   HOURS   manual runs only: keep refreshing at the top of every hour for this many hours (0 = once)
#   SOURCE  "button" for the site's Refresh now button: no ice emails (they go out at the next scheduled
#           run, which still sees them as unsent) and no hourly repeat. Anything else: as before.
set -uo pipefail

SOURCE=${SOURCE:-schedule}
[ "$SOURCE" = button ] && HOURS=0
STOP=$(( $(date +%s) + ${HOURS:-0} * 3600 ))
echo "Refresh started by: $SOURCE"

npm ci --silent --no-audit --no-fund

publish() {
  # Injury status by week: ESPN only gives it as of now, so the build keeps a saved copy on gh-pages (see build.mjs).
  if git fetch -q origin gh-pages 2>/dev/null && git show origin/gh-pages:injury-status.json > /tmp/injury-status.json 2>/dev/null; then
    mkdir -p data && cp /tmp/injury-status.json data/injury-status.json
  fi
  if ! node fetch.mjs || ! node build.mjs; then
    echo "::warning::Refresh failed at $(date -u +%H:%M) UTC"
    return 1
  fi
  # Ice emails: carry forward the list of ices already emailed (kept on gh-pages), then send new ones.
  # The carried-forward copy is published even if sending fails, so nothing is emailed twice.
  if git fetch -q origin gh-pages 2>/dev/null && git show origin/gh-pages:notified.json > /tmp/notified.json 2>/dev/null; then :; else echo '[]' > /tmp/notified.json; fi
  cp /tmp/notified.json site/notified.json
  if [ "$SOURCE" = button ]; then
    echo "Started by the Refresh now button: no ice emails this run"
  else
    node notify.mjs --state /tmp/notified.json || echo "::warning::Some ice emails failed; they will be retried next refresh"
  fi
  rm -rf /tmp/pub && cp -r site /tmp/pub
  (
    cd /tmp/pub &&
    git init -q -b gh-pages &&
    git add -A &&
    git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
      commit -q -m "Refresh $(date -u +%Y-%m-%dT%H:%MZ)" &&
    git push -q -f "https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" gh-pages
  ) && echo "Published at $(date -u +%H:%M:%S) UTC"
  publish_public
}

# The public copy ("Fantasy Football": pun team names, first names, no emails) goes to the gh-pages
# branch of billywall732/fantasy-football. Its own build and push; a failure here never holds up the
# league's site or its ice emails above.
publish_public() {
  if [ -z "${PUBLIC_DEPLOY_KEY:-}" ]; then echo "No PUBLIC_DEPLOY_KEY: skipping the public copy"; return 0; fi
  if ! PUBLIC=1 node build.mjs; then echo "::warning::Public copy failed to build"; return 1; fi
  local key=/tmp/public_deploy_key
  printf '%s\n' "$PUBLIC_DEPLOY_KEY" > "$key" && chmod 600 "$key"
  rm -rf /tmp/pub-public && cp -r site-public /tmp/pub-public
  (
    cd /tmp/pub-public &&
    git init -q -b gh-pages &&
    git add -A &&
    git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
      commit -q -m "Refresh $(date -u +%Y-%m-%dT%H:%MZ)" &&
    GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new" \
      git push -q -f git@github.com:billywall732/fantasy-football.git gh-pages
  ) && echo "Published the public copy at $(date -u +%H:%M:%S) UTC" || echo "::warning::Public copy failed to publish"
  rm -f "$key"
}

publish
while :; do
  NOW=$(date +%s)
  NEXT=$(( (NOW / 3600 + 1) * 3600 ))
  [ "$NEXT" -gt "$STOP" ] && break
  echo "Next refresh at $(date -u -d "@$NEXT" +%H:%M) UTC"
  sleep $(( NEXT - NOW ))
  publish
done
