# Terraform EKS Cluster

A small, self-contained Terraform project that provisions a production-style
**Amazon EKS (Kubernetes) cluster** together with its own **VPC**, subnets, NAT
gateway and managed worker nodes.

The goal is a reproducible, minimal starting point for learning and experimenting
with EKS: no manual clicking in the AWS console, everything is described in code
and can be created and destroyed with a few commands.

---

## Table of contents

- [Purpose](#purpose)
- [What gets created](#what-gets-created)
- [Technologies used](#technologies-used)
- [Repository layout](#repository-layout)
- [Prerequisites](#prerequisites)
- [Setup](#setup)
- [Deploy](#deploy)
- [Connect to the cluster](#connect-to-the-cluster)
- [Verify the deployment](#verify-the-deployment)
- [Configuration](#configuration)
- [Outcomes](#outcomes)
- [Cost warning](#cost-warning)
- [Destroy everything](#destroy-everything)
- [Troubleshooting](#troubleshooting)

---

## Purpose

This project was built as a hands-on DevOps exercise with the following goals:

- Learn how to compose public Terraform modules instead of writing raw resources.
- Understand the networking requirements of an EKS cluster (VPC, private/public
  subnets, route tables, NAT gateway, Kubernetes subnet tags).
- Provision a working, kubeconfig-ready Kubernetes cluster entirely from code.
- Practice the full lifecycle: `init` → `plan` → `apply` → verify → `destroy`.

It is intentionally **not** production-hardened (local state, public API
endpoint, single NAT gateway) so that it stays cheap and easy to reason about
while learning. See [Outcomes](#outcomes) for what it does and does not cover.

---

## What gets created

```
AWS (us-east-1)
│
├── VPC  10.0.0.0/16
│   ├── 3 private subnets   10.0.1.0/24, 10.0.2.0/24, 10.0.3.0/24
│   ├── 3 public subnets    10.0.4.0/24, 10.0.5.0/24, 10.0.6.0/24
│   ├── Internet gateway + route tables
│   └── 1 NAT gateway (shared by all private subnets)
│
└── EKS cluster  app-eks-cluster  (Kubernetes 1.37)
    ├── Control plane (public API endpoint enabled)
    ├── Managed node group "dev"
    │   ├── 3 × t3.medium  (min 1 / desired 3 / max 3)
    │   └── OS: Amazon Linux 2023 (AL2023_x86_64_STANDARD)
    └── Cluster creator granted admin access
```

The EKS control plane and all worker nodes run inside the **private** subnets.
The Kubernetes API endpoint is reachable publicly so you can manage the cluster
from your machine.

Subnets are tagged for the AWS load balancer controller / EKS integration:

| Subnet type | Tags |
|---|---|
| Public | `kubernetes.io/cluster/app-eks-cluster=shared`, `kubernetes.io/role/elb=1` |
| Private | `kubernetes.io/cluster/app-eks-cluster=shared`, `kubernetes.io/role/internal-elb=1` |

---

## Technologies used

| Technology | Version / Detail | Role |
|---|---|---|
| [Terraform](https://developer.hashicorp.com/terraform) | tested with `1.16.6` | Infrastructure as Code tool |
| [AWS provider](https://registry.terraform.io/providers/hashicorp/aws) | pinned `6.67.0` | Talks to AWS |
| [`terraform-aws-modules/vpc/aws`](https://registry.terraform.io/modules/terraform-aws-modules/vpc/aws) | `6.7.3` | Creates VPC, subnets, NAT, routing |
| [`terraform-aws-modules/eks/aws`](https://registry.terraform.io/modules/terraform-aws-modules/eks/aws) | `21.29.0` | Creates the EKS cluster and node group |
| Amazon EKS | Kubernetes `1.37` | Managed Kubernetes control plane |
| Amazon Linux 2023 | `AL2023_x86_64_STANDARD` | Node operating system |
| [AWS CLI v2](https://aws.amazon.com/cli/) | any recent version | Credentials + `aws eks update-kubeconfig` |
| [kubectl](https://kubernetes.io/docs/tasks/tools/) | any version compatible with K8s 1.37 | Interact with the cluster |

Provider versions are locked in `.terraform.lock.hcl` for reproducibility.

---

## Repository layout

| File | Description |
|---|---|
| `providers.tf` | Terraform block and AWS provider version constraint. |
| `vpc.tf` | AWS provider region, input variables, and the VPC module. |
| `eks.tf` | The EKS module and its managed node group definition. |
| `terraform.tfvars` | Values for the VPC and subnet CIDR variables. |
| `.terraform.lock.hcl` | Locked provider versions (commit this). |
| `.terraform/` | Downloaded modules/providers — generated, not committed. |
| `terraform.tfstate` | Local state file — generated, **do not commit**. |

> **Note:** `*.tfvars` and `*.tfstate*` are listed in `.gitignore`. The
> `terraform.tfvars` in this repo is therefore a local file — if you clone the
> project fresh, recreate it using [Configuration](#configuration).

---

## Prerequisites

You need the following installed and configured **before** running Terraform:

1. **Terraform** (`>= 1.5` works, `1.16+` recommended)

   ```bash
   terraform version
   ```

2. **AWS CLI v2**

   ```bash
   aws --version
   ```

3. **kubectl** (to talk to the cluster after it is created)

   ```bash
   kubectl version --client
   ```

4. **An AWS account with permissions** to create VPCs, subnets, NAT gateways,
   IAM roles/policies, EKS clusters and EC2 instances. For a learning account,
   an administrator role is the simplest option.

5. **AWS credentials configured locally.** Either:

   ```bash
   aws configure
   # AWS Access Key ID / Secret Access Key / region
   ```

   or environment variables:

   ```bash
   export AWS_ACCESS_KEY_ID="..."
   export AWS_SECRET_ACCESS_KEY="..."
   export AWS_REGION="us-east-1"
   ```

   Verify they work:

   ```bash
   aws sts get-caller-identity
   ```

> Make sure the credentials belong to the account and region you expect.
> This project hardcodes the region to **`us-east-1`** (see `vpc.tf`).

---

## Setup

1. **Clone the repository**

   ```bash
   git clone <your-repo-url>
   cd terraform-eks
   ```

2. **Create `terraform.tfvars`** (it is gitignored, so it may not exist after a
   clone). Create it with:

   ```hcl
   vpc_cidr_block             = "10.0.0.0/16"
   private_subnet_cidr_blocks = ["10.0.1.0/24", "10.0.2.0/24", "10.0.3.0/24"]
   public_subnet_cidr_blocks  = ["10.0.4.0/24", "10.0.5.0/24", "10.0.6.0/24"]
   ```

3. **Initialize Terraform** — downloads providers and modules, and creates
   `.terraform.lock.hcl` if missing:

   ```bash
   terraform init
   ```

4. **(Optional) Format and validate**

   ```bash
   terraform fmt      # rewrites .tf files into canonical style
   terraform validate
   ```

---

## Deploy

1. **Preview the changes** — always review the plan before applying:

   ```bash
   terraform plan
   ```

   Expect roughly **50–70 resources** to be created (VPC, subnets, route
   tables, NAT gateway, IAM roles, EKS cluster, node group, etc.).

2. **Apply** — creates the infrastructure. EKS takes **~10–20 minutes**:

   ```bash
   terraform apply
   ```

   Type `yes` when prompted. You can also use `terraform apply -auto-approve`
   to skip the confirmation (not recommended while learning).

3. **Inspect the cluster details** (the root config does not define `output`
   blocks, so read the values you need directly from AWS):

   ```bash
   aws eks describe-cluster \
     --name app-eks-cluster \
     --region us-east-1 \
     --query 'cluster.{endpoint:endpoint,version:version,status:status}'
   ```

   The module also exports values like `cluster_endpoint` and
   `cluster_certificate_authority_data`, which you can expose by adding custom
   `output` blocks to the root configuration.

---

## Connect to the cluster

EKS does not write a kubeconfig automatically. Generate one with the AWS CLI:

```bash
aws eks update-kubeconfig \
  --region us-east-1 \
  --name app-eks-cluster
```

This adds (or updates) a context in `~/.kube/config`. Confirm you are pointed at
the right cluster:

```bash
kubectl config current-context
# arn:aws:eks:us-east-1:<account-id>:cluster/app-eks-cluster
```

---

## Verify the deployment

```bash
# Cluster info
kubectl cluster-info

# Nodes should show 3 "Ready" t3.medium instances
kubectl get nodes -o wide

# System pods (CoreDNS, kube-proxy, VPC CNI, etc.)
kubectl get pods -A

# Managed node group status
aws eks list-nodegroups --cluster-name app-eks-cluster --region us-east-1
```

A healthy result looks like:

```
NAME                          STATUS   ROLES    AGE   VERSION
ip-10-0-1-x.ec2.internal      Ready    <none>   5m    v1.37.x
ip-10-0-2-x.ec2.internal      Ready    <none>   5m    v1.37.x
ip-10-0-3-x.ec2.internal      Ready    <none>   5m    v1.37.x
```

Optional smoke test — deploy something and clean it up:

```bash
kubectl create deployment hello --image=nginx
kubectl expose deployment hello --port=80 --type=LoadBalancer
kubectl get svc hello -w
# once an EXTERNAL-IP appears, open it in a browser, then:
kubectl delete deployment hello
kubectl delete svc hello
```

> The `LoadBalancer` service will provision an AWS ELB in the **public**
> subnets. Delete it when done so it doesn't keep costing money.

---

## Configuration

Values are driven by variables declared in `vpc.tf` and set in
`terraform.tfvars`:

| Variable | Type | Example | Meaning |
|---|---|---|---|
| `vpc_cidr_block` | string | `10.0.0.0/16` | Address range for the VPC |
| `private_subnet_cidr_blocks` | list(string) | `["10.0.1.0/24", ...]` | Private subnets (EKS nodes live here) |
| `public_subnet_cidr_blocks` | list(string) | `["10.0.4.0/24", ...]` | Public subnets (load balancers, NAT) |

Settings that are currently hardcoded and where to change them:

| Setting | Value | File |
|---|---|---|
| AWS region | `us-east-1` | `vpc.tf` (provider block) |
| Cluster name | `app-eks-cluster` | `eks.tf` |
| Kubernetes version | `1.37` | `eks.tf` |
| Node instance type | `t3.medium` | `eks.tf` (`eks_managed_node_groups.dev`) |
| Node counts | min 1 / desired 3 / max 3 | `eks.tf` |
| NAT gateway mode | single NAT | `vpc.tf` (`single_nat_gateway = true`) |

To reduce cost while testing, set `desired_size = 1` in `eks.tf`.

---

## Outcomes

After a successful `terraform apply` you will have:

- ✅ A working VPC with public/private subnets, routing and a NAT gateway.
- ✅ A running EKS cluster (`app-eks-cluster`) on Kubernetes 1.37.
- ✅ Three managed `t3.medium` worker nodes registered and `Ready`.
- ✅ A local kubeconfig context so `kubectl` can manage the cluster.
- ✅ Subnet tags ready for AWS load balancers / ingress controllers.
- ✅ A fully codified environment you can recreate or destroy on demand.

What this project deliberately leaves out (good next steps):

- Remote state backend (S3 + DynamoDB or S3 native locking) instead of local
  `terraform.tfstate`.
- Private-only API endpoint with bastion/VPN access.
- Multiple NAT gateways for high availability (one per AZ).
- IAM Roles for Service Accounts (IRSA) for application permissions.
- Cluster add-ons beyond the defaults (AWS Load Balancer Controller, metrics
  server, autoscaling) and workload manifests / Helm charts.
- CI/CD, linting (`tflint`, `checkov`) and tests.

---

## Cost warning

This stack **costs real money while it exists**. Approximate US-East-1 prices:

| Resource | Approx. cost |
|---|---|
| EKS control plane | ~$0.10 / hour (~$73 / month) |
| 3 × `t3.medium` nodes | ~$0.0416 / hour each (~$91 / month total) |
| NAT gateway | ~$0.045 / hour + data processing |
| Load balancers created by services | ~$0.02–0.03 / hour each |

That's roughly **$10–15 per day** just for the cluster to sit idle. If you are
learning, apply it, experiment, then [destroy it](#destroy-everything) the same
day. You can also lower `desired_size` to `1` to trim node costs.

---

## Destroy everything

When you're finished (and have deleted any extra Kubernetes resources that
created AWS load balancers), tear the whole environment down:

```bash
# 1. Remove anything you deployed into the cluster first
kubectl delete deployment,svc --all
kubectl delete pvc --all            # if you created persistent storage

# 2. Remove the kubeconfig context (optional)
kubectl config delete-context $(kubectl config current-context)

# 3. Destroy the infrastructure
terraform plan -destroy
terraform destroy
```

Type `yes` to confirm. Destruction also takes **~10–15 minutes**.

> If `terraform destroy` fails because of leftover load balancers or security
> groups created by Kubernetes, delete those resources in the AWS console and
> re-run `terraform destroy`.

---

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `No valid credential sources found` | AWS credentials not configured — run `aws configure` or export keys. |
| `terraform plan` shows no variables | `terraform.tfvars` missing — recreate it from [Setup](#setup). |
| `UnauthorizedOperation` / `AccessDenied` | IAM user/role lacks permissions; use an admin role for learning. |
| `kubectl` returns `Unauthorized` | kubeconfig not generated or stale — re-run `aws eks update-kubeconfig ...`. |
| Nodes stuck `NotReady` | CloudWatch/logs: usually VPC CNI or IAM role issues; wait a few minutes and re-check. |
| `terraform destroy` hangs on subnets | Load balancers/ENIs left behind by services — remove them first. |
| Kubernetes version unsupported | Update `kubernetes_version` in `eks.tf` to a version currently supported by EKS. |

---
