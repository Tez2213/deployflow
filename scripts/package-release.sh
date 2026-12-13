#!/usr/bin/env bash
# Packages the build output into dist/ — one immutable release:
#   dist/site/          static website (next build output)
#   dist/release.json   release metadata (id, commit, message, run)
#   dist/chaos.json     fault-injection switch used to demo automated rollback
# Env: RELEASE_ID, COMMIT_ID, COMMIT_MESSAGE, RUN_ID, RUN_URL (set by the GitHub Actions workflow)
set -euo pipefail

rm -rf dist && mkdir -p dist
cp -R app/out dist/site
cp chaos.json dist/chaos.json 2>/dev/null || echo '{"failHealthCheckIn":[]}' > dist/chaos.json

node -e '
const e = process.env;
const r = {
  releaseId: e.RELEASE_ID,
  commitId: e.COMMIT_ID,
  commitMessage: (e.COMMIT_MESSAGE || "").split("\n")[0],
  buildId: e.RUN_ID || "local",
  runUrl: e.RUN_URL || "",
  builtAt: new Date().toISOString(),
};
require("fs").writeFileSync("dist/release.json", JSON.stringify(r, null, 2));
console.log(r);
'
