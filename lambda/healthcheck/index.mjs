// DeployFlow health checker
// Triggered by EventBridge every 5 minutes. Probes every environment's CloudFront URL
// and publishes custom CloudWatch metrics:  DeployFlow / Availability (1 or 0) and LatencyMs.
// A CloudWatch alarm on prod Availability notifies the team over SNS.

import { CloudWatchClient, PutMetricDataCommand } from "@aws-sdk/client-cloudwatch";

const cw = new CloudWatchClient({});
const ENVIRONMENTS = JSON.parse(process.env.ENVIRONMENTS || "[]");

async function probe(url) {
  const started = Date.now();
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(8000), headers: { "cache-control": "no-cache" } });
    return { up: res.ok, status: res.status, latencyMs: Date.now() - started };
  } catch (err) {
    return { up: false, status: null, latencyMs: Date.now() - started, error: String(err) };
  }
}

export async function handler() {
  const now = new Date();
  const results = await Promise.all(
    ENVIRONMENTS.map(async (e) => ({ env: e.env, ...(await probe(e.url)) }))
  );

  const MetricData = results.flatMap((r) => [
    { MetricName: "Availability", Dimensions: [{ Name: "Environment", Value: r.env }], Timestamp: now, Value: r.up ? 1 : 0, Unit: "Count" },
    { MetricName: "LatencyMs", Dimensions: [{ Name: "Environment", Value: r.env }], Timestamp: now, Value: r.latencyMs, Unit: "Milliseconds" },
  ]);
  await cw.send(new PutMetricDataCommand({ Namespace: "DeployFlow", MetricData }));

  console.log(JSON.stringify({ checkedAt: now.toISOString(), results }));
  return results;
}
