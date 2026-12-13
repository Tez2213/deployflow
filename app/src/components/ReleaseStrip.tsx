"use client";

import { useRuntimeEnv } from "./EnvContext";
import { shortSha } from "@/lib/format";

export function ReleaseStrip() {
  const env = useRuntimeEnv();
  const name = env?.environment ?? "…";
  return (
    <div className={`release env-${name}`}>
      <div>
        <label>Environment</label>
        <div className="envtag">{name}</div>
      </div>
      <div>
        <label>Release</label>
        <div className="mono">{env?.releaseId ?? "…"}</div>
      </div>
      <div>
        <label>Commit</label>
        <div className="mono" title={env?.commitMessage}>
          {shortSha(env?.commitId)} · <span className="muted">{env?.commitMessage ?? ""}</span>
        </div>
      </div>
      <div>
        <label>Deployed at</label>
        <div>{env?.deployedAt ? new Date(env.deployedAt).toLocaleString() : "not deployed"}</div>
      </div>
    </div>
  );
}
