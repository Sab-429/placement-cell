# Placement Portal — DevOps Roadmap (Remaining Work)

**CI/CD is already done.** GitHub Actions builds Docker images → pushes to AWS ECR → Argo CD syncs GitOps repo → EKS cluster.

Remaining work is divided into **3 pillars**: **Terraform (IaC)**, **EKS (Cluster)**, and **Observability**.

---

## Target Architecture (AWS, Region: ap-south-1 / Mumbai)

```
GitHub Actions (CI)
  Build Docker images -> push to ECR -> update GitOps repo (image tag)
             |
             v
GitOps Repo (placement-gitops)
  k8s manifests -> Argo CD -> EKS cluster
             |
             v
AWS EKS Cluster (ap-south-1)
  Frontend (Nginx) | Backend (Go/Gin) | Worker (Python)
         |                  |                  |
         +------------------+------------------+
                            |
                 PostgreSQL (AWS RDS Multi-AZ)
                            |
                    Redis (AWS ElastiCache)
                            |
                    EFS (ReadWriteMany, /app/storage)
                            |
        OBSERVABILITY: Prometheus | Grafana | Loki | OpenTelemetry
```

---

## Phase 0 — Pre-requisites & Fixes (Do First)

| # | Task | Why | Status |
|---|------|-----|--------|
| 0.1 | Fix `worker/requirements.txt` (null bytes / corrupted UTF-8) | Worker image build will fail on EKS | ⬜ |
| 0.2 | Pin Go version to `1.24` (backend/go.mod + Dockerfile) | `go 1.25` may not be released/available | ⬜ |
| 0.3 | Remove/commit-scrub `.env.global` (hardcoded secrets) | Secrets must not be in Git | ⬜ |
| 0.4 | Add `.dockerignore` to backend, frontend, worker | Smaller build contexts, faster CI | ⬜ |
| 0.5 | Ensure K8s manifests have resource limits + liveness/readiness probes | Stable pod scheduling on EKS | ⬜ |
| 0.6 | Create `k8s/secrets.yaml` from template (not committed) | K8s Secrets for DB password, JWT, Resend | ⬜ |
| 0.7 | Verify ECR repositories exist in ap-south-1 | CI pushes images there | ⬜ |

---

## Phase 1 — Terraform Infrastructure (IaC)

**Goal:** Provision all AWS resources via Terraform so the environment is reproducible and version-controlled.

### 1.1 Directory structure

```
terraform/
├── versions.tf           # Providers + required versions
├── providers.tf          # AWS provider config (ap-south-1)
├── variables.tf          # Input variables
├── outputs.tf            # Outputs (cluster endpoint, ALB DNS, etc.)
├── terraform.tfvars.example
├── backend.tf.example    # S3 state backend + DynamoDB locking
├── modules/
│   ├── vpc/              # VPC, public/private subnets, IGW, NAT, route tables
│   ├── eks/              # EKS cluster + managed node group
│   ├── iam/              # EKS cluster role, node role, OIDC, IRSA policies
│   ├── rds/              # PostgreSQL 16 (Multi-AZ)
│   ├── elasticache/      # Redis 7
│   ├── efs/              # EFS file system + mount targets (ReadWriteMany)
│   ├── ecr/              # ECR repositories (if not already created)
│   └── alb/              # ALB + ingress controller IRSA (optional)
└── environments/
    └── production/
        ├── terraform.tfvars
        └── backend.tf
```

### 1.2 What Terraform provisions

| Component | Resource | Notes |
|-----------|----------|-------|
| VPC | `aws_vpc`, 2 public + 2 private subnets across AZs | ap-south-1a, ap-south-1b |
| Networking | Internet Gateway, NAT Gateway, Route Tables | Private subnets for EKS nodes + RDS |
| EKS | `aws_eks_cluster`, `aws_eks_node_group` | Managed nodes, t3.medium, ASG |
| IAM | Cluster role, node role, OIDC provider | IRSA for pod IAM roles |
| RDS | `aws_db_instance` PostgreSQL 16 | Multi-AZ, private subnet, encrypted |
| ElastiCache | `aws_elasticache_replication_group` Redis | For worker queue |
| EFS | `aws_efs_file_system` + mount targets | Shared `/app/storage` for API + Worker |
| ECR | `aws_ecr_repository` × 3 | backend, worker, frontend (if missing) |

