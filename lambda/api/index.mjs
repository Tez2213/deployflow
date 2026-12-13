// DeployFlow dashboard API — GET /status
// Runs behind API Gateway (HTTP API). Collects REAL data on each call:
//   GitHub Actions API -> workflow runs (commits) + jobs of the latest run (pipeline stages)
//   DynamoDB           -> build history and deployment history (written by the workflow)
//   Live HTTP probe    -> availability, latency and live release of every environment
//   CloudWatch         -> 24h availability/latency metrics from the health-check Lambda

import { DynamoDBClient, QueryCommand } from "@aws-sdk/client-dynamodb";
import { CloudWatchClient, GetMetricDataCommand } from "@aws-sdk/client-cloudwatch";

const REPO = process.env.GITHUB_REPO; // owner/name
const WORKFLOW = process.env.WORKFLOW_FILE || "deploy.yml";
const TABLE = process.env.DEPLOYMENTS_TABLE;
const ENVIRONMENTS = JSON.parse(process.env.ENVIRONMENTS || "[]"); // [{env,url,distributionId}]

const ddb = new DynamoDBClient({});
const cw = new CloudWatchClient({});
const cwGlobal = new CloudWatchClient({ region: "us-east-1" }); // CloudFront metrics live in us-east-1

const iso = (d) => (d ? new Date(d).toISOString() : null);
const secs = (a, b) => (a && b ? Math.round((new Date(b) - new Date(a)) / 1000) : null);

// ---------- GitHub (public REST API, ETag-cached: 304 responses do not count against the rate limit) ----------
const etags = new Map();
async function gh(path) {
  const url = `https://api.github.com/repos/${REPO}${path}`;
  const cached = etags.get(url);
  const res = await fetch(url, {
    headers: {
      accept: "application/vnd.github+json",
      "user-agent": "deployflow-dashboard",
      "x-github-api-version": "2022-11-28",
      ...(cached ? { "if-none-match": cached.etag } : {}),
    },
    signal: AbortSignal.timeout(6000),
  });
  if (res.status === 304 && cached) return cached.body;
  if (!res.ok) throw new Error(`GitHub ${res.status}`);
  const body = await res.json();
  if (res.headers.get("etag")) etags.set(url, { etag: res.headers.get("etag"), body });
  return body;
}

// GitHub status + conclusion -> one status word used by the UI
function ghStatus(status, conclusion) {
  if (status === "completed") {
    return { success: "SUCCEEDED", failure: "FAILED", cancelled: "CANCELLED", skipped: "SKIPPED", timed_out: "TIMED_OUT" }[conclusion] ?? (conclusion || "").toUpperCase();
  }
  if (status === "waiting") return "WAITING_APPROVAL";
  if (status === "queued" || status === "pending" || status === "requested") return "QUEUED";
  return "IN_PROGRESS";
}

const STAGES = [
  { name: "Build & Test", match: "Build & Test" },
  { name: "Deploy dev", match: "Deploy dev" },
  { name: "Deploy staging", match: "Deploy staging" },
  { name: "Approve + Deploy prod", match: "Deploy prod" },
];
const HIDDEN_STEPS = /^(Set up job|Complete job|Post |Run actions\/checkout|Checkout)/;

async function pipeline() {
  const runs = await gh(`/actions/workflows/${WORKFLOW}/runs?per_page=10&branch=main`);
  const list = runs.workflow_runs || [];
  const executions = list.map((r) => {
    const status = ghStatus(r.status, r.conclusion);
    const end = r.status === "completed" ? r.updated_at : new Date().toISOString();
    return {
      id: String(r.id),
      status,
      trigger: r.event === "workflow_dispatch" ? "MANUAL" : r.event?.toUpperCase() ?? null,
      startTime: iso(r.run_started_at || r.created_at),
      lastUpdateTime: iso(r.updated_at),
      durationSec: secs(r.run_started_at || r.created_at, end),
      commitId: r.head_sha,
      commitMessage: (r.head_commit?.message || r.display_title || "").split("\n")[0],
      commitUrl: `https://github.com/${REPO}/commit/${r.head_sha}`,
      runUrl: r.html_url,
      runNumber: r.run_number,
    };
  });

  let stages = STAGES.map((s) => ({ name: s.name, status: null, lastChanged: null, actions: [] }));
  if (list[0]) {
    const jobs = (await gh(`/actions/runs/${list[0].id}/jobs?per_page=50`)).jobs || [];
    stages = STAGES.map((s) => {
      const job = jobs.find((j) => j.name.startsWith(s.match));
      if (!job) return { name: s.name, status: list[0].status === "completed" ? "SKIPPED" : null, lastChanged: null, actions: [] };
      return {
        name: s.name,
        status: ghStatus(job.status, job.conclusion),
        lastChanged: iso(job.completed_at || job.started_at || job.created_at),
        url: job.html_url,
        actions: (job.steps || [])
          .filter((st) => !HIDDEN_STEPS.test(st.name))
          .slice(0, 8)
          .map((st) => ({ name: st.name, status: ghStatus(st.status, st.conclusion), summary: null })),
      };
    });
  }
  return {
    name: `GitHub Actions · ${WORKFLOW}`,
    consoleUrl: `https://github.com/${REPO}/actions/workflows/${WORKFLOW}`,
    latestRun: list[0] ? { number: list[0].run_number, url: list[0].html_url } : null,
    stages,
    executions,
  };
}

