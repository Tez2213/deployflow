# DeployFlow: Viva and Demo Preparation

Use this file to prepare for the teacher's questions and to run the live demo.

---

## 1. The 30-second pitch (memorise this)

> "Our topic is **Static Website CI/CD with S3, CloudFront and multiple environments**. We built **DeployFlow**.
> Every `git push` to GitHub starts a **GitHub Actions** pipeline. It audits, type-checks, tests and builds our Next.js site **once**,
> stores that build as an **immutable release** in S3, and deploys it to **dev**, then **staging**. Then it **waits for a human approval** before **production**.
> Every deployment is **health-checked**. If the check fails, the previous good release is **restored automatically** and we get an **email** through SNS.
> All AWS infrastructure (S3 buckets, IAM roles, Lambda, API Gateway, DynamoDB, CloudWatch alarms) is written in **Terraform**.
> GitHub logs in to AWS with **OIDC**, so **no AWS keys are stored in GitHub**.
> Finally, a **live dashboard** shows real pipeline runs, commits, builds, deployments and uptime, with no mock data."

---

## 2. What, why, how

| | Answer |
|---|---|
| **What** | An automated pipeline that takes website code from GitHub to three isolated AWS environments, with tests, approval, rollback, monitoring and notifications. |
| **Why** | Manual deployment (uploading files by hand) is slow, error-prone, untested and has no easy undo. Companies need fast, safe, repeatable releases. |
| **How** | GitHub Actions (CI/CD), Terraform (IaC), S3 (hosting and releases), IAM + OIDC (security), Lambda + API Gateway + DynamoDB (dashboard), CloudWatch + SNS (monitoring and alerts). |
| **For whom** | Any team shipping a website: developers push code, a reviewer approves production, and everyone sees status on the dashboard. |

---

## 3. Syllabus mapping (show this if asked "which units does this cover?")

| Unit | What in DeployFlow covers it |
|---|---|
| **1. DevOps foundations and AWS architecture** | DevOps lifecycle (plan, code, build, test, release, deploy, monitor), immutable releases, high availability of S3 (11 nines durability), Well-Architected pillars (below), Git workflow, AWS CLI |
| **2. Infrastructure as Code** | Terraform modules (`static-site` used 3×), remote state in S3 with locking, environment parity (dev = staging = prod), IAM roles for automation, drift detection with `terraform plan` |
| **3. CI/CD** | Build pipeline, artifact management (releases bucket), promotion dev → staging → prod, approval gate, automated and manual rollback |
| **4. Containers and orchestration** | Not used. A static site needs no servers or containers. We can explain why serverless was the better choice (Q19) |
| **5. DevSecOps, monitoring, reliability** | OIDC (no secrets), least-privilege IAM per env, KMS-encrypted SNS, S3 encryption, npm audit, CloudWatch metrics, alarms and dashboard, centralised logs, SNS alerts, cost optimisation |

### AWS Well-Architected pillars
| Pillar | Where |
|---|---|
| Operational excellence | Everything in code, automated pipeline, dashboards, runbook in BUILD_STEPS.md |
| Security | OIDC, least-privilege role per env, encryption at rest, no public write, approval gate |
| Reliability | Health checks, automatic rollback, versioned buckets, immutable releases, alarms |
| Performance efficiency | Static files, long cache for hashed assets, CDN-ready (CloudFront) |
| Cost optimisation | Serverless and pay-per-request: S3, Lambda, DynamoDB on-demand, no servers running 24/7 |
| Sustainability | No idle servers; compute runs only during builds and requests |

---

## 4. Likely questions and answers

### Basics
**Q1. What is CI/CD?**
CI (Continuous Integration) means every change is automatically built and tested, which is our *Build & Test* job.
CD (Continuous Delivery) means every tested build is automatically deployable to production, with a manual approval before release. Our dev and staging deploys are automatic, and prod waits for approval, so this is **Continuous Delivery**. Without the approval it would be **Continuous Deployment**.

**Q2. Why three environments?**
**Dev** catches problems early. **Staging** is a production copy where the team verifies the release. **Prod** is what users see. Each has its own bucket and its own IAM role, so a mistake in dev can't touch prod.

**Q3. What does "build once, deploy many" mean?**
We build the site **one time**, store it as release `r<run>-<sha>` in S3, and deploy **the same files** to all three environments. Only `env.json` changes per environment. So what we tested in staging is byte-for-byte what reaches production. Rebuilding per environment could give different results.

**Q4. What's in `env.json`?**
Environment name, release id, commit, deploy time and the API URL. The site reads it at runtime, which is how the coloured bar at the top knows whether it's dev, staging or prod.