### 1.3 Key Terraform decisions

- **State backend:** S3 bucket + DynamoDB table for state locking.
- **EKS version:** Latest stable (e.g., 1.28 or 1.29).
- **Node group:** Managed node group, t3.medium minimum, 2–4 nodes.
- **Pod IAM (IRSA):** Enable OIDC so pods access AWS services without long-lived keys.
- **Storage:** EFS (ReadWriteMany) mounted at `/app/storage` on API + Worker pods.


---

## Phase 2 — EKS Cluster Setup

**Goal:** A production-ready EKS cluster where Argo CD deploys the app.

### 2.1 Cluster provisioning (via Terraform)

1. Apply VPC + networking modules.
2. Create IAM roles + OIDC provider.
3. Create EKS cluster + managed node group.
4. Update local kubeconfig (`aws eks update-kubeconfig --region ap-south-1 --name placement-cluster`).

### 2.2 Install essential EKS add-ons

| Add-on | Purpose | Install via |
|--------|---------|-------------|
| VPC CNI | Pod networking | EKS add-on |
| CoreDNS | Cluster DNS | EKS add-on |
| kube-proxy | Service networking | EKS add-on |
| EBS CSI Driver | EBS volumes for pod PVCs | EKS add-on |
| EFS CSI Driver | Mount EFS on pods | EKS add-on or Helm |
| AWS Load Balancer Controller | ALB ingress for external traffic | Helm + IRSA |

### 2.3 Install Argo CD (CD is already designed)

Argo CD is already part of your architecture. Install it in EKS:

```bash
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

Then expose Argo CD via ALB/Ingress or port-forward, connect it to `https://github.com/Sab-429/placement-gitops.git`, and configure Application resources pointing at `overlays/production`.

### 2.4 Adapt K8s manifests for EKS (from current `k8s/`)

Your current `k8s/` is built for K3s/Kind with hostAliases to EC2 PostgreSQL. For EKS, change:

| Current (K3s/Kind) | EKS Target |
|-------------------|------------|
| PostgreSQL on EC2 + hostAliases | AWS RDS endpoint (no hostAlias needed) |
| Redis on EC2 + hostAliases | AWS ElastiCache endpoint |
| Local storage paths | AWS EFS (EFS CSI driver) |
| NodePort/Kind ingress | ALB Ingress via AWS LB Controller |
| ECR image pull via docker login | IAM role for ECR pull (IRSA or node role) |
| `kind-config.yaml` | Not needed (EKS managed) |

Key manifests to update:
- `configmap.yaml` — `DB_HOST` = RDS endpoint, `REDIS_URL` = ElastiCache endpoint
- `secrets.yaml` — DB password, JWT secret, Resend key (K8s Secrets)
- `api.yaml` / `worker.yaml` — EFS volume mount at `/app/storage`, resource limits, probes
- `ingress.yaml` — ALB ingress annotations (target-type ip, scheme internet-facing)

### 2.5 Deployment order on EKS

1. Namespace + ConfigMap + Secrets
2. EFS CSI driver + EFS PV/PVC (shared storage)
3. Backend API (Deployment + Service `api-service`)
4. Worker (Deployment)
5. Frontend (Deployment + Service + ALB Ingress)
6. Verify: `kubectl get pods -n placement`, `curl <ALB-DNS>/api/health`

---

## Phase 3 — Observability (Monitoring, Logging, Tracing)

**Goal:** Full-stack visibility into EKS, applications, and infrastructure.

### 3.1 Observability stack

