# EKS Deployment Guide

This guide covers the full deploy flow: Terraform → ECR → EKS → ArgoCD.

## Prerequisites

- AWS CLI configured with an IAM user/role that has `AdministratorAccess` (or a scoped policy)
- Terraform ≥ 1.5
- `kubectl`, `helm` installed locally
- Domain `portal.sabyasachisaha.in` with DNS managed in Route 53 (or external DNS)

---

## 1. Terraform — provision infrastructure

```bash
cd terraform

cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars — set rds_password to something strong

terraform init
terraform plan
terraform apply
```

Note the outputs — you'll need them in the next steps:

```bash
terraform output eks_cluster_name       # e.g. placement-cluster
terraform output rds_endpoint           # e.g. placement-production-db.xxx.ap-south-1.rds.amazonaws.com
terraform output redis_primary_endpoint # e.g. placement-production-redis.xxx.cache.amazonaws.com
terraform output efs_id                 # e.g. fs-0abc1234
terraform output ecr_repository_urls    # map of service -> ECR URL
```

---

## 2. Connect kubectl to the cluster

```bash
aws eks update-kubeconfig \
  --region ap-south-1 \
  --name $(terraform output -raw eks_cluster_name)

kubectl get nodes   # should show 2 nodes Ready
```

---

## 3. Install AWS Load Balancer Controller

```bash
# Create IRSA role for the controller (one-time, outside Terraform for now)
eksctl create iamserviceaccount \
  --cluster placement-cluster \
  --namespace kube-system \
  --name aws-load-balancer-controller \
  --attach-policy-arn arn:aws:iam::aws:policy/ElasticLoadBalancingFullAccess \
  --approve

helm repo add eks https://aws.github.io/eks-charts
helm repo update

helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=placement-cluster \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller
```

---

## 4. Create the ECR image pull secret

```bash
AWS_ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
AWS_REGION=ap-south-1

kubectl create namespace placement --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret docker-registry ecr-registry-secret \
  --namespace placement \
  --docker-server="${AWS_ACCOUNT}.dkr.ecr.${AWS_REGION}.amazonaws.com" \
  --docker-username=AWS \
  --docker-password="$(aws ecr get-login-password --region ${AWS_REGION})"
```

The ECR token expires every 12 hours. For automatic rotation install
[amazon-ecr-credential-helper](https://github.com/awslabs/amazon-ecr-credential-helper)
or use the `ecr-token-helper` CronJob pattern.

---

## 5. Create placement-secrets

```bash
RDS_ENDPOINT=$(terraform -chdir=terraform output -raw rds_endpoint)
REDIS_ENDPOINT=$(terraform -chdir=terraform output -raw redis_primary_endpoint)

kubectl create secret generic placement-secrets \
  --namespace placement \
  --from-literal=DB_HOST="${RDS_ENDPOINT}" \
  --from-literal=DB_PASSWORD="<same-password-as-terraform.tfvars>" \
  --from-literal=REDIS_URL="redis://${REDIS_ENDPOINT}:6379/0" \
  --from-literal=JWT_SECRET="$(openssl rand -hex 32)" \
  --from-literal=RESEND_API_KEY="re_xxxxxxxxxxxxxxxxxxxx" \
  --from-literal=EMAIL_FROM="Auth <auth@portal.sabyasachisaha.in>"
```

---

## 6. Apply EFS PV and patch the redis-service ExternalName

```bash
EFS_ID=$(terraform -chdir=terraform output -raw efs_id)
REDIS_ENDPOINT=$(terraform -chdir=terraform output -raw redis_primary_endpoint)

# Patch PV volumeHandle with real EFS ID
sed "s/EFS_FILE_SYSTEM_ID_PLACEHOLDER/${EFS_ID}/" k8s/pvc.yaml | kubectl apply -f -

# Patch redis-service ExternalName
kubectl patch svc redis-service -n placement \
  -p "{\"spec\":{\"externalName\":\"${REDIS_ENDPOINT}\"}}"
```

---

## 7. Issue an ACM certificate and patch ingress

```bash
# Request a certificate (or import one) in ACM for portal.sabyasachisaha.in
# Then set the ARN in the ingress annotation before applying:
ACM_ARN="arn:aws:acm:ap-south-1:<account-id>:certificate/<cert-id>"

sed "s|ACM_CERTIFICATE_ARN_PLACEHOLDER|${ACM_ARN}|" k8s/ingress.yaml | kubectl apply -f -
```

The gitops repo `base/ingress.yaml` has the same placeholder — patch it in the
same way or store the ARN in a kustomize patch file (see below).

---

## 8. Install ArgoCD and apply the Application

```bash
kubectl create namespace argocd
kubectl apply -n argocd \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

# Wait for ArgoCD to be ready
kubectl wait --for=condition=available deployment/argocd-server -n argocd --timeout=120s

# Apply the Application manifest
kubectl apply -f argocd/application.yaml
```

ArgoCD will sync the `overlays/production` kustomization from the gitops repo.
Every push to `main` in `placement-cell` triggers GitHub Actions, which builds
images, pushes to ECR, and bumps the image tag in `placement-gitops` — ArgoCD
then auto-syncs within ~3 minutes.

---

## Post-deploy checklist

```bash
kubectl get nodes -n placement
kubectl get pods -n placement
kubectl get ingress -n placement   # ALB DNS name appears here after ~90 s
kubectl get pvc -n placement       # placement-storage-pvc should be Bound
```

Point `portal.sabyasachisaha.in` to the ALB DNS name in Route 53 as a CNAME
(or alias record if the domain is in Route 53).
