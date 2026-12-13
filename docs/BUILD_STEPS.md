# DeployFlow: Build Steps and Every Command Used

This file lists, in order, every command used to build DeployFlow, what each one does, and why we ran it.
Anyone can follow it to rebuild the whole project from an empty folder.

> **Project:** DeployFlow, a multi-environment CI/CD platform for a static website
> **Topic:** Static Website CI/CD with S3, CloudFront and Multi-Environment
> **Course:** IT317E DevOps Engineering (Units 1 to 5)
> **Region:** `ap-south-1` (Mumbai) | **Repo:** https://github.com/Tez2213/deployflow

---

## 0. What we built (one picture)

```mermaid
flowchart LR
  Dev[Developer] -- git push --> GH[GitHub repo]
  GH --> CI[GitHub Actions<br/>Build & Test]
  CI -- release r12-abc1234 --> REL[(S3 releases bucket)]
  CI --> D1[Deploy dev]
  D1 --> D2[Deploy staging]
  D2 --> AP{Manual approval<br/>prod environment}
  AP --> D3[Deploy prod]
  D1 & D2 & D3 -- OIDC role per env --> S3D[(S3 dev / staging / prod<br/>static website)]
  D1 & D2 & D3 --> DDB[(DynamoDB<br/>deploy history)]
  D2 & D3 --> SNS[SNS email]
  HC[Lambda health check<br/>every 5 min] --> CW[CloudWatch metrics + alarms]
  CW --> SNS
  UI[Dashboard page] --> API[API Gateway] --> L[Lambda API]
  L --> GHAPI[GitHub Actions API] & DDB & CW
```

| Layer | AWS / tool | Syllabus unit |
|---|---|---|
| Website | Next.js 16 static export | Unit 1 |
| Infrastructure as Code | Terraform with S3 remote state | Unit 2 |
| CI/CD | GitHub Actions: build once, deploy dev, staging, approval, prod | Unit 3 |
| Hosting | 3 × S3 static website buckets (CloudFront module ready) | Units 1, 4 |
| Security | GitHub OIDC (no stored keys), one IAM role per env, KMS, encryption | Unit 5 |
| Monitoring | Lambda health check, CloudWatch metrics, alarms, dashboard, SNS | Unit 5 |
| Dashboard | API Gateway, Lambda, DynamoDB, GitHub API | Unit 5 |

---

## 1. Check the tools on the laptop

```bash
aws --version        # AWS CLI v2 talks to AWS from the terminal
gh --version         # GitHub CLI: create repos, set variables, watch workflow runs
node --version       # Node.js 22+ builds the Next.js site
npm --version
terraform --version  # Terraform 1.10+ (needed for S3 native state locking)
git --version
jq --version         # reads JSON output in the terminal
```

Install anything missing with Homebrew, for example `brew install awscli gh node terraform jq`.

---

## 2. AWS account setup (CLI credentials)

### 2.1 Create an access key in the AWS console (done once)
1. Sign in at `https://251929332238.signin.aws.amazon.com/console` as IAM user **TejasviIAM**.
2. Search for **IAM**, then go to **Users → TejasviIAM → Security credentials** tab.
3. Under **Access keys**, click **Create access key**, choose **Command Line Interface (CLI)**, tick the box, click **Next**, then **Create access key**.
4. Copy the **Access key ID** and **Secret access key**, or download the `.csv`. The secret is shown only once.
5. Under the **Permissions** tab, the user has `AdministratorAccess`.

### 2.2 Configure a named CLI profile
```bash
aws configure set aws_access_key_id     AKIA****************  --profile deployflow
aws configure set aws_secret_access_key ****************************************  --profile deployflow
aws configure set region ap-south-1 --profile deployflow
aws configure set output json      --profile deployflow
```
| Command | What it does |
|---|---|
| `aws configure set ... --profile deployflow` | Saves the key in `~/.aws/credentials` and the region in `~/.aws/config` under a named **profile**, so it doesn't mix with other accounts. |

Interactive alternative: `aws configure --profile deployflow` asks the same four questions.

### 2.3 Use the profile and check it works
```bash
export AWS_PROFILE=deployflow                              # every aws/terraform command now uses this profile
aws sts get-caller-identity                                # "who am I?" prints account 251929332238 and user TejasviIAM
aws iam list-attached-user-policies --user-name TejasviIAM # shows AdministratorAccess
aws iam list-groups-for-user --user-name TejasviIAM
```

