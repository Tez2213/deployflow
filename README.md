# DeployFlow

Automated multi-environment CI/CD for a static Next.js website on AWS.

**GitHub Actions → S3 (CloudFront-ready) across dev → staging → approval → prod**, provisioned with Terraform, with a live dashboard (API Gateway + Lambda) that shows real workflow, build, deployment and CloudWatch data.

| Folder | What's inside |
|---|---|
| `app/` | Next.js 16 site (static export) + live dashboard page + tests |
| `infra/` | Terraform: S3, CloudFront (toggle), IAM + GitHub OIDC, Lambda, API Gateway, DynamoDB, SNS, KMS, EventBridge, CloudWatch |
| `lambda/` | `api` (dashboard data) and `healthcheck` (5-minute probe → CloudWatch metrics) |
| `.github/workflows/` | CI/CD pipeline, reusable deploy job, manual rollback |
| `scripts/` | `package-release.sh` (build → release), `deploy.sh` (deploy, health check, rollback) |
| `chaos.json` | Fault injection switch to demonstrate automatic rollback |
| `docs/` | Build steps, viva preparation, team guide |

Start with [docs/BUILD_STEPS.md](docs/BUILD_STEPS.md).