| Tool | Purpose | Deployment |
|------|---------|------------|
| Prometheus | Metrics collection & alerting | Helm (kube-prometheus-stack) |
| Grafana | Dashboards & visualization | Helm (kube-prometheus-stack) |
| Loki | Log aggregation | Helm (grafana/loki-stack) |
| OpenTelemetry Collector | Distributed tracing + metrics receiver | Helm (opentelemetry-collector) |
| Node Exporter | Host-level metrics | DaemonSet (in kube-prometheus-stack) |
| kube-state-metrics | Kubernetes object metrics | Deployment (in kube-prometheus-stack) |

### 3.2 Install observability in `observability` namespace

```bash
kubectl create namespace observability
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update

helm install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  --namespace observability \
  --set prometheus.service.type=LoadBalancer \
  --set grafana.service.type=LoadBalancer \
  --set alertmanager.enabled=false

helm install loki grafana/loki-stack \
  --namespace observability \
  --set grafana.enabled=false \
  --set prometheus.enabled=false \
  --set promtail.enabled=true

helm install opentelemetry-collector open-telemetry-collector/opentelemetry-collector \
  --namespace observability \
  --set mode=daemonset \
  --set config.receivers.otlp.endpoint=0.0.0.0:4317
```

### 3.3 Application instrumentation

- **Backend (Go):** OpenTelemetry Go SDK → export traces to OTel Collector; expose `/metrics` endpoint for Prometheus.
- **Frontend:** Nginx access logs → Loki.
- **Worker:** Python OpenTelemetry instrumentation → traces to OTel Collector.

### 3.4 Log flow

```
App stdout/stderr → Docker daemon → Promtail → Loki → Grafana (Explore)
Traces: App → OTel Collector → Grafana
Metrics: App/node/k8s → Prometheus → Grafana
```

---

## Phase 4 — Security & Operations Hardening

| Area | Action |
|------|--------|
| Secrets | Kubernetes Secrets (not plain text). Consider AWS Secrets Manager + External Secrets Operator for production. |
| Network | Security groups: EKS nodes allow RDS (5432), ElastiCache (6379), EFS (2049) only from within VPC. |
| Images | Scan in CI (already in pipeline), enable ECR image scanning on push. |
| RBAC | Argo CD RBAC, least-privilege service accounts for app pods. |
| Backup | RDS automated snapshots, EFS backup, ETCD backup (EKS managed by AWS). |
| CI/CD | Argo CD sync waves, health checks, automatic rollback on failure. |

---

## Phase 5 — Validation & Go-Live Checklist

- [ ] Terraform plan applies cleanly (no drift)
- [ ] EKS cluster reachable via kubectl
- [ ] Argo CD syncs app from GitOps repo to EKS
- [ ] All 3 pods (frontend, backend, worker) Running + Ready
- [ ] API health check passes via ALB DNS: `/api/health`
- [ ] EFS volume mounted and writable by API + Worker
- [ ] RDS + ElastiCache reachable from pods
- [ ] Prometheus scraping k8s + app metrics
- [ ] Grafana dashboards load and show data
- [ ] Loki receiving logs from placement namespace
- [ ] OTel Collector receiving traces from backend/worker
- [ ] Alerts firing correctly (test with a down pod)

---

## Estimated Effort

| Phase | Effort | Dependencies |
|-------|--------|--------------|
| Phase 0 (fixes) | 1–2 days | None |
| Phase 1 (Terraform) | 3–4 days | Phase 0 |
| Phase 2 (EKS) | 2–3 days | Phase 1 |
| Phase 3 (Observability) | 3–4 days | Phase 2 |
| Phase 4 (Security) | 1–2 days | Phase 2–3 |
| Phase 5 (Validation) | 1–2 days | All phases |

**Total: ~2–3 weeks** for a production-ready EKS environment.

---

## Immediate Next Steps

1. Fix Phase 0 issues (especially `worker/requirements.txt` and `.env.global` secrets).
2. Create `terraform/` directory structure and `versions.tf`/`providers.tf`.
3. Set up S3 + DynamoDB for Terraform state backend.
4. Write Terraform modules (VPC → EKS → RDS → ElastiCache → EFS).
5. Apply Terraform, configure kubectl, install Argo CD, deploy app.
6. Install observability stack and instrument apps.

