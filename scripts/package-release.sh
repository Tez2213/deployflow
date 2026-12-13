#!/usr/bin/env bash
# Packages the build output into dist/ (the CodePipeline artifact):
#   dist/site/          static website (next build output)
#   dist/release.json   release metadata (commit, message, build id)
#   dist/chaos.json     fault-injection switch used to demo automated rollback
#   dist/deploy.sh      the deploy script used by later stages
set -euo pipefail

rm -rf dist && mkdir -p dist
cp -R app/out dist/site
cp scripts/deploy.sh dist/deploy.sh
cp chaos.json dist/chaos.json 2>/dev/null || echo '{"failHealthCheckIn":[]}' > dist/chaos.json

COMMIT_ID="${COMMIT_ID:-${CODEBUILD_RESOLVED_SOURCE_VERSION:-unknown}}"
COMMIT_MESSAGE=""
if [ -n "${PIPELINE_EXECUTION_ID:-}" ]; then
  # The commit message is read from the CodePipeline execution (real Git data from GitHub).
  SUMMARY=$(aws codepipeline get-pipeline-execution \
    --pipeline-name "$PIPELINE_NAME" --pipeline-execution-id "$PIPELINE_EXECUTION_ID" \
    --query 'pipelineExecution.artifactRevisions[0].revisionSummary' --output text || true)
  COMMIT_MESSAGE=$(node -e 'try{const s=process.argv[1];console.log(JSON.parse(s).CommitMessage||s)}catch{console.log(process.argv[1]||"")}' "$SUMMARY")
fi

RELEASE_ID="r-$(date -u +%Y%m%d-%H%M)-${COMMIT_ID:0:7}"

node -e '
const [releaseId, commitId, commitMessage, buildId, executionId] = process.argv.slice(1);
const r = { releaseId, commitId, commitMessage: commitMessage.split("\n")[0], buildId, executionId, builtAt: new Date().toISOString() };
require("fs").writeFileSync("dist/release.json", JSON.stringify(r, null, 2));
console.log(r);
' "$RELEASE_ID" "$COMMIT_ID" "$COMMIT_MESSAGE" "${CODEBUILD_BUILD_ID:-local}" "${PIPELINE_EXECUTION_ID:-local}"
