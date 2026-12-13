// DeployFlow dashboard API — GET /status
// Runs behind API Gateway (HTTP API). Collects REAL data from AWS on each call:
//   CodePipeline -> stage state + executions (with Git commit info)
//   CodeBuild    -> recent builds
//   DynamoDB     -> deployment history (written by every deploy)
//   CloudFront   -> live probe of every environment + request metrics
//   CloudWatch   -> availability/latency metrics from the health-check Lambda

import { CodePipelineClient, GetPipelineStateCommand, ListPipelineExecutionsCommand } from "@aws-sdk/client-codepipeline";
import { CodeBuildClient, ListBuildsForProjectCommand, BatchGetBuildsCommand } from "@aws-sdk/client-codebuild";
import { DynamoDBClient, QueryCommand } from "@aws-sdk/client-dynamodb";
import { CloudWatchClient, GetMetricDataCommand } from "@aws-sdk/client-cloudwatch";

const REGION = process.env.AWS_REGION;
const PIPELINE = process.env.PIPELINE_NAME;
const TABLE = process.env.DEPLOYMENTS_TABLE;
const REPO_URL = process.env.REPO_URL;
const PROJECTS = JSON.parse(process.env.BUILD_PROJECTS || "[]");
const ENVIRONMENTS = JSON.parse(process.env.ENVIRONMENTS || "[]"); // [{env,url,distributionId}]

const cp = new CodePipelineClient({});
const cb = new CodeBuildClient({});
const ddb = new DynamoDBClient({});
const cw = new CloudWatchClient({});
const cwGlobal = new CloudWatchClient({ region: "us-east-1" }); // CloudFront metrics live in us-east-1

const iso = (d) => (d ? new Date(d).toISOString() : null);
const secs = (a, b) => (a && b ? Math.round((new Date(b) - new Date(a)) / 1000) : null);

function parseCommitMessage(summary) {
  if (!summary) return null;
  try {
    const j = JSON.parse(summary); // CodeConnections stores {"ProviderType":"GitHub","CommitMessage":"..."}
    return j.CommitMessage ?? summary;
  } catch {
    return summary;
  }
}

async function pipeline() {
  const [state, execs] = await Promise.all([
    cp.send(new GetPipelineStateCommand({ name: PIPELINE })),
    cp.send(new ListPipelineExecutionsCommand({ pipelineName: PIPELINE, maxResults: 10 })),
  ]);
  const stages = (state.stageStates || []).map((s) => ({
    name: s.stageName,
    status: s.latestExecution?.status ?? null,
    lastChanged: iso(
      (s.actionStates || []).map((a) => a.latestExecution?.lastStatusChange).filter(Boolean).sort().pop()
    ),
    actions: (s.actionStates || []).map((a) => ({
      name: a.actionName,
      status: a.latestExecution?.status ?? null,
      summary: a.latestExecution?.summary ?? a.latestExecution?.errorDetails?.message ?? null,
    })),
  }));
  const executions = (execs.pipelineExecutionSummaries || []).map((e) => {
    const src = e.sourceRevisions?.[0];
    return {
      id: e.pipelineExecutionId,
      status: e.status,
      trigger: e.executionType === "ROLLBACK" ? "AUTOMATED_ROLLBACK" : e.trigger?.triggerType ?? null,
      startTime: iso(e.startTime),
      lastUpdateTime: iso(e.lastUpdateTime),
      durationSec: e.status === "InProgress" ? secs(e.startTime, new Date()) : secs(e.startTime, e.lastUpdateTime),
      commitId: src?.revisionId ?? null,
      commitMessage: parseCommitMessage(src?.revisionSummary),
      commitUrl: src?.revisionUrl ?? null,
    };
  });
  return {
    name: PIPELINE,
    consoleUrl: `https://${REGION}.console.aws.amazon.com/codesuite/codepipeline/pipelines/${PIPELINE}/view?region=${REGION}`,
    stages,
    executions,
  };
}

async function builds() {
  const ids = (
    await Promise.all(
      PROJECTS.map((p) =>
        cb.send(new ListBuildsForProjectCommand({ projectName: p, sortOrder: "DESCENDING" })).then((r) => (r.ids || []).slice(0, 5))
      )
    )
  ).flat();
  if (!ids.length) return [];
  const res = await cb.send(new BatchGetBuildsCommand({ ids }));
  return (res.builds || [])
    .sort((a, b) => new Date(b.startTime) - new Date(a.startTime))
    .slice(0, 10)
    .map((b) => ({
      id: b.id,
      project: b.projectName,
      status: b.buildStatus,
      phase: b.currentPhase ?? null,
      startTime: iso(b.startTime),
      endTime: iso(b.endTime),
      durationSec: secs(b.startTime, b.endTime ?? new Date()),
      commitId: b.resolvedSourceVersion ?? null,
      logsUrl: b.logs?.deepLink ?? null,
    }));
}

