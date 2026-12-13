import { statusTone } from "@/lib/format";

export function Status({ value }: { value?: string | null }) {
  const label = value === "WAITING_APPROVAL" ? "awaiting approval" : value ? value.replace(/_/g, " ").toLowerCase() : "not run";
  return <span className={`pill ${statusTone(value)}`}>{label}</span>;
}