### S3 and CloudFront
**Q5. Why S3 for a website?**
A static site is just files. S3 stores files with 99.999999999% durability, serves them over HTTP, scales automatically and costs a few paise. There's no server to patch.

**Q6. Your topic says CloudFront. Where is it?**
CloudFront is **fully written in Terraform** (`infra/modules/static-site/main.tf`): private bucket, **Origin Access Control**, HTTPS redirect, managed security headers, an edge function for `/dashboard/` → `index.html`, custom 404, and **cache invalidation** in `deploy.sh`.
When we ran `terraform apply`, AWS returned *"Your account must be verified before you can add new CloudFront resources"*. That's a restriction on new accounts that only AWS Support can lift. Rather than wait, we made CloudFront a **switch** (`use_cloudfront`) and serve from S3 website endpoints for now. Turning it on is one command: `terraform apply -var use_cloudfront=true`. *(Show the module code and the error in BUILD_STEPS.md.)*

**Q7. What would CloudFront add?**
A global CDN (edge locations near users), **HTTPS**, a **private** bucket (only CloudFront can read it through OAC), security headers, caching, DDoS protection with AWS Shield Standard, and lower latency.

**Q8. What is OAC?**
Origin Access Control. CloudFront signs its requests to S3 (SigV4), and the bucket policy allows `s3:GetObject` **only** for that distribution's ARN. The bucket stays fully private.

**Q9. What is cache invalidation, and why is it needed?**
CloudFront keeps copies of files at the edge. After a deploy, `aws cloudfront create-invalidation --paths "/*"` tells every edge location to drop old copies, so users get the new version straight away. We also make it cheap: hashed JS/CSS files are cached for a year (their name changes when the content changes), while HTML/JSON are `no-cache`.

**Q10. Isn't a public bucket insecure?**
In S3 website mode the policy allows only `s3:GetObject` (read) to everyone: that's a public website. Nobody can list, write or delete. Only the matching environment's deploy role can write. ACLs are disabled, and encryption and versioning are on. With CloudFront on, the bucket becomes fully private.

### CI/CD pipeline
**Q11. Walk me through what happens on `git push`.**
1. GitHub Actions starts `deploy.yml`.
2. **Build & Test** runs `npm ci`, `npm audit` (critical issues fail the build), type check, unit tests, `next build` and post-build tests, then packages and uploads the release to S3 and records the build in DynamoDB.
3. **Deploy dev** assumes the dev role (OIDC), syncs to the dev bucket and runs the health check.
4. **Deploy staging** does the same, then SNS emails "waiting for approval".
5. **Deploy prod** pauses because the `prod` GitHub Environment has a required reviewer. After approval it deploys and emails "released to PROD".

**Q12. How does the approval gate work?**
The `prod` **GitHub Environment** has a **required reviewer**. Any job that uses `environment: prod` stops in "Waiting" until the reviewer clicks **Approve and deploy**. Only the `main` branch is allowed to deploy to prod (deployment branch policy). AWS enforces it too: the prod IAM role trusts only tokens whose subject says `environment:prod`, so code can't skip the approval and still reach the prod bucket.

**Q13. How does automatic rollback work?**
After every deploy, `deploy.sh` checks that the live `env.json` shows the new release and that `/` and `/dashboard/` return 200. If not, it:
1. records `FAILED` in DynamoDB;
2. looks up the newest `SUCCEEDED` release for that environment;
3. downloads that release from the releases bucket and **redeploys** it;
4. sends an SNS email and fails the job, so later stages never run.
No rebuild is needed because releases are immutable. *(Demo it with `chaos.json`.)*

**Q14. What's `chaos.json`?**
A **fault-injection** switch, the idea behind chaos engineering. Putting an environment name in it makes that environment's health check fail on purpose, so we can prove rollback works. It's never applied to rollbacks themselves.

**Q15. How do you roll back manually?**
Actions tab, then **DeployFlow Rollback**, then **Run workflow**, choose the environment (and optionally a release id). Or from the CLI: `gh workflow run rollback.yml -f environment=prod`.

**Q16. Blue-green vs rolling vs canary: which is this?**
Closest to **blue-green at the release level**: every release is kept separately in S3, and switching or reverting is just syncing a different release. With CloudFront, a true blue-green would use two origins or buckets and switch the distribution. Canary would send, for example, 10% of users to the new version (CloudFront continuous deployment). We chose staged promotion with an approval gate because a static site has no running instances to roll.

