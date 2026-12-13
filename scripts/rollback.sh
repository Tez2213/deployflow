#!/usr/bin/env bash
# Manual rollback of ONE environment to the previous successful release.
# Usage:  ./scripts/rollback.sh prod      (dev | staging | prod)
# Uses CodePipeline's native stage rollback: the stage is re-run with the artifact of an
# earlier successful execution — nothing is rebuilt.
set -euo pipefail
ENV="${1:?usage: rollback.sh dev|staging|prod}"
PIPELINE="${PIPELINE:-deployflow-pipeline}"
case "$ENV" in dev) STAGE=Deploy-Dev ;; staging) STAGE=Deploy-Staging ;; prod) STAGE=Deploy-Prod ;; *) echo "unknown env"; exit 1 ;; esac

# Successful runs of this stage's action, newest first -> [0] is live, [1] is the previous release
IDS=$(aws codepipeline list-action-executions --pipeline-name "$PIPELINE" \
  --query "actionExecutionDetails[?actionName=='$STAGE' && status=='Succeeded'].pipelineExecutionId" --output text)
TARGET=$(echo "$IDS" | tr '\t' '\n' | awk '!seen[$0]++' | sed -n 2p)
[ -z "$TARGET" ] && { echo "No earlier successful release of $STAGE to roll back to."; exit 1; }

echo "Rolling back $STAGE to pipeline execution $TARGET ..."
aws codepipeline rollback-stage --pipeline-name "$PIPELINE" --stage-name "$STAGE" --target-pipeline-execution-id "$TARGET"