> 🔐 **Security:** the access key is used only on this laptop to run Terraform. **GitHub Actions never gets this key.** It uses OIDC instead (step 7). Delete the key after the project: IAM, then Access keys, then Delete.

---

## 3. Create the Next.js website

```bash
mkdir -p ~/dev/endsem_devops && cd ~/dev/endsem_devops
npx --yes create-next-app@latest app --ts --app --no-eslint --no-tailwind \
    --src-dir --import-alias "@/*" --use-npm --no-turbopack --yes
```
| Flag | Meaning |
|---|---|
| `--ts` | TypeScript |
| `--app` | App Router (`src/app/...`) |
| `--src-dir` | code lives in `app/src` |
| `--no-eslint --no-tailwind` | keep it minimal; we wrote our own CSS |

Then we:
* set `output: "export"` and `trailingSlash: true` in `app/next.config.ts`, so `next build` writes **plain HTML/CSS/JS into `app/out/`**, which any S3 bucket can host;
* wrote the pages (`src/app/page.tsx` for the overview, `src/app/dashboard/page.tsx` for the live dashboard);
* added `public/env.json`, which the deploy step replaces per environment (dev, staging or prod) at deploy time.

Local commands (the same ones CI runs):
```bash
cd app
npm install                 # install dependencies (CI uses `npm ci`, a clean, exact install from package-lock.json)
npm run dev                 # local dev server on http://localhost:3000
npm run typecheck           # next typegen && tsc --noEmit: TypeScript type check
npm test                    # node --test: unit tests for src/lib/format.ts
npm run build               # next build: static export into app/out/
npm run test:build          # checks out/ has index.html, dashboard/, 404.html, env.json
npm audit --omit=dev --audit-level=critical   # DevSecOps: fail if a critical vulnerability exists
cd ..
```

---

## 4. Terraform remote state bucket (AWS CLI)

Terraform stores what it created in a **state file**. We keep it in S3, not on a laptop, so it isn't lost and the team shares one copy.
Terraform can't create the bucket it stores its own state in, so we create it once with the CLI:

```bash
B=deployflow-tfstate-251929332238
aws s3api create-bucket --bucket $B --region ap-south-1 \
    --create-bucket-configuration LocationConstraint=ap-south-1          # bucket in Mumbai
aws s3api put-bucket-versioning --bucket $B \
    --versioning-configuration Status=Enabled                            # keep every old state version (undo)
aws s3api put-bucket-encryption --bucket $B --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'   # encrypt at rest
aws s3api put-public-access-block --bucket $B --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true  # never public
aws s3api get-bucket-versioning --bucket $B                              # verify: "Status": "Enabled"
```

`infra/versions.tf` points the backend at this bucket with `use_lockfile = true`. That's S3 native locking: two people can't run `apply` at the same time, and no DynamoDB lock table is needed.

---

## 5. Infrastructure as Code (Terraform)

### Files in `infra/`
| File | Creates |
|---|---|
| `versions.tf` | provider versions, S3 backend, default tags |
| `variables.tf` | region, environments `["dev","staging","prod"]`, GitHub repo, email, `use_cloudfront` switch |
| `main.tf` | calls `modules/static-site` **3 times** with `for_each`, one per environment |
| `modules/static-site/` | S3 bucket with encryption, versioning, lifecycle and policy; **S3 static website** or **CloudFront + OAC** depending on `use_cloudfront` |
| `github.tf` | GitHub OIDC trust, releases bucket, **build role** and **one deploy role per environment** |
| `notifications.tf` | KMS key and encrypted SNS topic with email subscription |
| `dashboard.tf` | DynamoDB table, 2 Lambdas, HTTP API Gateway, 5-minute EventBridge schedule, CloudWatch alarms and dashboard |
| `outputs.tf` | URLs, bucket names, role ARNs, API URL |

### Commands
```bash
cd infra
terraform fmt -recursive          # auto-format all .tf files
terraform init                    # download providers (aws, archive), connect to the S3 backend
terraform validate                # syntax and reference check
terraform plan -out=deployflow.tfplan   # dry run: shows what will be created/changed/destroyed
terraform apply deployflow.tfplan       # create everything in AWS
terraform output                  # print URLs, ARNs, names
terraform output -raw api_url     # a single value, usable in scripts
terraform state list              # every resource Terraform manages
cd ..
```