**Q17. Why GitHub Actions instead of AWS CodePipeline?**
We first wrote the pipeline in **CodePipeline + CodeBuild** (it's in Git history: `git log -- infra/pipeline.tf`). We moved to GitHub Actions because the code already lives in GitHub, environments and approvals are built in, it's free for public repos, and OIDC means no keys. The deploy logic (`deploy.sh`) is plain AWS CLI, so it would run the same in CodeBuild.

**Q18. Why use a reusable workflow (`_deploy.yml`)?**
DRY: the three environments run the **identical** steps, which is environment parity. Only the GitHub Environment (role, bucket, URL) changes.

**Q19. Why no Docker/ECS/EKS (Unit 4)?**
A static site compiles to plain files, so there's nothing to run. Containers would add servers, cost and patching for no benefit. Serverless (S3 + Lambda) is the right Well-Architected choice here. For a backend we would containerise it, push to ECR and run it on ECS Fargate with rolling updates.

### Infrastructure as Code
**Q20. Why Terraform?**
Infrastructure becomes **code**: version-controlled, reviewable, repeatable. The same code builds identical environments, and `terraform destroy` removes everything. Without it we would click through dozens of console screens and forget something.

**Q21. What is Terraform state and why is it in S3?**
State maps our code to real AWS resource IDs. In S3 it's shared, **versioned** (old states can be restored) and **encrypted**. `use_lockfile = true` locks it during `apply`, so two people can't change infrastructure at the same time.

**Q22. What is drift? How do you detect it?**
Drift is when someone changes AWS by hand so it no longer matches the code. `terraform plan` shows the difference, and `apply` puts it back.

**Q23. How did you make three environments without copying code?**
One module, `modules/static-site`, called with `for_each = ["dev","staging","prod"]`.

**Q24. Why was the state bucket created with the CLI instead of Terraform?**
Chicken-and-egg: Terraform needs the bucket to exist before it can store state in it. It's a one-time bootstrap.

### Security (DevSecOps)
**Q25. How does GitHub get AWS access without keys?**
**OIDC** (OpenID Connect). Each job requests a signed token from GitHub. AWS STS verifies it against the GitHub OIDC provider and returns **temporary credentials that expire after 1 hour**. Nothing long-lived can leak.

**Q26. What does least privilege mean in your project?**
- The **build** role can only upload to `releases/` and write `build` records.
- Each **deploy** role can only write **its own** bucket and DynamoDB records where `env = its own env` (`dynamodb:LeadingKeys` condition).
- The **dashboard Lambda** is read-only (Query, GetMetricData).
- The **health-check Lambda** can only `PutMetricData` into the `DeployFlow` namespace.

**Q27. What's encrypted?**
S3 buckets (SSE-S3 AES-256), DynamoDB (at rest), and SNS with our own **KMS key** with automatic rotation. Terraform state is encrypted too.

**Q28. What other security checks are there?**
`npm audit` fails the build on critical vulnerabilities, TypeScript checking, the approval gate, a branch restriction (only `main` can deploy to prod), API Gateway throttling (10 req/s), and 14-day log retention.

### Monitoring and the dashboard
**Q29. How do you know if the site goes down?**
An EventBridge schedule runs the **health-check Lambda every 5 minutes**. It requests each environment and publishes **`Availability`** (1/0) and **`LatencyMs`** metrics to CloudWatch. An **alarm** per environment fires after 2 failed checks and emails us through SNS, then emails again when it recovers.

**Q30. Is the dashboard data real?**
Yes. The page calls API Gateway, which calls a Lambda. The Lambda reads, live:
- the **GitHub Actions API**: workflow runs, commit messages, job and step status;
- **DynamoDB**: build and deployment history written by the pipeline;
- **live HTTP probes** of all three sites (latency and current release);
- **CloudWatch**: 24-hour availability and latency.
It refreshes every 15 seconds. If one source fails, the rest still shows (partial-data handling).

**Q31. What is SNS used for?**
One encrypted topic emails: "waiting for prod approval", "released to prod", "deploy failed, rolled back", "manual rollback", and CloudWatch alarm changes.

**Q32. How much does it cost?**
Almost nothing. S3 costs cents. Lambda, API Gateway and DynamoDB are pay-per-request and well inside the free tier. GitHub Actions is free for public repos. The KMS key is about $1/month. There are no servers.

### "What if…" questions
**Q33. What if a bad commit is pushed?** It fails Build & Test and nothing deploys. If it builds but breaks the site, the dev health check catches it and rolls back, so staging and prod are never touched.
**Q34. What if two people push at the same time?** `concurrency: deployflow-release` lets only one release run at a time. A newer push waits, and if several are waiting, only the newest is kept, so releases never overlap.
**Q35. What if prod breaks later, not during a deploy?** The CloudWatch alarm emails us, and we run the manual rollback workflow.
**Q36. What would you improve?** Turn CloudFront on with a custom domain and ACM certificate, add Playwright end-to-end tests, add an AWS WAF, use CloudFront continuous deployment for canary releases, and add Slack notifications.

---

## 5. Live demo script (about 10 minutes)

### Before the viva (30 minutes earlier)
- [ ] Open these tabs:
  1. GitHub repo, **Actions** tab: https://github.com/Tez2213/deployflow/actions
  2. **Prod** site: http://deployflow-prod-site-251929332238.s3-website.ap-south-1.amazonaws.com
  3. **Dashboard** (on prod): …/dashboard/
  4. **Dev** and **staging** sites
  5. AWS console: S3 bucket list, the CloudWatch dashboard **DeployFlow**, DynamoDB table `deployflow-deployments`
  6. Email inbox (SNS emails)
  7. VS Code with the repo open
- [ ] Terminal: `cd ~/dev/endsem_devops && export AWS_PROFILE=deployflow`
- [ ] Check everything is green: `gh run list -R Tez2213/deployflow -L 3`
- [ ] Laptop on charge, internet working, zoom set to 125%.

### Step 1: Show the problem and the architecture (1 min)
Show the pitch and the diagram in `docs/BUILD_STEPS.md` (GitHub renders it). Say: "Manual deploys are risky. Here's our automated flow."

### Step 2: Show the three environments (1 min)
Open dev, staging and prod side by side. Point at the **coloured bar** at the top: the environment name, release id and commit. "The same build in three isolated buckets. Only `env.json` differs."

### Step 3: Make a live change (3 min)
In VS Code, change something visible, for example the heading text in `app/src/app/page.tsx`. Then:
```bash
git commit -am "demo: update homepage heading" && git push
```
- In **Actions**, watch Build & Test (audit, typecheck, tests, build) and then Deploy dev and Deploy staging.
- Open the **dashboard** and show the new run, its stages filling in, and the commit message.
- Refresh **dev**, then **staging**: the new heading appears. Prod still shows the old one.
- Show the **email**: "waiting for PROD approval".

### Step 4: Approval gate (1 min)
In Actions, open the waiting run, click **Review deployments**, tick **prod**, then **Approve and deploy**.
Refresh **prod**: the new heading is there. Show the "released to PROD" email.

### Step 5: Automatic rollback (3 min)
```bash
echo '{ "failHealthCheckIn": ["staging"] }' > chaos.json
git commit -am "demo: break staging" && git push
```
- Dev deploys fine. **Staging fails its health check**, and the log shows `!!! staging FAILED the health check — automatic rollback`.
- The previous release is redeployed to staging. Prod is **never reached**.
- On the dashboard, deployment history shows `failed`, then `succeeded (rollback)`. An SNS email arrives.
- Fix it:
```bash
echo '{ "failHealthCheckIn": [] }' > chaos.json
git commit -am "fix: healthy release" && git push
```

### Step 6: Infrastructure as Code and security (1 min)
- `cd infra && terraform plan` shows **"No changes"**: the infrastructure matches the code (no drift).
- Show `infra/github.tf`, the trust policy with `environment:prod`: "only the prod job can touch prod".
- Show that GitHub has **no secrets** (Settings → Secrets: empty), only variables.

### Step 7: Monitoring (1 min)
Open the CloudWatch dashboard **DeployFlow** (availability and latency per environment) and the alarms (`deployflow-prod-down`).

### If something goes wrong during the demo
| Problem | What to say or do |
|---|---|
| GitHub Actions is slow or queued | "GitHub runners are shared; it usually starts in seconds." Meanwhile show the previous run's logs. |
| No email arrived | Check spam. The SNS subscription must be **confirmed** (click the link in the first AWS email). |
| Dashboard shows "Partial data: github" | The GitHub API rate limit was hit. Wait a minute; the other panels still work. |
| A deploy fails for a real reason | That's the rollback feature working: show the log and the restored release. |

---

## 6. Key terms (one line each)

| Term | Meaning |
|---|---|
| Artifact / release | The built output of one commit, stored unchanged and deployable anywhere |
| Immutable | Never modified after creation; a new version gets a new id |
| Environment parity | dev, staging and prod built from the same code the same way |
| OIDC | Login standard; GitHub proves "I am this repo/job" and AWS gives temporary credentials |
| STS | AWS Security Token Service, which issues temporary credentials |
| IAM role | A set of permissions that a service or job *assumes* temporarily |
| Least privilege | Only the permissions actually needed |
| Health check | An automated test that the live site works after a deploy |
| Rollback | Going back to the last known good version |
| Drift | Real infrastructure no longer matching the code |
| Cache-Control | HTTP header that tells browsers and CDNs how long to keep a file |
| OAC | Origin Access Control: CloudFront-only access to a private S3 bucket |
| KMS | Key Management Service, which creates and rotates encryption keys |
| EventBridge | Event bus and scheduler (runs our health check every 5 minutes) |
