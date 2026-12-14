import Link from "next/link";
import { ReleaseStrip } from "@/components/ReleaseStrip";

const flow = [
  { k: "Source", t: "GitHub push", d: "A commit to main starts the GitHub Actions workflow" },
  { k: "CI", t: "Build & Test", d: "Audit, type-check, unit tests and a single build, stored as an immutable release in S3." },
  { k: "CD · 1", t: "Deploy Dev", d: "Release synced to the dev bucket, then health checked." },
  { k: "CD · 2", t: "Deploy Staging", d: "Same artifact promoted to staging and verified again." },
  { k: "Gate", t: "Manual approval", d: "The prod GitHub Environment waits for a reviewer. SNS emails the team.", cls: "gate" },
  { k: "CD · 3", t: "Deploy Prod", d: "Released to production. Any failure rolls back automatically.", cls: "prod" },
];

const features = [
  { i: "⚙️", t: "Infrastructure as Code", d: "Every bucket, role, Lambda, API, table and alarm is defined in Terraform with remote state in S3." },
  { i: "🔁", t: "Build once, deploy many", d: "One immutable artifact moves through every environment. Only env.json changes per stage." },
  { i: "🛡️", t: "Approval gate", d: "Production is protected by a required reviewer on the prod GitHub Environment, with an SNS email." },
  { i: "⏪", t: "Automated rollback", d: "If a post-deploy health check fails, the last good release is restored from S3 automatically." },
  { i: "⚡", t: "Smart caching", d: "Hashed assets are cached for a year and HTML is always revalidated. CloudFront invalidation runs when the CDN is on." },
  { i: "🔐", t: "DevSecOps", d: "OIDC instead of stored keys, a separate IAM role per environment, encryption, npm audit and least privilege." },
  { i: "📈", t: "Live monitoring", d: "A scheduled Lambda probes every environment and publishes CloudWatch metrics and alarms." },
  { i: "🔔", t: "Notifications", d: "EventBridge routes pipeline success, failure and approval events to email via SNS.." },
];

const envs = [
  { n: "dev", d: "Every commit lands here first.", items: ["Auto deploy", "Smoke tested", "Own S3 bucket + IAM role"] },
  { n: "staging", d: "Production-like pre-release check.", items: ["Auto promoted from dev", "Health checked", "Isolated IAM role"] },
  { n: "prod", d: "What real users see.", items: ["Manual approval required", "Auto rollback on failure", "Availability alarm"] },
];

export default function Home() {
  return (
    <main>
      <section className="hero">
        <div className="wrap">
          <div className="eyebrow">Static Website CI/CD · S3 · CloudFront · Multi-Environment</div>
          <h1>
            Ship a website to three
            <br />
            environments with one <span style={{ color: "var(--accent)" }}>git push</span>.
          </h1>
          <p className="lead">
            DeployFlow builds, tests and deploys this Next.js site from GitHub to isolated Development,
            Staging and Production environments on AWS, with an approval gate, automatic rollback and a live
            dashboard built on real pipeline data.
          </p>
          <div className="actions">
            <Link href="/dashboard/" className="btn primary">Open live dashboard →</Link>
            <a href="#pipeline" className="btn">How it works</a>
          </div>
          <ReleaseStrip />
        </div>
      </section>

      <section className="section" id="pipeline" style={{ paddingTop: 24 }}>
        <div className="wrap">
          <div className="eyebrow">The pipeline</div>
          <h2>From commit to production</h2>
          <p className="lead" style={{ marginBottom: 28 }}>
            Six stages in one GitHub Actions workflow. Each one has to pass before the next starts.
          </p>
          <div className="flow">
            {flow.map((s, i) => (
              <div key={s.t} style={{ display: "contents" }}>
                {i > 0 && <div className="arrow">→</div>}
                <div className={`step ${s.cls ?? ""}`}>
                  <small>{s.k}</small>
                  <b>{s.t}</b>
                  <p>{s.d}</p>
                </div>
              </div>
            ))}
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap">
          <div className="eyebrow">Environments</div>
          <h2>Three isolated environments</h2>
          <p className="lead" style={{ marginBottom: 28 }}>
            Each environment has its own private S3 bucket, CloudFront distribution and deploy role, so a mistake
            in one can never touch another.
          </p>
          <div className="grid g3 envcards">
            {envs.map((e) => (
              <div key={e.n} className={`card env-${e.n}`}>
                <div className="envtag">{e.n}</div>
                <h3 style={{ marginTop: 6 }}>{e.d}</h3>
                <ul>{e.items.map((x) => <li key={x}>{x}</li>)}</ul>
              </div>
            ))}
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap">
          <div className="eyebrow">Capabilities</div>
          <h2>What the platform does</h2>
          <div className="grid g4" style={{ marginTop: 28 }}>
            {features.map((f) => (
              <div key={f.t} className="card feature">
                <div className="icon">{f.i}</div>
                <h3>{f.t}</h3>
                <p>{f.d}</p>
              </div>
            ))}
          </div>
        </div>
      </section>
    </main>
  );
}
