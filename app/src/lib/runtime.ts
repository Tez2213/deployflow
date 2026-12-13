import type { RuntimeEnv } from "./types";

// env.json is written by the deploy stage of the pipeline (one per environment).
// The same build artifact is deployed to dev, staging and prod — only env.json differs.
export async function loadRuntimeEnv(): Promise<RuntimeEnv | null> {
  try {
    const res = await fetch("/env.json", { cache: "no-store" });
    if (!res.ok) return null;
    return (await res.json()) as RuntimeEnv;
  } catch {
    return null;
  }
}