// ---------- DynamoDB ----------
async function records(env, limit) {
  const r = await ddb.send(new QueryCommand({
    TableName: TABLE,
    KeyConditionExpression: "env = :e",
    ExpressionAttributeValues: { ":e": { S: env } },
    ScanIndexForward: false,
    Limit: limit,
  }));
  return (r.Items || []).map((i) => ({
    env: i.env.S,
    deployedAt: i.deployedAt.S,
    releaseId: i.releaseId?.S ?? "",
    commitId: i.commitId?.S ?? "",
    commitMessage: i.commitMessage?.S ?? "",
    status: i.status?.S ?? "",
    type: i.type?.S ?? "deploy",
    durationSec: i.durationSec ? Number(i.durationSec.N) : null,
    buildId: i.buildId?.S ?? null,
  }));
}

async function deployments() {
  const per = await Promise.all(ENVIRONMENTS.map((e) => records(e.env, 8)));
  return per.flat().sort((a, b) => b.deployedAt.localeCompare(a.deployedAt)).slice(0, 12);
}

async function builds() {
  return (await records("build", 10)).map((b) => ({
    id: `${b.releaseId}-${b.deployedAt}`,
    project: b.releaseId,
    status: b.status,
    phase: null,
    startTime: b.deployedAt,
    endTime: b.deployedAt,
    durationSec: b.durationSec,
    commitId: b.commitId,
    logsUrl: b.buildId,
  }));
}

// ---------- Live probe ----------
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

// ---------- CloudWatch ----------
function series(result) {
  return (result.Timestamps || []).map((t, i) => ({ t: iso(t), v: result.Values[i] })).sort((a, b) => a.t.localeCompare(b.t));
}

async function metrics() {
  const end = new Date();
  const start = new Date(end.getTime() - 24 * 3600 * 1000);
  const dim = (e) => [{ Name: "Environment", Value: e.env }];
  const custom = ENVIRONMENTS.flatMap((e, i) => [
    { Id: `a${i}`, MetricStat: { Metric: { Namespace: "DeployFlow", MetricName: "Availability", Dimensions: dim(e) }, Period: 900, Stat: "Average" } },
    { Id: `l${i}`, MetricStat: { Metric: { Namespace: "DeployFlow", MetricName: "LatencyMs", Dimensions: dim(e) }, Period: 900, Stat: "Average" } },
    { Id: `p${i}`, MetricStat: { Metric: { Namespace: "DeployFlow", MetricName: "Availability", Dimensions: dim(e) }, Period: 86400, Stat: "SampleCount" } },
  ]);
  const cfEnvs = ENVIRONMENTS.filter((e) => e.distributionId);
  const [a, b] = await Promise.all([
    cw.send(new GetMetricDataCommand({ StartTime: start, EndTime: end, MetricDataQueries: custom })),
    cfEnvs.length
      ? cwGlobal.send(new GetMetricDataCommand({
          StartTime: start, EndTime: end,
          MetricDataQueries: cfEnvs.map((e) => ({
            Id: `r${ENVIRONMENTS.indexOf(e)}`,
            MetricStat: { Metric: { Namespace: "AWS/CloudFront", MetricName: "Requests", Dimensions: [{ Name: "DistributionId", Value: e.distributionId }, { Name: "Region", Value: "Global" }] }, Period: 3600, Stat: "Sum" },
          })),
        }))
      : { MetricDataResults: [] },
  ]);
  const byId = Object.fromEntries([...(a.MetricDataResults || []), ...(b.MetricDataResults || [])].map((r) => [r.Id, series(r)]));
  const m = { availability: {}, latency: {}, requests: {}, probes: {} };
  ENVIRONMENTS.forEach((e, i) => {
    m.availability[e.env] = byId[`a${i}`] || [];
    m.latency[e.env] = byId[`l${i}`] || [];
    m.requests[e.env] = byId[`r${i}`] || [];
    m.probes[e.env] = (byId[`p${i}`] || []).reduce((s, p) => s + p.v, 0);
  });
  return m;
}

// Each source is independent so one failing call never blanks the whole dashboard.
async function safe(fn, fallback, errors, name) {
  try {
    return await fn();
  } catch (err) {
    console.error(name, err);
    errors.push(`${name}: ${err.message || err.name}`);
    return fallback;
  }
}

let cache = { at: 0, body: null };

export async function handler() {
  if (cache.body && Date.now() - cache.at < 8000) return respond(cache.body);
  const errors = [];
  const [p, bl, d, env, m] = await Promise.all([
    safe(pipeline, { name: WORKFLOW, consoleUrl: `https://github.com/${REPO}/actions`, latestRun: null, stages: [], executions: [] }, errors, "github"),
    safe(builds, [], errors, "builds"),
    safe(deployments, [], errors, "deployments"),
    safe(environments, [], errors, "environments"),
    safe(metrics, { availability: {}, latency: {}, requests: {}, probes: {} }, errors, "metrics"),
  ]);
  const body = {
    generatedAt: new Date().toISOString(),
    pipeline: p, builds: bl, deployments: d, environments: env, metrics: m,
    repoUrl: `https://github.com/${REPO}`,
    cdn: ENVIRONMENTS.some((e) => e.distributionId) ? "CloudFront" : "S3 website",
    errors,
  };
  cache = { at: Date.now(), body };
  return respond(body);
}

function respond(body) {
  return { statusCode: 200, headers: { "content-type": "application/json", "cache-control": "no-store" }, body: JSON.stringify(body) };
}
