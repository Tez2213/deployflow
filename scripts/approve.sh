#!/usr/bin/env bash
# Approve (or reject) the pending production release from the terminal.
# Usage:  ./scripts/approve.sh            -> approve
#         ./scripts/approve.sh reject     -> reject
set -euo pipefail
PIPELINE="${PIPELINE:-deployflow-pipeline}"
DECISION=$([ "${1:-approve}" = "reject" ] && echo Rejected || echo Approved)

TOKEN=$(aws codepipeline get-pipeline-state --name "$PIPELINE" \
  --query "stageStates[?stageName=='Approve-Production'].actionStates[0].latestExecution.token" --output text)
if [ "$TOKEN" = "None" ] || [ -z "$TOKEN" ]; then echo "Nothing is waiting for approval."; exit 1; fi

aws codepipeline put-approval-result --pipeline-name "$PIPELINE" --stage-name Approve-Production \
  --action-name ManualApproval --token "$TOKEN" \
  --result "summary=$DECISION from CLI by $(whoami),status=$DECISION"
echo "$DECISION."
