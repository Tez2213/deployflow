#!/usr/bin/env bash
# DeployFlow deploy script — runs inside a GitHub Actions job for ONE environment.
#
#   scripts/deploy.sh deploy   <env> <releaseId>    normal deploy (auto-rollback if unhealthy)
#   scripts/deploy.sh rollback <env> [releaseId]    manual rollback (default: previous good release)
#
# Env vars: BUCKET, SITE_URL, API_URL, DEPLOYMENTS_TABLE, RELEASES_BUCKET, SNS_TOPIC_ARN,
#           DISTRIBUTION_ID (only when CloudFront is enabled), RUN_URL
set -euo pipefail

MODE="${1:?mode}"; ENV_NAME="${2:?env}"; TARGET="${3:-}"
WORK="$(mktemp -d)"

log()    { echo "==> $*"; }
notify() { # $1 subject, $2 message
  [ -n "${SNS_TOPIC_ARN:-}" ] && aws sns publish --topic-arn "$SNS_TOPIC_ARN" --subject "$1" --message "$2" >/dev/null || true
}

fetch_release() { # download an immutable release from the releases bucket
  rm -rf "$WORK/$1" && mkdir -p "$WORK/$1"
  aws s3 sync "s3://$RELEASES_BUCKET/releases/$1/" "$WORK/$1/" --only-show-errors
  [ -f "$WORK/$1/release.json" ] || { echo "release $1 not found in s3://$RELEASES_BUCKET"; return 1; }
}

previous_good_release() { # newest SUCCEEDED release of this env that is not $1
  aws dynamodb query --table-name "$DEPLOYMENTS_TABLE" \
    --key-condition-expression "env = :e" \
    --filter-expression "#s = :ok AND releaseId <> :cur" \
    --expression-attribute-names '{"#s":"status"}' \
    --expression-attribute-values "{\":e\":{\"S\":\"$ENV_NAME\"},\":ok\":{\"S\":\"SUCCEEDED\"},\":cur\":{\"S\":\"$1\"}}" \
    --no-scan-index-forward --query 'Items[0].releaseId.S' --output text
}

record() { # $1 release dir, $2 status, $3 type, $4 seconds, $5 deployedAt
  aws dynamodb put-item --table-name "$DEPLOYMENTS_TABLE" --item "$(node -e '
    const [dir, env, status, type, dur, at, run] = process.argv.slice(1);
    const r = require(dir + "/release.json");
    console.log(JSON.stringify({ env:{S:env}, deployedAt:{S:at}, releaseId:{S:r.releaseId}, commitId:{S:r.commitId},
      commitMessage:{S:r.commitMessage||"-"}, status:{S:status}, type:{S:type}, durationSec:{N:dur}, buildId:{S:run||"-"} }));
  ' "$1" "$ENV_NAME" "$2" "$3" "$4" "$5" "${RUN_URL:-}")"
}