### ⚠️ What happened with CloudFront (good viva talking point)
The first `terraform apply` failed with:
```
AccessDenied: Your account must be verified before you can add new CloudFront resources.
```
New AWS accounts need AWS Support to verify them before CloudFront can be used. Our exam deadline was too close to wait, so we:
1. made CloudFront a **switch** (`use_cloudfront`, default `false`) in the site module;
2. serve each environment from an **S3 static website endpoint** for now;
3. kept the full CloudFront setup (OAC, private bucket, HTTPS redirect, security headers, edge rewrite function, cache invalidation) in code, ready to switch on (see §11).

That's the benefit of IaC: changing hosting is one variable, not a rebuild.

Current outputs:
```
site_urls = {
  dev     = "http://deployflow-dev-site-251929332238.s3-website.ap-south-1.amazonaws.com"
  staging = "http://deployflow-staging-site-251929332238.s3-website.ap-south-1.amazonaws.com"
  prod    = "http://deployflow-prod-site-251929332238.s3-website.ap-south-1.amazonaws.com"
}
api_url = "https://yuot4mzxvf.execute-api.ap-south-1.amazonaws.com/status"
```

---

## 6. Put the code on GitHub

```bash
cd ~/dev/endsem_devops
git init -b main                         # new repo, default branch main
git add -A                               # stage every file (.gitignore excludes node_modules, out, .terraform, state)
git commit -m "DeployFlow: Next.js site, Terraform infra, ..."
gh repo create Tez2213/deployflow --public --source . --remote origin \
    --description "DeployFlow: multi-environment CI/CD ..."   # create the GitHub repo and add it as "origin"
git push -u origin main                  # upload; also triggers the pipeline
```

Note: `create-next-app` had created its own `.git` inside `app/`. We removed it (`git rm --cached -f app && rm -rf app/.git`) so the project is one repository.

---

## 7. Connect GitHub Actions to AWS without keys (OIDC)

```bash
aws iam list-open-id-connect-providers          # the GitHub OIDC provider already existed in the account
aws iam get-open-id-connect-provider --open-id-connect-provider-arn \
    arn:aws:iam::251929332238:oidc-provider/token.actions.githubusercontent.com   # audience = sts.amazonaws.com
gh api repos/Tez2213/deployflow/actions/oidc/customization/sub   # the "sub" format GitHub puts in tokens
```

How it works: every workflow job asks GitHub for a signed token. AWS STS checks the signature and the token's **`sub` claim**, then returns 1-hour credentials for one role:

| IAM role | Trusted only when the token's `sub` is | Can do |
|---|---|---|
| `deployflow-gha-build` | `repo:…/deployflow:ref:refs/heads/main` | upload releases, record builds |
| `deployflow-gha-deploy-dev` | `repo:…/deployflow:environment:dev` | write **only** the dev bucket and dev records |
| `deployflow-gha-deploy-staging` | `…:environment:staging` | **only** staging |
| `deployflow-gha-deploy-prod` | `…:environment:prod` | **only** prod |

**Problem we hit:** the first run failed with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. The repo uses GitHub's newer **immutable subject** format, `repo:Tez2213@178496036/deployflow@1495211341:...`, which includes the numeric owner and repo IDs. We added that format to the trust policy (`github_immutable_subject` variable) and re-applied:
```bash
cd infra && terraform apply -auto-approve && cd ..
```

---

## 8. GitHub Environments, the approval gate and variables

```bash
R=Tez2213/deployflow
UID_=$(gh api users/Tez2213 --jq .id)                    # numeric user id for the reviewer
gh api -X PUT repos/$R/environments/dev                  # create environment "dev"
gh api -X PUT repos/$R/environments/staging              # create environment "staging"
gh api -X PUT repos/$R/environments/prod --input - <<EOF # "prod" with a REQUIRED REVIEWER = approval gate
{"reviewers":[{"type":"User","id":$UID_}],"prevent_self_review":false,
 "deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
EOF
gh api -X POST repos/$R/environments/prod/deployment-branch-policies -f name=main -f type=branch  # only main can reach prod
```

