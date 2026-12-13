// Small pure helpers used by the UI. Pure = easy to unit test in CI.

export function shortSha(sha?: string | null): string {
  if (!sha) return "—";
  return sha.slice(0, 7);
}

export function formatDuration(seconds?: number | null): string {
  if (seconds === undefined || seconds === null || Number.isNaN(seconds)) return "—";
  const s = Math.max(0, Math.round(seconds));
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  const rest = s % 60;
  if (m < 60) return rest ? `${m}m ${rest}s` : `${m}m`;
  const h = Math.floor(m / 60);
  return `${h}h ${m % 60}m`;
}

export function timeAgo(iso?: string | null, now: Date = new Date()): string {
  if (!iso) return "—";
  const then = new Date(iso).getTime();
  if (Number.isNaN(then)) return "—";
  const diff = Math.round((now.getTime() - then) / 1000);
  if (diff < 0) return "just now";
  if (diff < 60) return `${diff}s ago`;
  if (diff < 3600) return `${Math.floor(diff / 60)}m ago`;
  if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`;
  return `${Math.floor(diff / 86400)}d ago`;
}

export type Tone = "ok" | "bad" | "run" | "wait" | "idle";

// Map any status string (GitHub Actions, our deploy records, health probes) to a UI tone.
export function statusTone(status?: string | null): Tone {
  switch ((status || "").toUpperCase()) {
    case "SUCCEEDED":
    case "SUCCESS":
    case "UP":
      return "ok";
    case "FAILED":
    case "FAULT":
    case "TIMED_OUT":
    case "STOPPED":
    case "DOWN":
    case "CANCELLED":
      return "bad";
    case "INPROGRESS":
    case "IN_PROGRESS":
    case "QUEUED":
      return "run";
    case "WAITING_APPROVAL":
    case "WAITING":
    case "ROLLED_BACK":
    case "ROLLBACK":
      return "wait";
    default:
      return "idle";
  }
}

export function percent(values: number[]): string {
  if (!values.length) return "—";
  const avg = values.reduce((a, b) => a + b, 0) / values.length;
  return `${(avg * 100).toFixed(avg === 1 ? 0 : 1)}%`;
}
