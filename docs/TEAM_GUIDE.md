# DeployFlow: Team Guide

This guide is for every team member. It explains the project in simple words, so **each of us can explain any part** and answer questions confidently.
Read it once fully (about 20 minutes), then focus on the part you will present.

---

## 1. The project in one story

Imagine a company website. A developer changes the homepage. Without DevOps, they would:
build the site on their laptop, open AWS, upload the files by hand, hope nothing breaks, and if it does break, try to remember what the old version was. 😬

**DeployFlow automates all of that.** The developer only runs `git push`. Then, automatically:

1. 🧪 **Test.** The code is checked for security problems and type errors, and tested.
2. 📦 **Build once.** The website is built and saved as a numbered **release** (for example `r12-a1b2c3d`).
3. 🟦 **Dev.** The release goes to the development website and is checked.
4. 🟨 **Staging.** The same release goes to the staging website and is checked again.
5. ✋ **Approval.** The pipeline **stops and waits** until a reviewer clicks *Approve*.
6. 🟩 **Prod.** The release goes to the real production website.
7. ⏪ If any check fails, the **previous good version is put back automatically** and we get an **email**.
8. 📊 A **live dashboard** shows all of this using real data.

---

## 2. Tools: what each one is, in one line

| Tool | Think of it as | Our use |
|---|---|---|
| **Git + GitHub** | Google Drive for code, with history | Stores the code; a push starts everything |
| **GitHub Actions** | A robot that runs our steps on every push | Our CI/CD pipeline |
| **Next.js** | A framework for building websites | Our website and dashboard page |
| **AWS S3** | Unlimited online storage for files | Hosts the 3 websites and stores every release |
| **AWS CloudFront** | Copies of the site in cities worldwide (a CDN) | Written in code, switched off until AWS verifies the account |
| **Terraform** | A recipe that creates AWS resources from code | Creates all ~70 AWS resources |
| **AWS IAM** | ID cards and permissions | A separate "ID card" (role) for build, dev, staging and prod |
| **OIDC** | "Login with GitHub" for AWS | GitHub gets 1-hour AWS access; no passwords stored |
| **AWS Lambda** | Code that runs only when called; no server | Health check every 5 minutes, and the dashboard's data |
| **API Gateway** | The front door URL for a Lambda | The dashboard calls `/status` |
| **DynamoDB** | A fast database table | Remembers every build and deployment |
| **CloudWatch** | AWS's monitoring screen | Graphs of uptime and speed, plus alarms |
| **SNS** | Sends notifications | Emails for approval, failure, rollback and alarms |
| **KMS** | Manages encryption keys | Encrypts the SNS messages |

---

## 3. Project folders

```
endsem_devops/
├── app/                      ← the website (Next.js)
│   ├── src/app/page.tsx         homepage
│   ├── src/app/dashboard/       live dashboard page
│   ├── src/components/          parts of the pages (env bar, dashboard tables, charts)
│   ├── src/lib/format.ts        small helper functions (these are unit tested)
│   └── tests/                   automated tests
├── infra/                    ← Terraform (all AWS resources)
│   ├── modules/static-site/     one website environment (used 3 times)
│   ├── github.tf                OIDC + IAM roles + releases bucket
│   ├── dashboard.tf             Lambda, API Gateway, DynamoDB, alarms, CloudWatch dashboard
│   └── notifications.tf         SNS email + KMS key
├── lambda/
│   ├── api/index.mjs            gathers dashboard data
│   └── healthcheck/index.mjs    checks the 3 sites every 5 minutes
├── .github/workflows/
│   ├── deploy.yml               the main pipeline
│   ├── _deploy.yml              deploy steps shared by all environments
│   └── rollback.yml             manual "undo" button
├── scripts/
│   ├── package-release.sh       turns the build into a release
│   └── deploy.sh                upload, health check, auto-rollback
├── chaos.json                ← switch to break a deployment on purpose (rollback demo)
└── docs/                     ← these guides
```

---

## 4. Suggested split for presenting

The parts are listed in presenting order. Decide among yourselves who takes which.

### Part A: Problem, architecture and environments (Unit 1)
**Explain:** why manual deployment is bad, the overall flow (use the diagram in `BUILD_STEPS.md`), and the 3 environments.
**Key lines:**
- "Dev is for catching problems early, staging is a copy of production for final checks, and prod is for real users."
- "Each environment has its **own bucket and its own IAM role**, so dev can never break prod."
- "Look at the coloured bar on top of each site: same release, different environment."
**Show:** the 3 websites side by side, and the homepage pipeline diagram.