Variables (not secrets: these are names and ARNs; no key or password is stored in GitHub):
```bash
cd infra
gh variable set AWS_REGION        -R $R -b ap-south-1
gh variable set BUILD_ROLE_ARN    -R $R -b "$(terraform output -raw gha_build_role_arn)"
gh variable set RELEASES_BUCKET   -R $R -b "$(terraform output -raw releases_bucket)"
gh variable set DEPLOYMENTS_TABLE -R $R -b "$(terraform output -raw deployments_table)"
gh variable set SNS_TOPIC_ARN     -R $R -b "$(terraform output -raw sns_topic_arn)"
gh variable set API_URL           -R $R -b "https://yuot4mzxvf.execute-api.ap-south-1.amazonaws.com"
for e in dev staging prod; do                                  # per-environment variables
  gh variable set AWS_ROLE_ARN -R $R -e $e -b "$(terraform output -json gha_deploy_role_arns | jq -r .$e)"
  gh variable set BUCKET       -R $R -e $e -b "$(terraform output -json bucket_names | jq -r .$e)"
  gh variable set SITE_URL     -R $R -e $e -b "$(terraform output -json site_urls | jq -r .$e)"
done
gh variable list -R $R                  # check repo variables
gh variable list -R $R -e prod          # check one environment
cd ..
```

---

## 9. The CI/CD pipeline (`.github/workflows/`)

| File | Purpose |
|---|---|
| `deploy.yml` | main pipeline, runs on every push to `main` |
| `_deploy.yml` | **reusable** deploy job, the same steps for all three environments |
| `rollback.yml` | manual rollback button (Actions tab, then **Run workflow**) |

**Stages of `deploy.yml`:**
1. **Build & Test:** `npm ci`, then `npm audit`, typecheck, unit tests, `next build`, post-build tests, `scripts/package-release.sh`. The result is uploaded as an **immutable release** to `s3://deployflow-releases-…/releases/r<run>-<sha>/` and the build result is written to DynamoDB.
2. **Deploy dev:** `scripts/deploy.sh deploy dev <release>`
3. **Deploy staging:** the same, then an SNS email: "waiting for PROD approval".
4. **Deploy prod:** the job waits on the `prod` environment until a reviewer approves, then deploys.

**What `scripts/deploy.sh` does in every environment:**
1. downloads the release from the releases bucket;
2. writes `env.json` (environment name, release, commit, API URL). The build is identical everywhere; only this file changes;
3. `aws s3 sync` twice: hashed assets get `Cache-Control: max-age=31536000, immutable`, while HTML/JSON/TXT get `no-cache`;
4. CloudFront invalidation, when CloudFront is on;
5. **health check:** the live `env.json` must show the new release, and `/` and `/dashboard/` must return 200 (up to 8 tries);
6. writes the result to DynamoDB;
7. **if unhealthy:** finds the last `SUCCEEDED` release in DynamoDB, **redeploys it automatically**, emails via SNS, and fails the job so later stages never run.

Commands used to push and watch:
```bash
git add -A && git commit -m "..." && git push                  # every push starts the pipeline
gh run list -R Tez2213/deployflow -L 5                         # recent runs
gh run watch <run-id> -R Tez2213/deployflow                    # live view of one run
gh run view  <run-id> -R Tez2213/deployflow --log              # full logs
gh run view  <run-id> -R Tez2213/deployflow --log | grep -E "==>|health check|!!!"   # just the deploy highlights
```

Problem we hit: `Cannot find name 'LayoutProps'` in CI. That type is generated by Next.js, so the typecheck script became `next typegen && tsc --noEmit`.

---

## 10. Verify and operate

### Approve production
* **Browser:** GitHub repo, then **Actions**, the waiting run, **Review deployments**, tick `prod`, **Approve and deploy**.
* **CLI:**
```bash
RUN=$(gh run list -R Tez2213/deployflow -L 1 --json databaseId --jq '.[0].databaseId')
gh api repos/Tez2213/deployflow/actions/runs/$RUN/pending_deployments \
   -X POST -F "environment_ids[]=30611160104" -f state=approved -f comment="Staging verified"
```
(`30611160104` is the id of the `prod` environment: `gh api repos/Tez2213/deployflow/environments --jq '.environments[]|"\(.name) \(.id)"'`)