# Publish one release directory to the environment and verify it. Returns 0 if healthy.
publish() { # $1 release dir, $2 type (deploy|rollback)
  local dir="$1" type="$2" start at rel
  start=$(date +%s); at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  rel=$(node -p "require('$dir/release.json').releaseId")
  log "$type of $rel to $ENV_NAME ($SITE_URL)"

  # 1. Runtime config: the build is identical in every environment, only env.json differs
  node -e '
    const [dir, environment, deployedAt, apiUrl] = process.argv.slice(1);
    const r = require(dir + "/release.json");
    require("fs").writeFileSync(dir + "/site/env.json", JSON.stringify({ environment, releaseId: r.releaseId,
      commitId: r.commitId, commitMessage: r.commitMessage, buildId: r.buildId, deployedAt, apiUrl }, null, 2));
  ' "$dir" "$ENV_NAME" "$at" "$API_URL"

  # 2. Upload: hashed assets cached for a year, HTML/JSON/TXT always revalidated
  aws s3 sync "$dir/site/" "s3://$BUCKET" --delete --only-show-errors \
    --exclude "*.html" --exclude "*.json" --exclude "*.txt" \
    --cache-control "public,max-age=31536000,immutable"
  aws s3 sync "$dir/site/" "s3://$BUCKET" --delete --only-show-errors \
    --exclude "*" --include "*.html" --include "*.json" --include "*.txt" \
    --cache-control "no-cache"

  # 3. CDN cache invalidation (only when CloudFront is enabled)
  if [ -n "${DISTRIBUTION_ID:-}" ]; then
    local inv
    inv=$(aws cloudfront create-invalidation --distribution-id "$DISTRIBUTION_ID" --paths "/*" --query Invalidation.Id --output text)
    aws cloudfront wait invalidation-completed --distribution-id "$DISTRIBUTION_ID" --id "$inv"
    log "CloudFront invalidation $inv completed"
  fi

  # 4. Health check: the live site must serve THIS release and key pages must return 200
  local healthy=false live home dash
  for i in 1 2 3 4 5 6 7 8; do
    live=$(curl -fsS "$SITE_URL/env.json?nocache=$(date +%s%N)" | node -p 'JSON.parse(require("fs").readFileSync(0)).releaseId' 2>/dev/null || echo none)
    home=$(curl -s -o /dev/null -w '%{http_code}' "$SITE_URL/")
    dash=$(curl -s -o /dev/null -w '%{http_code}' "$SITE_URL/dashboard/")
    echo "    health check $i: live=$live home=$home dashboard=$dash"
    if [ "$live" = "$rel" ] && [ "$home" = 200 ] && [ "$dash" = 200 ]; then healthy=true; break; fi
    sleep 5
  done

  # Fault injection for the rollback demo (only for fresh deploys, never for rollbacks)
  if [ "$type" = deploy ] && [ "$(node -p "(require('$dir/chaos.json').failHealthCheckIn||[]).includes('$ENV_NAME')")" = true ]; then
    echo "!!! chaos.json: simulating a failed health check in $ENV_NAME"
    healthy=false
  fi

  if [ "$healthy" = true ]; then
    record "$dir" SUCCEEDED "$type" $(( $(date +%s) - start )) "$at"; return 0
  else
    record "$dir" FAILED "$type" $(( $(date +%s) - start )) "$at"; return 1
  fi
}

ROLLED_TO=""
rollback_to_previous() { # $1 = release that should NOT be used; sets ROLLED_TO
  local prev
  prev=$(previous_good_release "$1")
  if [ -z "$prev" ] || [ "$prev" = None ]; then
    echo "!!! no earlier good release for $ENV_NAME — nothing to roll back to"; return 1
  fi
  fetch_release "$prev" || return 1
  publish "$WORK/$prev" rollback || return 1
  ROLLED_TO="$prev"
}

case "$MODE" in
  deploy)
    fetch_release "$TARGET"
    if publish "$WORK/$TARGET" deploy; then
      log "$ENV_NAME is healthy with $TARGET"
      [ "$ENV_NAME" = prod ] && notify "[DeployFlow] $TARGET released to PROD" "Production now serves $TARGET. $SITE_URL  Run: ${RUN_URL:-}"
      exit 0
    fi
    echo "!!! $ENV_NAME FAILED the health check — automatic rollback"
    rollback_to_previous "$TARGET" || true
    PREV="$ROLLED_TO"
    notify "[DeployFlow] $ENV_NAME deploy FAILED - rolled back" \
      "Release $TARGET failed its health check in $ENV_NAME. Automatically rolled back to ${PREV:-<none>}. Run: ${RUN_URL:-}"
    exit 1
    ;;
  rollback)
    CURRENT=$(curl -fsS "$SITE_URL/env.json?nocache=$(date +%s)" | node -p 'JSON.parse(require("fs").readFileSync(0)).releaseId' 2>/dev/null || echo none)
    if [ -n "$TARGET" ]; then
      fetch_release "$TARGET" && publish "$WORK/$TARGET" rollback && PREV="$TARGET"
    else
      rollback_to_previous "$CURRENT"
      PREV="$ROLLED_TO"
    fi
    notify "[DeployFlow] $ENV_NAME manually rolled back" "$ENV_NAME rolled back from $CURRENT to $PREV. Run: ${RUN_URL:-}"
    log "$ENV_NAME now serves $PREV"
    ;;
  *) echo "unknown mode $MODE"; exit 2 ;;
esac
