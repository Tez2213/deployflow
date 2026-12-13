"use client";

import { useCallback, useEffect, useState } from "react";
import { useRuntimeEnv } from "./EnvContext";
import { Sparkline } from "./Sparkline";
import { Status } from "./Status";
import { formatDuration, percent, shortSha, timeAgo } from "@/lib/format";
import type { DashboardData } from "@/lib/types";

const REFRESH_MS = 15000;
const ENV_ORDER = ["dev", "staging", "prod"];
const color = (env: string) => `var(--${env}, var(--accent))`;

export function Dashboard() {
  const runtime = useRuntimeEnv();
  const [data, setData] = useState<DashboardData | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [updated, setUpdated] = useState<Date | null>(null);

  const load = useCallback(async () => {
    if (!runtime?.apiUrl) return;
    try {
      const res = await fetch(`${runtime.apiUrl.replace(/\/$/, "")}/status`, { cache: "no-store" });
      if (!res.ok) throw new Error(`API returned HTTP ${res.status}`);
      setData(await res.json());
      setError(null);
      setUpdated(new Date());
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  }, [runtime?.apiUrl]);

  useEffect(() => {
    load();
    const id = setInterval(load, REFRESH_MS);
    return () => clearInterval(id);
  }, [load]);

  if (runtime && !runtime.apiUrl) {
    return (
      <div className="notice">
        No API URL configured. The dashboard reads live data from API Gateway, and the URL is injected into
        <code> env.json</code> by the pipeline at deploy time. Open this page on a deployed environment.
      </div>
    );
  }

  return (
    <>
      <div className="dash-head">
        <div>
          <div className="eyebrow">Live from AWS · no mock data</div>
          <h1>Pipeline dashboard</h1>
        </div>
        <div className="live">
          <i /> {updated ? `updated ${timeAgo(updated.toISOString())} · refreshes every 15s` : "connecting…"}
        </div>
      </div>

      {error && <div className="notice">Could not reach the DeployFlow API: {error}</div>}
      {!data && !error && [0, 1, 2].map((i) => <div key={i} className="skeleton" />)}

      {data && (
        <>
          {/* 1. Health of each environment, probed live by the Lambda */}
          <div className="grid g3 health" style={{ marginBottom: 16 }}>
            {ENV_ORDER.map((name) => {
              const e = data.environments.find((x) => x.env === name);
              const avail = data.metrics.availability[name] ?? [];
              return (
                <div key={name} className={`card env-${name}`}>
                  <div className="row">
                    <span className="envtag">{name}</span>
                    <Status value={e ? (e.up ? "UP" : "DOWN") : null} />
                  </div>
                  <div className="big">{e?.latencyMs != null ? `${e.latencyMs} ms` : "—"}</div>
                  <div className="muted" style={{ fontSize: 13 }}>
                    24h availability {percent(avail.map((p) => p.v))} · release{" "}
                    <code>{shortSha(e?.release?.commitId)}</code>
                  </div>
                  {e && <a href={e.url} target="_blank" rel="noreferrer">{e.url.replace("https://", "")} ↗</a>}
                </div>
              );
            })}
          </div>

          {/* 2. Current state of every pipeline stage */}
          <div className="panel">
            <div className="panel-h">
              <h3>
                Pipeline stages · {data.pipeline.latestRun ? `run #${data.pipeline.latestRun.number}` : data.pipeline.name}
              </h3>
              <a href={data.pipeline.latestRun?.url ?? data.pipeline.consoleUrl} target="_blank" rel="noreferrer">Open in GitHub Actions ↗</a>
            </div>
            <div className="stages">
              {data.pipeline.stages.map((s) => (
                <div className="stage" key={s.name}>
                  <h4>{s.url ? <a href={s.url} target="_blank" rel="noreferrer">{s.name}</a> : s.name}</h4>
                  <Status value={s.status} />
                  <div className="acts">
                    {s.actions.map((a) => (
                      <div key={a.name} title={a.summary ?? ""}>
                        <span>{a.name}</span>
                        <span className={`tone-${a.status ? a.status.toLowerCase() : "none"}`}>{a.status === "SUCCEEDED" ? "✓" : a.status === "FAILED" ? "✗" : a.status ? "…" : "—"}</span>
                      </div>
                    ))}
                  </div>
                  <div className="dim" style={{ fontSize: 12, marginTop: 8 }}>{timeAgo(s.lastChanged)}</div>
                </div>
              ))}
            </div>
          </div>

          {/* 3. CloudWatch metrics */}
          <div className="grid g3" style={{ marginBottom: 16 }}>
            {ENV_ORDER.map((name) => {
              const lat = data.metrics.latency[name] ?? [];
              const req = data.metrics.requests[name] ?? [];
              const total = req.reduce((a, p) => a + p.v, 0);
              const probes = data.metrics.probes?.[name] ?? 0;
              return (
                <div key={name} className="card metric">
                  <h4>{name} · response time (24h)</h4>
                  <div className="val">
                    {lat.length ? `${Math.round(lat.reduce((a, p) => a + p.v, 0) / lat.length)} ms avg` : "—"}
                  </div>
                  <Sparkline points={lat} color={color(name)} />
                  <div className="dim" style={{ fontSize: 12.5, marginTop: 6 }}>
                    {data.cdn === "CloudFront" ? (
                      <>CloudFront requests (24h): <b style={{ color: "var(--text)" }}>{total}</b></>
                    ) : (
                      <>Health probes (24h): <b style={{ color: "var(--text)" }}>{probes}</b> · every 5 min</>
                    )}
                  </div>
                </div>
              );
            })}
          </div>

          {/* 4. Pipeline executions = Git commit history going through CI/CD */}
          <div className="panel">
            <div className="panel-h">
              <h3>Workflow runs & commits</h3>
              <a href={data.repoUrl} target="_blank" rel="noreferrer">GitHub repo ↗</a>
            </div>
            <div className="tablewrap">
              {data.pipeline.executions.length ? (
                <table>
                  <thead>
                    <tr><th>Run</th><th>Status</th><th>Commit</th><th>Message</th><th>Trigger</th><th>Started</th><th>Duration</th></tr>
                  </thead>
                  <tbody>
                    {data.pipeline.executions.map((x) => (
                      <tr key={x.id}>
                        <td className="mono">{x.runUrl ? <a href={x.runUrl} target="_blank" rel="noreferrer">#{x.runNumber}</a> : "—"}</td>
                        <td><Status value={x.status} /></td>
                        <td className="mono">
                          {x.commitUrl ? <a href={x.commitUrl} target="_blank" rel="noreferrer">{shortSha(x.commitId)}</a> : shortSha(x.commitId)}
                        </td>
                        <td className="msg" title={x.commitMessage ?? ""}>{x.commitMessage ?? "—"}</td>
                        <td className="muted">{x.trigger?.toLowerCase().replace(/_/g, " ") ?? "—"}</td>
                        <td className="muted">{timeAgo(x.startTime)}</td>
                        <td>{formatDuration(x.durationSec)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              ) : <div className="empty">No workflow runs yet. Push a commit to start one.</div>}
            </div>
          </div>

          <div className="grid g2">
            {/* 5. Deployment history written by every deploy */}
            <div className="panel" style={{ marginBottom: 0 }}>
              <div className="panel-h"><h3>Deployment history</h3><span className="dim" style={{ fontSize: 12 }}>DynamoDB</span></div>
              <div className="tablewrap">
                {data.deployments.length ? (
                  <table>
                    <thead><tr><th>Env</th><th>Result</th><th>Commit</th><th>When</th></tr></thead>
                    <tbody>
                      {data.deployments.map((d) => (
                        <tr key={`${d.env}-${d.deployedAt}`}>
                          <td><span className={`envtag env-${d.env}`}>{d.env}</span></td>
                          <td><Status value={d.status} />{d.type === "rollback" && <span className="dim"> rollback</span>}</td>
                          <td className="mono" title={d.commitMessage}>{shortSha(d.commitId)}</td>
                          <td className="muted">{timeAgo(d.deployedAt)}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                ) : <div className="empty">No deployments recorded yet.</div>}
              </div>
            </div>

            {/* 6. Build history (GitHub Actions build job, recorded in DynamoDB) */}
            <div className="panel" style={{ marginBottom: 0 }}>
              <div className="panel-h"><h3>Build history</h3><span className="dim" style={{ fontSize: 12 }}>GitHub Actions · DynamoDB</span></div>
              <div className="tablewrap">
                {data.builds.length ? (
                  <table>
                    <thead><tr><th>Release</th><th>Status</th><th>Duration</th><th>Logs</th></tr></thead>
                    <tbody>
                      {data.builds.map((b) => (
                        <tr key={b.id}>
                          <td className="mono" style={{ fontSize: 12.5 }}>{b.project}</td>
                          <td><Status value={b.status} /></td>
                          <td>{formatDuration(b.durationSec)}</td>
                          <td>{b.logsUrl ? <a href={b.logsUrl} target="_blank" rel="noreferrer">logs ↗</a> : "—"}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                ) : <div className="empty">No builds yet.</div>}
              </div>
            </div>
          </div>
          <p className="dim" style={{ fontSize: 12, margin: "18px 0 48px" }}>
            Data generated by AWS Lambda at {new Date(data.generatedAt).toLocaleTimeString()} from the GitHub Actions
            API, DynamoDB, CloudWatch and live probes of each environment ({data.cdn}).
            {data.errors?.length ? ` Partial data: ${data.errors.join(", ")}` : ""}
          </p>
        </>
      )}
    </>
  );
}
