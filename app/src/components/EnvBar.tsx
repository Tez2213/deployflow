"use client";

import { useRuntimeEnv } from "./EnvContext";
import { shortSha, timeAgo } from "@/lib/format";

// Coloured strip at the very top: tells you instantly which environment you are looking at.
export function EnvBar() {
  const env = useRuntimeEnv();
  const name = env?.environment ?? "loading";
  return (
    <div className={`envbar env-${name}`}>
      <div className="wrap">
        <strong>● {name} environment</strong>
        <span>release <code>{env?.releaseId ?? "…"}</code></span>
        <span>commit <code>{shortSha(env?.commitId)}</code></span>
        <span>deployed {env?.deployedAt ? timeAgo(env.deployedAt) : "—"}</span>
      </div>
    </div>
  );
}
