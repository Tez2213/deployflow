import Link from "next/link";

export default function NotFound() {
  return (
    <main className="wrap section" style={{ textAlign: "center" }}>
      <div className="eyebrow">404</div>
      <h2>This page is not part of the release.</h2>
      <p className="muted" style={{ margin: "12px 0 24px" }}>CloudFront served this from the custom error page.</p>
      <Link href="/" className="btn primary">Back to overview</Link>
    </main>
  );
}
