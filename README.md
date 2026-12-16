# Terraform-EKS-Migration

Migrating a containerised web app from **AWS ECS (Fargate)** to **Amazon EKS**, using Terraform for infrastructure, Helm for deployment, and Argo Rollouts with Prometheus to gate a canary release.

Everything runs locally against [Floci](https://floci.io), a free open-source AWS emulator, so no AWS account is needed and nothing costs money.

## Status

| Phase | Description | Status |
|-------|-------------|--------|
| 1 | ECS Fargate baseline (Terraform, ECR, ALB, private subnets) | Done |
| 2 | EKS infrastructure with Terraform (VPC, EKS, IAM, staging namespace) | Planned |
| 3 | Deploy the app with Helm (resource requests, health probes) | Planned |
| 4 | Argo Rollouts canary gated by Prometheus error rate | Planned |
| 5 | Failure proof: bad release auto-aborts, node drain under traffic | Planned |

## Architecture (Phase 1: ECS baseline)

```
Internet
   |
   v
Application Load Balancer  (public subnets, 2 AZs)
   |
   v
ECS Fargate service, 2 tasks  (private subnets)
   |
   +--> NAT gateway (public subnet) --> image pulled from ECR
```

- **VPC** with 2 public and 2 private subnets across 2 availability zones
- **Internet gateway** for the public subnets, a single **NAT gateway** for private egress
- **ALB** in the public subnets, forwarding HTTP port 80 to an IP target group
- **ECS cluster and Fargate service** (2 tasks) running in private subnets with no public IPs
- **ECR repository** holding the app image
- **Security groups**: the task security group only accepts traffic from the ALB security group

## Repository layout

```
Terraform-EKS-Migration/
  Dockerfile            # nginx:alpine serving index.html
  index.html            # the demo page
  compose.yaml          # runs the Floci AWS emulator
  modules/
    network/            # reusable module: VPC, subnets, NAT, ALB
      vpc.tf
      alb.tf
      variables.tf
      outputs.tf
  ecs/
    main.tf             # provider (pointed at Floci), ECR, ECS, task security group
```

The VPC and ALB live in their own module so the same VPC code can be reused for EKS in Phase 2.

## Prerequisites

- Docker (Docker Desktop on macOS)
- Terraform 1.x
- AWS CLI v2 (used only against the local emulator)

## Run the ECS baseline

### 1. Start Floci
```bash
docker compose up -d
```
Floci listens on `localhost:4566`. The Terraform provider in `ecs/main.tf` points at it with dummy credentials, so no real AWS access is used.

### 2. Set dummy credentials in your shell
```bash
export AWS_ACCESS_KEY_ID=test
export AWS_SECRET_ACCESS_KEY=test
export AWS_DEFAULT_REGION=us-east-1
```

### 3. Create the ECR repository first
```bash
cd ecs
terraform init
terraform apply -target=aws_ecr_repository.app
```

### 4. Build and push the image
```bash
cd ..
aws --endpoint-url http://localhost:4566 ecr get-login-password \
  | docker login --username AWS --password-stdin 000000000000.dkr.ecr.us-east-1.localhost:4566

docker build -t simple-page .
docker tag simple-page:latest 000000000000.dkr.ecr.us-east-1.localhost:4566/simple-page:latest
docker push 000000000000.dkr.ecr.us-east-1.localhost:4566/simple-page:latest
```

### 5. Apply everything else
```bash
cd ecs
terraform apply
```

### 6. Verify
```bash
curl "$(terraform output -raw alb_url)"
```
You should get the "Hello from Docker" page. To check target health:
```bash
aws --endpoint-url http://localhost:4566 elbv2 describe-target-groups
aws --endpoint-url http://localhost:4566 elbv2 describe-target-health --target-group-arn <target-group-arn>
```

## Baseline results ("before" state)

| Check | Result |
|-------|--------|
| `terraform apply` | 25 resources created |
| ALB creation time | about 1 minute (the slowest resource) |
| ECS tasks | 2 running in private subnets |
| Target group health | both targets `healthy` |
| `curl` on the ALB URL | returns the page |

These are the reference numbers for comparison after the migration.

## Clean up

```bash
cd ecs
terraform destroy
cd ..
docker compose down
```

## Notes and gotchas

- **Do not restart Floci mid-project.** Some state survives a restart (the ECR registry runs as its own container) and some does not, which leaves Terraform state out of sync. If that happens, either run `terraform import aws_ecr_repository.app simple-page` or `terraform destroy` and apply again.
- **Create ECR before the rest.** The ECS service needs the image to exist, which is why step 3 uses `-target`.
- **Floci is not a perfect AWS replica.** It proves the Terraform structure and the wiring, but not real-AWS behaviour such as NAT routing or ALB health-check timing.
- **Never commit** `.terraform/`, `*.tfstate*`, or Floci's `data/` folder. Keep `.terraform.lock.hcl` in git.

## Roadmap

1. **EKS with Terraform:** reuse `modules/network`, add the EKS cluster, a managed node group of 2 or more nodes, IAM roles, and a `staging` namespace.
2. **Helm chart:** Deployment, Service and Ingress with CPU and memory requests and limits, plus readiness and liveness probes.
3. **Argo Rollouts and Prometheus:** replace the Deployment with a Rollout using a canary strategy, and an AnalysisTemplate that queries Prometheus for the HTTP error rate.
4. **Prove it:** release a version that returns errors and capture the rollout abort, then drain a node under synthetic traffic. Record the error rate and recovery time for both.

## References

- [Terraform EKS guide](https://developer.hashicorp.com/terraform/tutorials/kubernetes/eks)
- [Argo Rollouts analysis](https://argo-rollouts.readthedocs.io/en/stable/features/analysis/)
- [Floci](https://floci.io)