### Check the sites and the API
```bash
for e in dev staging prod; do
  curl -s http://deployflow-$e-site-251929332238.s3-website.ap-south-1.amazonaws.com/env.json; echo
done
curl -s https://yuot4mzxvf.execute-api.ap-south-1.amazonaws.com/status | jq '.pipeline.stages'
```

### Monitoring commands
```bash
aws lambda invoke --function-name deployflow-healthcheck /dev/stdout        # run the health check now
aws logs tail /aws/lambda/deployflow-healthcheck --since 30m                # its logs
aws logs tail /aws/lambda/deployflow-api --since 30m --follow               # dashboard API logs
aws cloudwatch get-metric-statistics --namespace DeployFlow --metric-name Availability \
   --dimensions Name=Environment,Value=prod --statistics Average --period 300 \
   --start-time $(date -u -v-1H +%Y-%m-%dT%H:%M:%SZ) --end-time $(date -u +%Y-%m-%dT%H:%M:%SZ)
aws cloudwatch describe-alarms --alarm-name-prefix deployflow --query 'MetricAlarms[].[AlarmName,StateValue]' --output table
aws dynamodb query --table-name deployflow-deployments --key-condition-expression "env = :e" \
   --expression-attribute-values '{":e":{"S":"prod"}}' --no-scan-index-forward --max-items 5   # prod deploy history
aws s3 ls s3://deployflow-releases-251929332238/releases/                    # all stored releases
aws sns list-subscriptions-by-topic --topic-arn arn:aws:sns:ap-south-1:251929332238:deployflow-notifications
```
CloudWatch dashboard: `https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1#dashboards/dashboard/DeployFlow`

### Rollback
**Automatic (demo):** make one environment fail on purpose.
```bash
echo '{ "failHealthCheckIn": ["staging"] }' > chaos.json
git commit -am "demo: simulate failed staging health check" && git push
# dev succeeds, then staging fails its check, the previous release is restored, the job turns red,
# prod is never reached and SNS sends an email.
echo '{ "failHealthCheckIn": [] }' > chaos.json
git commit -am "fix: restore healthy release" && git push       # the pipeline goes green again
```
**Manual:**
```bash
gh workflow run rollback.yml -R Tez2213/deployflow -f environment=prod                       # back to previous good release
gh workflow run rollback.yml -R Tez2213/deployflow -f environment=dev -f release_id=r3-a2b85d3   # or to a specific release
```

---

## 11. Switch on CloudFront (after AWS verifies the account)

Open a support case: **Support → Create case → Account and billing → Account → Activation**, asking for "CloudFront account verification for account 251929332238". After AWS confirms:
```bash
cd infra
terraform apply -var use_cloudfront=true        # private buckets + OAC + CloudFront + HTTPS + security headers
for e in dev staging prod; do
  gh variable set SITE_URL        -R Tez2213/deployflow -e $e -b "$(terraform output -json site_urls | jq -r .$e)"
  gh variable set DISTRIBUTION_ID -R Tez2213/deployflow -e $e -b "$(terraform output -json distribution_ids | jq -r .$e)"
done
gh workflow run deploy.yml -R Tez2213/deployflow  # redeploy; deploy.sh now also runs the CloudFront invalidation
```
Set `use_cloudfront` default to `true` in `variables.tf` afterwards, so the code matches what's deployed.

---

## 12. Clean up after the exam (avoid charges)

```bash
cd infra && terraform destroy                     # removes every resource Terraform created
aws s3 rb s3://deployflow-tfstate-251929332238 --force   # state bucket (made by CLI, so remove by CLI)
aws iam delete-access-key --user-name TejasviIAM --access-key-id AKIA****************   # or delete in the console
```

---

## Problems we hit and how we fixed them

| # | Error | Cause | Fix |
|---|---|---|---|
| 1 | `InvalidClientTokenId` | old/invalid keys on the laptop | new access key, named profile `deployflow` |
| 2 | `Your account must be verified before you can add new CloudFront resources` | new AWS account restriction | `use_cloudfront` switch, S3 website hosting, support case |
| 3 | `Not authorized to perform sts:AssumeRoleWithWebIdentity` | GitHub's immutable OIDC `sub` format | added the immutable subject to the trust policies |
| 4 | `Cannot find name 'LayoutProps'` | Next.js route types are generated, not committed | `next typegen` before `tsc` |
