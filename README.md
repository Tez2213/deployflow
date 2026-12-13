# DeployFlow

Automated multi-environment CI/CD for a static Next.js website on AWS.

**GitHub → CodePipeline → CodeBuild → S3 + CloudFront (dev → staging → approval → prod)**, all provisioned with Terraform, with a live dashboard (API Gateway + Lambda) that shows real pipeline, build, deployment and CloudWatch data.

| Folder | What's inside |
|---|---|
| `app/` | Next.js 16 site (static export) + live dashboard page + tests |
| `infra/` | Terraform: S3, CloudFront, CodePipeline, CodeBuild, IAM, Lambda, API Gateway, DynamoDB, SNS, EventBridge, CloudWatch |
| `lambda/` | `api` (dashboard data) and `healthcheck` (5-minute probe → CloudWatch metrics) |
| `buildspecs/` | CodeBuild instructions for the build stage and the deploy stages |
| `scripts/` | `package-release.sh`, `deploy.sh`, `rollback.sh`, `approve.sh` |
| `chaos.json` | Fault injection switch to demonstrate automatic rollback |
| `docs/` | Build steps, viva preparation, team guide |

Start with [docs/BUILD_STEPS.md](docs/BUILD_STEPS.md).