### Part B: Infrastructure as Code with Terraform (Unit 2)
**Explain:** all AWS resources are created by code, not by clicking.
**Key lines:**
- "One module, `static-site`, creates a website environment. We call it 3 times with `for_each`."
- "Terraform's state file is kept in an **S3 bucket** with versioning, encryption and locking."
- "`terraform plan` shows changes before they happen and detects **drift**."
- "CloudFront is written in the module. AWS asked us to verify the account first, so we added a **switch** (`use_cloudfront`). Turning it on is one command."
**Show:** `infra/main.tf`, `infra/modules/static-site/main.tf`, and run `terraform plan` (shows *No changes*).

### Part C: The CI/CD pipeline (Unit 3)
**Explain:** what happens after `git push`.
**Key lines:**
- "**CI** = Build & Test: npm audit, type check, unit tests, build, post-build test."
- "We **build once** and deploy the **same release** everywhere, so what we tested is exactly what goes live."
- "Prod needs a **manual approval**: the `prod` GitHub Environment has a required reviewer."
- "After each deploy a **health check** runs. If it fails, `deploy.sh` restores the **last good release** from S3 automatically."
**Show:** the Actions tab, the live push demo, approving prod, the `chaos.json` rollback demo.

### Part D: Security, DevSecOps (Unit 5)
**Explain:** how we kept it safe.
**Key lines:**
- "GitHub has **no AWS keys**. It uses **OIDC**: GitHub proves who it is and AWS gives 1-hour credentials."
- "**Least privilege**: the dev role can only write the dev bucket. The prod role only works for jobs in the approved prod environment."
- "Everything is **encrypted**: S3, DynamoDB, SNS (with our own KMS key) and the Terraform state."
- "`npm audit` blocks builds with critical vulnerabilities."
**Show:** `infra/github.tf` (trust policy with `environment:prod`), and GitHub Settings → Secrets (empty).

### Part E: Monitoring, notifications and the dashboard (Unit 5)
**Explain:** how we watch the system.
**Key lines:**
- "A Lambda checks all 3 sites **every 5 minutes** and sends uptime and speed to **CloudWatch**."
- "If prod fails 2 checks in a row, a **CloudWatch alarm** emails us through **SNS**."
- "The dashboard is **real data**: GitHub Actions runs, DynamoDB deploy history, CloudWatch metrics and live checks, refreshed every 15 seconds."
**Show:** the dashboard page, the CloudWatch dashboard **DeployFlow**, and an SNS email.

---

## 5. Questions anyone might be asked (short answers)

| Question | Short answer |
|---|---|
| What is DevOps? | Development and Operations working together, automating build, test, deploy and monitoring so releases are fast and safe. |
| CI vs CD? | CI: automatically build and test every change. CD: automatically deliver tested builds to environments (prod after approval). |
| Why not deploy straight to prod? | Untested code could break the real site. Dev and staging catch problems first, and approval adds a human check. |
| What is a static website? | Only HTML/CSS/JS files and no server code, so it can be hosted cheaply on S3. |
| What happens if a deploy fails? | The health check fails, the previous good release is restored automatically, we get an email, and the pipeline stops. |
| Where are passwords or keys stored? | Nowhere in GitHub. It uses OIDC temporary credentials. |
| Why Terraform? | Repeatable, version-controlled infrastructure; one command creates or deletes everything. |
| Why three IAM roles? | Isolation: each environment's job can only touch its own resources. |
| Is the dashboard fake? | No. It calls our API (Lambda), which reads GitHub, DynamoDB, CloudWatch and checks the live sites. |
| Where is CloudFront? | Written in Terraform; it needs AWS account verification first, so it's behind a switch. |
| Which region? | `ap-south-1`, Mumbai. |
| Cost? | Almost free: serverless, pay-per-use, no servers running. |

For deeper answers, read `docs/VIVA_PREP.md` §4.

---

## 6. Try it yourself (optional, 5 minutes)

You need access to the GitHub repo (ask to be added as a collaborator).
1. Open https://github.com/Tez2213/deployflow and press **`.`** (full stop) to open the web editor.
2. Edit `app/src/app/page.tsx` and change a word in the heading.
3. Commit to `main`.
4. Watch it in the **Actions** tab, then open the dev site and see your change. 🎉

---

## 7. Important links

| What | Link |
|---|---|
| GitHub repo | https://github.com/Tez2213/deployflow |
| Pipeline runs | https://github.com/Tez2213/deployflow/actions |
| Dev site | http://deployflow-dev-site-251929332238.s3-website.ap-south-1.amazonaws.com |
| Staging site | http://deployflow-staging-site-251929332238.s3-website.ap-south-1.amazonaws.com |
| Prod site | http://deployflow-prod-site-251929332238.s3-website.ap-south-1.amazonaws.com |
| Live dashboard | add `/dashboard/` to any site URL |
| Dashboard API | https://yuot4mzxvf.execute-api.ap-south-1.amazonaws.com/status |
| Full commands | `docs/BUILD_STEPS.md` |
| Viva questions and demo script | `docs/VIVA_PREP.md` |
