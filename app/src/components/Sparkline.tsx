import type { Point } from "@/lib/types";

// Tiny dependency-free SVG line chart for CloudWatch datapoints.
export function Sparkline({ points, color, max }: { points: Point[]; color: string; max?: number }) {
  if (!points.length) return <div className="dim" style={{ height: 64, fontSize: 13, paddingTop: 22 }}>no datapoints yet</div>;
  const W = 300, H = 64, P = 4;
  const vals = points.map((p) => p.v);
  const top = max ?? Math.max(...vals, 1);
  const x = (i: number) => (points.length === 1 ? W / 2 : P + (i * (W - 2 * P)) / (points.length - 1));
  const y = (v: number) => H - P - (v / top) * (H - 2 * P);
  const d = points.map((p, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(p.v).toFixed(1)}`).join(" ");
  const area = `${d} L${x(points.length - 1).toFixed(1)},${H} L${x(0).toFixed(1)},${H} Z`;
  return (
    <svg className="spark" viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none">
      <path d={area} fill={color} opacity={0.12} />
      <path d={d} fill="none" stroke={color} strokeWidth={2} vectorEffect="non-scaling-stroke" />
    </svg>
  );
}
