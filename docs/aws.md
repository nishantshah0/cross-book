# Running on AWS

CrossBook's container runs on AWS in us-east-2. Everything is defined in Terraform under [`infra/`](../infra/).

## Architecture

```
your IP ──:8080──▶ ECS Fargate task ──────────:5432──────────▶ RDS PostgreSQL 17
                   ARM (Graviton), 0.25 vCPU, 1 GB              db.t4g.micro, 20 GB gp3, encrypted
                   public subnet, public IP                     private subnets, no route out
                   security group: allowed_cidr only            security group: the task only
                        │
                        ├── pulls the image from ECR
                        ├── reads DB_PASSWORD from SSM Parameter Store at start
                        └── writes logs to CloudWatch Logs ──▶ dashboard, alarms ──▶ SNS email
```

| Service | What it does here |
| --- | --- |
| Amazon ECR | Holds the images; keeps the last 10 and scans each push |
| Amazon ECS on Fargate | Runs one task of the app on ARM, which is about 20% cheaper than x86 |
| Amazon RDS for PostgreSQL | The database; Flyway migrates it when the app starts |
| SSM Parameter Store | The database password as a SecureString. Terraform generates it, and ECS injects it into the container |
| Amazon CloudWatch | Logs (7 days), a dashboard (task CPU and memory, Postgres CPU, connections, write latency, recent errors), and two alarms: no task for 5 minutes, and memory above 85% |
| Amazon SNS | Emails the alarms |
| AWS Budgets | Emails at 50%, 80% and 100% of $30 a month, counting usage before credits so the alert still fires while credits pay the bill |
| Amazon VPC | Two public subnets for the task and two private subnets for the database, with an internet gateway and no NAT gateway |

## Design choices

- **No NAT gateway.** A NAT gateway costs about $33 a month before data. The task runs in a public subnet with a public IP so it can reach ECR and CloudWatch, and its security group only accepts the IP in `allowed_cidr`.
- **No load balancer.** An ALB would add about $18–20 a month for a stable DNS name. Without one, the task's IP changes on each deploy, and `infra/smoke-test.sh` looks it up.
- **One task, stopped before the next starts.** CrossBook runs one matcher thread per stock and rebuilds its books from Postgres on start. The service uses `minimumHealthyPercent=0` and `maximumPercent=100`, so two matchers never share the database during a deploy. The cost is a minute or two of downtime per deploy.
- **Deploys run from a laptop, not CI.** This account is on AWS's new-experience Free plan, whose managed service control policy denies `iam:*Provider*`. That rules out a GitHub OIDC provider. Long-lived AWS keys in GitHub were the other option and were rejected. `infra/deploy.sh` builds `linux/arm64`, pushes a tag named after the commit, registers a task definition revision and waits for the service to settle. GitHub Actions still runs the tests on every push.
- **The password is never in the repo.** It is in SSM and in the local Terraform state, and both `*.tfstate` and `*.tfvars` are gitignored.

## Cost

Prices for us-east-2, from the AWS Price List API in December 2026, assuming it runs around the clock (730 hours):

| Item | Per month |
| --- | --- |
| RDS db.t4g.micro, Single-AZ ($0.016/h) | $11.68 |
| RDS gp3 storage, 20 GB ($0.115/GB) | $2.30 |
| Fargate ARM, 0.25 vCPU ($0.03238/vCPU-h) | $5.91 |
| Fargate ARM, 1 GB ($0.00356/GB-h) | $2.60 |
| Public IPv4 for the task ($0.005/h) | $3.65 |
| ECR storage | < $0.30 |
| CloudWatch, SSM, SNS, Budgets | within the free tier |
| **Total** | **≈ $26.50** |

## Deploy, test, tear down

```bash
cd infra
cp terraform.tfvars.example terraform.tfvars   # allowed_cidr = your IP/32, alert_email
terraform init
terraform apply -target=aws_budgets_budget.monthly   # the budget, before anything billable
terraform apply -target=aws_ecr_repository.app       # a repository to push to
./deploy.sh --push-only                              # the first image
terraform apply                                      # everything else; the service starts on that image
./deploy.sh                                          # later deploys: build, push, roll the service
./smoke-test.sh ../docs/aws-smoke-test.txt
terraform destroy                                    # removes all of it, including images and the database
```

AWS emails a confirmation link for the alarm subscription, and alarms only arrive after you click it.