async function deployments() {
  const per = await Promise.all(
    ENVIRONMENTS.map((e) =>
      ddb.send(new QueryCommand({
        TableName: TABLE,
        KeyConditionExpression: "env = :e",
        ExpressionAttributeValues: { ":e": { S: e.env } },
        ScanIndexForward: false,
        Limit: 8,
      }))
    )
  );
  return per
    .flatMap((r) => r.Items || [])
    .map((i) => ({
      env: i.env.S,
      deployedAt: i.deployedAt.S,
      releaseId: i.releaseId?.S ?? "",
      commitId: i.commitId?.S ?? "",
      commitMessage: i.commitMessage?.S ?? "",
      status: i.status?.S ?? "",
      type: i.type?.S ?? "deploy",
      durationSec: i.durationSec ? Number(i.durationSec.N) : null,
      buildId: i.buildId?.S ?? null,
    }))
    .sort((a, b) => b.deployedAt.localeCompare(a.deployedAt))
    .slice(0, 12);
}

async function environments() {
  return Promise.all(
    ENVIRONMENTS.map(async (e) => {
      const started = Date.now();
      try {
        const res = await fetch(`${e.url}/env.json?t=${started}`, { signal: AbortSignal.timeout(5000) });
        const latencyMs = Date.now() - started;
        const body = res.ok ? await res.json().catch(() => null) : null;
        return {
          env: e.env, url: e.url, up: res.ok, statusCode: res.status, latencyMs,
          release: body ? { releaseId: body.releaseId, commitId: body.commitId, deployedAt: body.deployedAt } : null,
        };
      } catch {
        return { env: e.env, url: e.url, up: false, statusCode: null, latencyMs: null, release: null };
      }
    })
  );
}

function series(result) {
  const out = (result.Timestamps || []).map((t, i) => ({ t: iso(t), v: result.Values[i] }));
  return out.sort((a, b) => a.t.localeCompare(b.t));
}

async function metrics() {
  const end = new Date();
  const start = new Date(end.getTime() - 24 * 3600 * 1000);
  const custom = ENVIRONMENTS.flatMap((e, i) => [
    { Id: `a${i}`, MetricStat: { Metric: { Namespace: "DeployFlow", MetricName: "Availability", Dimensions: [{ Name: "Environment", Value: e.env }] }, Period: 900, Stat: "Average" } },
    { Id: `l${i}`, MetricStat: { Metric: { Namespace: "DeployFlow", MetricName: "LatencyMs", Dimensions: [{ Name: "Environment", Value: e.env }] }, Period: 900, Stat: "Average" } },
  ]);
  const cf = ENVIRONMENTS.map((e, i) => ({
    Id: `r${i}`,
    MetricStat: { Metric: { Namespace: "AWS/CloudFront", MetricName: "Requests", Dimensions: [{ Name: "DistributionId", Value: e.distributionId }, { Name: "Region", Value: "Global" }] }, Period: 3600, Stat: "Sum" },
  }));
  const [a, b] = await Promise.all([
    cw.send(new GetMetricDataCommand({ StartTime: start, EndTime: end, MetricDataQueries: custom })),
    cwGlobal.send(new GetMetricDataCommand({ StartTime: start, EndTime: end, MetricDataQueries: cf })),
  ]);
  const byId = Object.fromEntries([...(a.MetricDataResults || []), ...(b.MetricDataResults || [])].map((r) => [r.Id, series(r)]));
  const m = { availability: {}, latency: {}, requests: {} };
  ENVIRONMENTS.forEach((e, i) => {
    m.availability[e.env] = byId[`a${i}`] || [];
    m.latency[e.env] = byId[`l${i}`] || [];
    m.requests[e.env] = byId[`r${i}`] || [];
  });
  return m;
}

// Settle each source independently so one failing AWS call doesn't blank the whole dashboard.
async function safe(fn, fallback, errors, name) {
  try {
    return await fn();
  } catch (err) {
    console.error(name, err);
    errors.push(`${name}: ${err.name || err.message}`);
    return fallback;
  }
}

let cache = { at: 0, body: null };

export async function handler() {
  if (cache.body && Date.now() - cache.at < 5000) return respond(cache.body);
  const errors = [];
  const [p, bl, d, env, m] = await Promise.all([
    safe(pipeline, { name: PIPELINE, consoleUrl: "", stages: [], executions: [] }, errors, "pipeline"),
    safe(builds, [], errors, "builds"),
    safe(deployments, [], errors, "deployments"),
    safe(environments, [], errors, "environments"),
    safe(metrics, { availability: {}, latency: {}, requests: {} }, errors, "metrics"),
  ]);
  const body = { generatedAt: new Date().toISOString(), pipeline: p, builds: bl, deployments: d, environments: env, metrics: m, repoUrl: REPO_URL, errors };
  cache = { at: Date.now(), body };
  return respond(body);
}

function respond(body) {
  return { statusCode: 200, headers: { "content-type": "application/json", "cache-control": "no-store" }, body: JSON.stringify(body) };
}
