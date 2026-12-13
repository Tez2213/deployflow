#!/usr/bin/env bash
# DeployFlow deploy script — runs inside CodeBuild for ONE environment.
# Env vars (set per CodeBuild project by Terraform):
#   ENV_NAME, BUCKET, DISTRIBUTION_ID, SITE_URL, API_URL, DEPLOYMENTS_TABLE, PIPELINE_NAME
# Env vars (set per pipeline action): PIPELINE_EXECUTION_ID
#
# Steps: write env.json -> sync to S3 with cache headers -> invalidate CloudFront
#        -> health check -> record result in DynamoDB -> fail stage if unhealthy (=> rollback)
set -euo pipefail

START=$(date +%s)
RELEASE_ID=$(node -p 'require("./release.json").releaseId')
COMMIT_ID=$(node -p 'require("./release.json").commitId')
COMMIT_MESSAGE=$(node -p 'require("./release.json").commitMessage')
DEPLOYED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# Is this run a normal deploy or an automatic rollback started by CodePipeline?
TYPE=deploy
if [ -n "${PIPELINE_EXECUTION_ID:-}" ]; then
  EXEC_TYPE=$(aws codepipeline get-pipeline-execution --pipeline-name "$PIPELINE_NAME" \
    --pipeline-execution-id "$PIPELINE_EXECUTION_ID" --query 'pipelineExecution.executionType' --output text 2>/dev/null || echo STANDARD)
  [ "$EXEC_TYPE" = "ROLLBACK" ] && TYPE=rollback
fi
echo "==> $TYPE of $RELEASE_ID ($COMMIT_ID) to $ENV_NAME"

record() { # $1 = SUCCEEDED | FAILED
  aws dynamodb put-item --table-name "$DEPLOYMENTS_TABLE" --item "$(node -e '
    const [env, at, rel, sha, msg, status, type, dur, build] = process.argv.slice(1);
    console.log(JSON.stringify({ env:{S:env}, deployedAt:{S:at}, releaseId:{S:rel}, commitId:{S:sha}, commitMessage:{S:msg||"-"},
      status:{S:status}, type:{S:type}, durationSec:{N:dur}, buildId:{S:build} }));
  ' "$ENV_NAME" "$DEPLOYED_AT" "$RELEASE_ID" "$COMMIT_ID" "$COMMIT_MESSAGE" "$1" "$TYPE" "$(( $(date +%s) - START ))" "${CODEBUILD_BUILD_ID:-local}")"
}

# 1. Runtime config for this environment (the build itself is identical for all environments)
node -e '
const [environment, releaseId, commitId, commitMessage, buildId, deployedAt, apiUrl] = process.argv.slice(1);
require("fs").writeFileSync("site/env.json", JSON.stringify({ environment, releaseId, commitId, commitMessage, buildId, deployedAt, apiUrl }, null, 2));
' "$ENV_NAME" "$RELEASE_ID" "$COMMIT_ID" "$COMMIT_MESSAGE" "${CODEBUILD_BUILD_ID:-local}" "$DEPLOYED_AT" "$API_URL"

# 2. Upload. Hashed assets are cached for a year; HTML/JSON/TXT must always be revalidated.
echo "==> Syncing to s3://$BUCKET"
aws s3 sync site/ "s3://$BUCKET" --delete --only-show-errors \
  --exclude "*.html" --exclude "*.json" --exclude "*.txt" \
  --cache-control "public,max-age=31536000,immutable"
aws s3 sync site/ "s3://$BUCKET" --delete --only-show-errors \
  --exclude "*" --include "*.html" --include "*.json" --include "*.txt" \
  --cache-control "no-cache"

# 3. Invalidate CloudFront so the edge locations fetch the new version
echo "==> Invalidating CloudFront $DISTRIBUTION_ID"
INV_ID=$(aws cloudfront create-invalidation --distribution-id "$DISTRIBUTION_ID" --paths "/*" --query 'Invalidation.Id' --output text)
aws cloudfront wait invalidation-completed --distribution-id "$DISTRIBUTION_ID" --id "$INV_ID"
echo "    invalidation $INV_ID completed"

# 4. Health check: the live site must serve THIS release, and key pages must return 200
FAULT=$(node -p "(require('./chaos.json').failHealthCheckIn||[]).includes('$ENV_NAME')")
healthy=false
for i in $(seq 1 10); do
  LIVE=$(curl -fsS "$SITE_URL/env.json?nocache=$(date +%s)" | node -p 'JSON.parse(require("fs").readFileSync(0)).releaseId' 2>/dev/null || echo none)
  HOME_CODE=$(curl -s -o /dev/null -w '%{http_code}' "$SITE_URL/")
  DASH_CODE=$(curl -s -o /dev/null -w '%{http_code}' "$SITE_URL/dashboard/")
  echo "    attempt $i: live=$LIVE home=$HOME_CODE dashboard=$DASH_CODE"
  if [ "$LIVE" = "$RELEASE_ID" ] && [ "$HOME_CODE" = 200 ] && [ "$DASH_CODE" = 200 ]; then healthy=true; break; fi
  sleep 6
done

if [ "$FAULT" = "true" ] && [ "$TYPE" = "deploy" ]; then
  echo "!!! chaos.json requested a simulated health-check failure for $ENV_NAME"
  healthy=false
fi

if [ "$healthy" != "true" ]; then
  record FAILED
  echo "!!! Health check FAILED for $ENV_NAME — failing the stage so CodePipeline rolls back to the last good release"
  exit 1
fi

record SUCCEEDED
echo "==> $ENV_NAME is healthy at $SITE_URL ($RELEASE_ID)"
