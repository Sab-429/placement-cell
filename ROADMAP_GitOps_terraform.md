# Placement Cell — AWS EKS, Terraform & GitOps Deployment Guide

## 1. Project Overview

This document explains the complete deployment and operational workflow of the Placement Cell application using AWS cloud infrastructure, Kubernetes, GitHub Actions, Amazon ECR, and Argo CD.

The architecture separates application development from deployment configuration:

- **Application repository:** Contains frontend, backend, worker, Dockerfiles, and CI pipeline.
- **GitOps repository:** Contains Kubernetes manifests, deployment configurations, and image tags.
- **AWS infrastructure:** Provides EKS, ECR, RDS, ElastiCache Redis, EFS, IAM, VPC, subnets, and Application Load Balancer.
- **Argo CD:** Continuously reconciles Kubernetes resources with the GitOps repository.

### Main technologies

| Component              | Technology                            |
| ---------------------- | ------------------------------------- |
| Infrastructure as Code | Terraform                             |
| Containerization       | Docker                                |
| Container registry     | Amazon ECR                            |
| Kubernetes             | Amazon EKS                            |
| CI                     | GitHub Actions                        |
| CD / GitOps            | Argo CD                               |
| Database               | Amazon RDS (PostgreSQL)               |
| Cache                  | Amazon ElastiCache (Redis)            |
| File storage           | Amazon EFS                            |
| Ingress                | AWS Load Balancer Controller          |
| Load balancing         | AWS Application Load Balancer         |
| TLS certificates       | AWS Certificate Manager               |
| DNS                    | Cloudflare                            |
| Monitoring             | AWS CloudWatch and Kubernetes metrics |

---

# 2. Overall Architecture

## 2.1 Application and GitOps repositories

The project uses two separate repositories.

**Repository 1: Application**

`Sab-429/placement-cell`

Responsibilities:

- Maintain application source code.
- Build Docker images.
- Run CI checks.
- Authenticate to AWS through GitHub Actions OIDC.
- Push images to Amazon ECR.
- Update image tags in the GitOps repository.

**Repository 2: GitOps**

`Sab-429/placement-gitops`

Responsibilities:

- Store Kubernetes manifests.
- Maintain deployment replicas and configurations.
- Maintain ConfigMaps and resource definitions.
- Maintain image tags for backend, frontend, and worker.
- Provide the desired deployment state to Argo CD.

The GitOps repository is the source of truth for Kubernetes application deployment.

## 2.2 High-level architecture

```text
                 DEVELOPER
                     |
                     |
             Push code to GitHub
                     |
                     v
        APPLICATION REPOSITORY
          placement-cell
                     |
                     v
             GITHUB ACTIONS
                     |
          +----------+----------+
          |                     |
          v                     v
      CI VALIDATION        AWS OIDC LOGIN
          |                     |
          +----------+----------+
                     |
                     v
             BUILD DOCKER IMAGES
                     |
                     v
                AMAZON ECR
          +----------+----------+
          |          |          |
          v          v          v
       Backend   Frontend     Worker
                     |
                     v
          UPDATE IMAGE TAGS IN
             GITOPS REPOSITORY
                     |
                     v
          placement-gitops/main
                     |
                     v
                 ARGO CD
                     |
             Detect Git changes
                     |
                Compare state
                     |
                     v
                SYNC TO EKS
                     |
                     v
             KUBERNETES DEPLOYMENTS
          +----------+----------+
          |          |          |
          v          v          v
        API      Frontend     Worker
          |
          +----------+----------+
                     |
          +----------+----------+
          |          |          |
          v          v          v
         RDS      Redis         EFS
       Database   Cache     File Storage
```

## 2.3 Infrastructure architecture

```text
                         INTERNET
                            |
                            v
                       CLOUDFLARE
                       DNS RECORD
                            |
                            v
                    AWS APPLICATION
                    LOAD BALANCER
                            |
                   HTTPS LISTENER :443
                            |
                    ACM CERTIFICATE
                            |
                            v
                    AWS LOAD BALANCER
                        CONTROLLER
                            |
                            v
                       AMAZON EKS
                     placement-cluster
                            |
             +--------------+--------------+
             |              |              |
             v              v              v
          API POD       FRONTEND POD    WORKER POD
             |              |              |
             +--------------+--------------+
                            |
             +--------------+--------------+
             |              |              |
             v              v              v
            RDS          ELASTICACHE       EFS
         PostgreSQL       Redis           Files
```

The EKS cluster runs Kubernetes workloads on EC2 worker nodes. The AWS Load Balancer Controller watches Kubernetes Ingress resources and manages the ALB.

---

# 3. CI Pipeline — Application Repository

## 3.1 What happens when a developer pushes code?

The developer makes changes in the application repository and pushes them to the main branch.

```bash
git add .
git commit -m "Update application"
git push origin main
```

This triggers the GitHub Actions CI workflow.

The CI workflow performs the following steps:

1. Checks out application source code.
2. Runs available tests and validation.
3. Authenticates to AWS using GitHub Actions OIDC.
4. Builds Docker images.
5. Tags images using a unique identifier, such as the Git commit SHA.
6. Pushes images to Amazon ECR.
7. Checks out the GitOps repository.
8. Updates the Kubernetes image tags.
9. Commits and pushes the updated manifests to GitOps.

## 3.2 AWS authentication through OIDC

GitHub Actions should use OIDC instead of storing long-lived AWS access keys.

The authentication flow:

```text
GitHub Actions
      |
      v
GitHub OIDC Identity Token
      |
      v
AWS STS AssumeRoleWithWebIdentity
      |
      v
IAM Deployment Role
      |
      v
Temporary AWS Credentials
      |
      v
Amazon ECR Access
```

Required AWS configuration:

- IAM OIDC identity provider for GitHub Actions.
- IAM role trusted by the GitHub repository and branch.
- ECR push permissions attached to the role.

The role should be restricted to the required repository and branch.

Do not commit AWS access keys, passwords, or tokens into GitHub.

## 3.3 Docker image creation

The application contains three services:

| Service  | ECR repository     |
| -------- | ------------------ |
| Backend  | placement-backend  |
| Frontend | placement-frontend |
| Worker   | placement-worker   |

Example image naming:

```text
<AWS_ACCOUNT_ID>.dkr.ecr.ap-south-1.amazonaws.com/placement-backend:<COMMIT_SHA>

<AWS_ACCOUNT_ID>.dkr.ecr.ap-south-1.amazonaws.com/placement-frontend:<COMMIT_SHA>

<AWS_ACCOUNT_ID>.dkr.ecr.ap-south-1.amazonaws.com/placement-worker:<COMMIT_SHA>
```

The commit SHA provides traceability between application code and deployed images.

Avoid relying on the `latest` tag for production deployments.

## 3.4 Push images to ECR

The workflow authenticates to ECR and pushes the three Docker images.

Check repositories:

```bash
aws ecr describe-repositories \
  --region ap-south-1 \
  --output table
```

List images:

```bash
aws ecr list-images \
  --repository-name placement-backend \
  --region ap-south-1 \
  --output table
```

Repeat for frontend and worker.

---

# 4. CI-to-CD Handoff — Updating the GitOps Repository

This is the most important connection between the two repositories.

After the CI workflow successfully pushes Docker images to ECR, it updates the GitOps repository with the newly generated image tags.

## 4.1 Why is this required?

ECR stores the Docker images, but Kubernetes needs to know which image version it should deploy.

The GitOps repository provides this information.

Example:

Before CI:

```yaml
containers:
  - name: api
    image: <AWS_ACCOUNT_ID>.dkr.ecr.ap-south-1.amazonaws.com/placement-backend:old-tag
```

After CI:

```yaml
containers:
  - name: api
    image: <AWS_ACCOUNT_ID>.dkr.ecr.ap-south-1.amazonaws.com/placement-backend:new-commit-sha
```

The CI workflow commits the new tag to GitOps.

## 4.2 Recommended GitOps repository structure

```text
placement-gitops/
│
├── base/
│   ├── namespace.yaml
│   ├── api-deployment.yaml
│   ├── frontend-deployment.yaml
│   ├── worker-deployment.yaml
│   ├── api-service.yaml
│   ├── frontend-service.yaml
│   ├── configmap.yaml
│   ├── storageclass.yaml
│   └── kustomization.yaml
│
├── overlays/
│   └── production/
│       ├── ingress.yaml
│       ├── kustomization.yaml
│       └── replicas.yaml
│
└── argocd/
    └── application.yaml
```

## 4.3 Verify image tag updates

Check that all three services use the new ECR image tags.

## 4.4 Important security requirement

The CI workflow needs permission to push commits to the GitOps repository.

If the GitOps repository is private or belongs to another repository boundary, configure a suitable GitHub App token or fine-grained PAT with the minimum required contents permissions.

Never expose the token in workflow logs.

The CI workflow should only update image references. It should not directly deploy Kubernetes resources if Argo CD is responsible for CD.

---

# 5. Argo CD and EKS Communication

## 5.1 How does Argo CD communicate with EKS?

In this deployment, Argo CD runs inside the same EKS cluster that it manages.

Therefore, it uses the internal Kubernetes API endpoint:

```text
https://kubernetes.default.svc
```

The Argo CD application controller communicates with the Kubernetes API using its service account and the permissions provided by its installation.

No external kubeconfig registration is normally needed for this same-cluster setup.

## 5.2 Verify Argo CD installation

Check the namespace:

```bash
kubectl get namespace argocd
```

Check the pods:

```bash
kubectl get pods -n argocd
```

Check services:

```bash
kubectl get svc -n argocd
```

Important components:

| Component                     | Responsibility                                 |
| ----------------------------- | ---------------------------------------------- |
| argocd-server                 | UI and API                                     |
| argocd-repo-server            | Fetches Git repositories and renders manifests |
| argocd-application-controller | Compares and reconciles cluster resources      |
| argocd-dex-server             | Identity integration, when configured          |
| Redis                         | Internal Argo CD caching                       |

All required pods should be Running and Ready.

## 5.3 Access Argo CD UI

Get the initial admin password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d

echo
```

Start port forwarding:

```bash
kubectl port-forward svc/argocd-server \
  -n argocd 8080:443
```

Open:

```text
https://localhost:8080
```

Log in with:

```text
Username: admin
Password: Initial admin password
```

Change the initial password and configure appropriate access controls.

## 5.4 Verify cluster registration

```bash
argocd cluster list
```

For the same-cluster model, expect:

```text
https://kubernetes.default.svc
```

If the cluster is not registered or is reported unreachable, inspect Argo CD controller logs and service-account permissions.

---

# 6. Configure the Argo CD Application

Argo CD needs an Application resource that tells it:

- Which Git repository to monitor.
- Which branch to monitor.
- Which directory contains Kubernetes manifests.
- Which Kubernetes cluster to deploy to.
- Which namespace to use.

Example:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application

metadata:
  name: placement
  namespace: argocd

spec:
  project: default

  source:
    repoURL: https://github.com/Sab-429/placement-gitops.git
    targetRevision: main
    path: overlays/production

  destination:
    server: https://kubernetes.default.svc
    namespace: placement

  syncPolicy:
    automated:
      prune: true
      selfHeal: true

    syncOptions:
      - CreateNamespace=true
      - ApplyOutOfSyncOnly=true
```

Adjust the path if your repository uses a different directory.

### Important: Existing manually deployed resources

Your application resources were previously applied manually using Kubernetes manifests.

Before enabling automated pruning:

1. Confirm that every resource Argo CD should manage exists in Git.
2. Confirm that the Application points to the correct path.
3. Inspect the proposed diff.
4. Ensure that required resources are not accidentally excluded.
5. Only then enable automated pruning.

`prune: true` deletes resources that are managed by Argo CD but removed from Git. Do not enable it blindly.

## 6.1 Apply the Application

Save the manifest as:

```text
argocd/application.yaml
```

Apply:

```bash
kubectl apply -f argocd/application.yaml
```

Check:

```bash
kubectl get applications -n argocd
```

Or:

```bash
argocd app list
```

## 6.2 Argo CD synchronization workflow

The process after a GitOps commit is:

```text
New GitOps Commit
       |
       v
Argo CD Detects Change
       |
       v
Repository Server Fetches Git
       |
       v
Render Kubernetes Manifests
       |
       v
Compare Desired vs Live State
       |
       v
Application Becomes OutOfSync
       |
       v
Argo CD Sync
       |
       v
Kubernetes API Applies Resources
       |
       v
Deployments Create / Update Pods
       |
       v
Kubernetes Pulls Images from ECR
       |
       v
Pods Become Ready
       |
       v
Argo CD Healthy + Synced
```

Argo CD periodically checks Git. A GitHub webhook can also trigger faster refreshes.

## 6.3 Manual synchronization

```bash
argocd app get placement --refresh

argocd app diff placement

argocd app sync placement

argocd app wait placement --health --timeout 300
```

Check:

```bash
argocd app list
```

Expected:

```text
Sync Status: Synced
Health Status: Healthy
```

A successful sync means Kubernetes resources match the desired Git state. It does not alone prove that every application feature works.

## 6.4 What happens when CI updates an image?

Example:

1. Developer pushes a backend code change.
2. GitHub Actions builds a new backend Docker image.
3. CI pushes it to ECR.
4. CI updates the backend image tag in GitOps.
5. CI commits and pushes to GitOps `main`.
6. Argo CD detects the new commit.
7. Argo CD updates the Kubernetes Deployment.
8. Kubernetes creates new pods using the new image.
9. Kubernetes performs rolling replacement according to the Deployment strategy.
10. Argo CD checks application health.

The frontend and worker do not need to be redeployed if their image references have not changed and their manifests have no other changes.

---

# 7. EKS and ECR Image Pull Configuration

EKS runs the containers, while ECR stores their images.

The worker node IAM role needs the permissions required to pull images from ECR.

Common managed policy:

```text
AmazonEC2ContainerRegistryPullOnly
```

Verify that the actual node IAM role has the appropriate ECR read permissions.

Check pods:

```bash
kubectl get pods -n placement
```

If a pod has `ImagePullBackOff`:

```bash
kubectl describe pod <pod-name> -n placement
```

Common causes:

- Incorrect ECR image URI.
- Image tag does not exist.
- Missing ECR permissions on node IAM role.
- Wrong AWS account or region.
- Incorrect architecture in the Docker image.
- Network or DNS issues.

For standard EKS node-based deployments, using node IAM permissions is preferable to relying on manually generated ECR Docker login secrets that expire.

---

# 8. AWS Certificate Manager (ACM), ALB and Cloudflare

This section explains how to make the application publicly accessible over HTTPS.

## 8.1 Understand the roles

| Component                    | Responsibility                                   |
| ---------------------------- | ------------------------------------------------ |
| Cloudflare                   | DNS management and optional proxy/CDN            |
| ACM                          | Stores and manages SSL/TLS certificates          |
| ALB                          | Receives application traffic and routes requests |
| AWS Load Balancer Controller | Creates and manages ALBs from Kubernetes Ingress |
| Ingress                      | Defines Kubernetes HTTP routing rules            |
| EKS                          | Runs application pods                            |

## 8.2 Verify AWS Load Balancer Controller

Check:

```bash
kubectl get pods -n kube-system | grep load-balancer
```

Check deployment:

```bash
kubectl get deployment aws-load-balancer-controller \
  -n kube-system
```

Check logs:

```bash
kubectl logs \
  -n kube-system \
  deployment/aws-load-balancer-controller
```

The controller must have its IAM permissions and Kubernetes service account configured correctly.

The controller normally uses IAM Roles for Service Accounts (IRSA) or the supported EKS Pod Identity configuration.

## 8.3 Verify ALB subnet discovery

For an internet-facing ALB, the public subnets must be appropriately tagged.

Common tags:

```text
kubernetes.io/role/elb = 1
kubernetes.io/cluster/placement-cluster = shared
```

The cluster tag value can be `shared` or `owned`, depending on the infrastructure configuration.

The ALB needs public subnet routes to an Internet Gateway.

## 8.4 Request and validate an ACM certificate

The certificate must be in the same AWS region as the ALB.

Your AWS region:

```text
ap-south-1
```

Check your certificate:

```bash
aws acm describe-certificate \
  --region ap-south-1 \
  --certificate-arn <CERTIFICATE_ARN> \
  --query 'Certificate.{Domain:DomainName,Status:Status,Expiry:NotAfter}' \
  --output table
```

The expected status is:

```text
ISSUED
```


Do not enable production HTTPS until ACM reports `ISSUED`.

## 8.5 ACM DNS validation through Cloudflare

ACM provides a DNS validation CNAME record.

For your certificate, the supplied record was:

**Name:**

```text
_c1c0aa1b61949077fcshsrhsrthsrh.sabyasachisaha.portal.in
```

**Target:**

```text
_9d2ccf7fb957csrh5ythsths56ysh.wzccmgtwzk.acm-validations.aws
```

In Cloudflare:

1. Select the correct DNS zone.
2. Open DNS → Records.
3. Add a CNAME.
4. Enter the ACM validation name.
5. Enter the ACM target.
6. Set Proxy status to DNS only (gray cloud).
7. Save the record.

### Important DNS authority check

The earlier DNS lookup returned an SOA record associated with:

```text
999999999.mercury.orderbox-dns.com
```

Therefore, Cloudflare may not yet be authoritative for your domain.

Before adding or relying on the validation record, verify:

```bash
dig NS portal.in +short
```

Also check:

```bash
dig NS sabyasachisaha.portal.in +short
```

Compare the public nameservers with the two nameservers assigned in Cloudflare's Overview page.

If public DNS still delegates to Orderbox, records added only in Cloudflare will not be visible to ACM.

Either add the record at the actual authoritative DNS provider or correctly migrate the domain's nameservers to Cloudflare.

Do not change nameservers without copying existing DNS records and checking website and email dependencies.

### Verify DNS propagation

```bash
dig +short CNAME \
  _c1c0aa1b61949077dhdhdhdhzd.sabyasachisaha.portal.in
```

Expected:

```text
_9d2ccf7fb957c1ffzghbzsdghdzhzhz.wzccmgtwzk.acm-validations.aws.
```

Check using Google DNS:

```bash
dig @8.8.8.8 CNAME \
  _c1c0aa1b61949zghbghbfdhbfszhfhg.sabyasachisaha.portal.in
```

When the record resolves correctly, check ACM again.

```bash
aws acm describe-certificate \
  --region ap-south-1 \
  --certificate-arn <CERTIFICATE_ARN> \
  --query 'Certificate.{Status:Status,Validation:DomainValidationOptions[*].ValidationStatus}' \
  --output json
```

The certificate should eventually become `ISSUED`.

Keep the validation CNAME permanently so ACM can perform automatic DNS validation for renewal.

## 8.6 Configure the Kubernetes Ingress

Once ACM is issued, configure the Ingress with HTTPS.

Example:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress

metadata:
  name: placement-ingress
  namespace: placement

  annotations:
    kubernetes.io/ingress.class: alb

    alb.ingress.kubernetes.io/scheme: internet-facing

    alb.ingress.kubernetes.io/target-type: ip

    alb.ingress.kubernetes.io/listen-ports: '[{"HTTP":80},{"HTTPS":443}]'

    alb.ingress.kubernetes.io/ssl-redirect: '443'

    alb.ingress.kubernetes.io/certificate-arn: <CERTIFICATE_ARN>

    alb.ingress.kubernetes.io/healthcheck-path: /api/health

    alb.ingress.kubernetes.io/healthcheck-interval-seconds: '15'

    alb.ingress.kubernetes.io/success-codes: '200'

    alb.ingress.kubernetes.io/load-balancer-attributes: idle_timeout.timeout_seconds=120

spec:
  ingressClassName: alb

  rules:
    - host: sabyasachisaha.portal.in

      http:
        paths:

          - path: /api
            pathType: Prefix
            backend:
              service:
                name: api-service
                port:
                  number: 8080

          - path: /files
            pathType: Prefix
            backend:
              service:
                name: api-service
                port:
                  number: 8080

          - path: /
            pathType: Prefix
            backend:
              service:
                name: frontend-service
                port:
                  number: 80
```

Use the actual health-check path and verify that the API target group responds with HTTP 200.

The NGINX annotation `nginx.ingress.kubernetes.io/proxy-body-size` does not configure AWS ALB. Configure upload limits in the application and use the appropriate ALB and application settings.

Commit the Ingress changes to GitOps and allow Argo CD to synchronize them.

## 8.7 Get the ALB DNS hostname

```bash
kubectl get ingress placement-ingress -n placement
```

The output should contain an address similar to:

```text
k8s-xxxx.ap-south-1.elb.amazonaws.com
```

Verify the actual address rather than relying on an old ALB hostname.

## 8.8 Configure Cloudflare application DNS

Create a separate DNS record for application traffic.

Example:

| Field  | Value                        |
| ------ | ---------------------------- |
| Type   | CNAME                        |
| Name   | sabyasachisaha               |
| Target | Your actual ALB DNS hostname |
| TTL    | Auto                         |

This is different from the ACM validation CNAME.

### Cloudflare proxy settings

For the simplest setup:

- Application DNS record: DNS only.
- ACM validation record: DNS only.

This lets the browser connect directly to the ALB, where ACM terminates TLS.

If enabling Cloudflare proxy:

1. Configure Cloudflare SSL/TLS mode to Full (strict).
2. Ensure the ALB presents a valid ACM certificate.
3. Restrict ALB ingress traffic to Cloudflare IP ranges where appropriate.
4. Ensure application redirects and forwarded client IP handling work correctly.

Do not use Flexible SSL when the ALB is configured to enforce HTTPS.

## 8.9 Verify HTTPS

```bash
dig +short sabyasachisaha.portal.in
```

Test HTTP:

```bash
curl -I http://sabyasachisaha.portal.in
```

Expected: redirect to HTTPS if SSL redirection is configured.

Test HTTPS:

```bash
curl -I https://sabyasachisaha.portal.in
```

Inspect the certificate:

```bash
openssl s_client \
  -connect sabyasachisaha.portal.in:443 \
  -servername sabyasachisaha.portal.in </dev/null
```

Check ALB target health:

```bash
aws elbv2 describe-target-groups \
  --region ap-south-1
```

Then use the appropriate target group ARN:

```bash
aws elbv2 describe-target-health \
  --target-group-arn <TARGET_GROUP_ARN> \
  --region ap-south-1
```

Expected target state:

```text
healthy
```

---

# 9. Amazon RDS — PostgreSQL Database

RDS stores persistent relational application data.

The API connects to RDS to read and write application records. The worker may also connect if its tasks require database access.

## 9.1 RDS networking

Recommended configuration:

- RDS in private subnets.
- Public accessibility disabled.
- DB subnet group spans at least two Availability Zones.
- Security group allows PostgreSQL port 5432 only from the appropriate EKS worker or pod security group.
- Encryption at rest enabled.
- Automated backups enabled.
- Deletion protection enabled for production.

Do not allow inbound database access from:

```text
0.0.0.0/0
```

## 9.2 Verify RDS endpoint

```bash
aws rds describe-db-instances \
  --region ap-south-1 \
  --query 'DBInstances[*].{Identifier:DBInstanceIdentifier,Status:DBInstanceStatus,Endpoint:Endpoint.Address,Port:Endpoint.Port,Public:PubliclyAccessible}' \
  --output table
```

The RDS instance should be available.

## 9.3 Configure Kubernetes Secrets

Your application requires:

```text
DB_HOST
DB_PORT
DB_USER
DB_PASSWORD
DB_NAME
```

Use Kubernetes Secrets for sensitive credentials.

Example:

```bash
kubectl create secret generic placement-secrets \
  -n placement \
  --from-literal=DB_HOST=<RDS_ENDPOINT> \
  --from-literal=DB_PORT=5432 \
  --from-literal=DB_USER=<DB_USER> \
  --from-literal=DB_PASSWORD=<DB_PASSWORD> \
  --from-literal=DB_NAME=placement
```

Do not put real credentials in GitOps manifests or commit them to GitHub.

For a more production-oriented setup, use AWS Secrets Manager with an appropriate Kubernetes secret synchronization solution, such as External Secrets Operator.

## 9.4 Test database connectivity from EKS

```bash
kubectl run psql-test \
  --rm -it \
  --restart=Never \
  -n placement \
  --image=postgres:16 \
  -- psql "host=<RDS_ENDPOINT> port=5432 user=<DB_USER> dbname=placement sslmode=require" \
  -c "SELECT 1;"
```

Expected:

```text
 ?column?
----------
        1
```

This verifies network connectivity, authentication, and query execution.

## 9.5 View RDS tables using a GUI

Recommended tools:

- pgAdmin 4
- DBeaver Community Edition

If RDS is private, use an SSH tunnel through an EC2 instance with network access to RDS.

Example:

```bash
ssh -i your-key.pem \
  -L 5433:<RDS_ENDPOINT>:5432 \
  ubuntu@<EC2_PUBLIC_IP>
```

Connect DBeaver to:

```text
Host: localhost
Port: 5433
Database: placement
Username: <DB_USER>
Password: <DB_PASSWORD>
```

Keep the tunnel open while using the GUI.

---

# 10. Amazon ElastiCache — Redis

Redis is used as an in-memory cache and can also support session or other application data depending on the application implementation.

## 10.1 Verify the Redis cluster

```bash
aws elasticache describe-cache-clusters \
  --region ap-south-1 \
  --show-cache-node-info \
  --query 'CacheClusters[*].{ID:CacheClusterId,Status:CacheClusterStatus,Engine:Engine,Version:EngineVersion,Endpoint:CacheNodes[0].Endpoint.Address,Port:CacheNodes[0].Endpoint.Port}' \
  --output table
```

The cluster should show:

```text
available
```

## 10.2 Configure Redis connectivity

Your Kubernetes application uses:

- `REDIS_URL` in a Kubernetes Secret.
- `REDIS_PORT=6379` in ConfigMap.
- `REDIS_DB=0` in ConfigMap.
- `redis-service` as an ExternalName service pointing to ElastiCache.

Verify:

```bash
kubectl get svc redis-service -n placement
```

Check workload configuration without printing secrets:

```bash
kubectl describe deployment api -n placement | grep -i redis
```

## 10.3 Test Redis connectivity

```bash
kubectl run redis-test \
  --rm -it \
  --restart=Never \
  -n placement \
  --image=redis:7 \
  -- redis-cli -h <PRIMARY_ENDPOINT> -p 6379 ping
```

Expected:

```text
PONG
```

If Redis requires TLS and authentication, use the correct TLS and credential configuration. Do not paste AUTH tokens into shared logs.

## 10.4 Verify actual Redis usage

Connectivity alone does not prove that the application uses Redis.

Check:

```bash
kubectl run redis-test \
  --rm -it \
  --restart=Never \
  -n placement \
  --image=redis:7 \
  -- redis-cli -h <PRIMARY_ENDPOINT> -p 6379 INFO stats
```

Useful metrics:

```text
total_connections_received
keyspace_hits
keyspace_misses
```

Check:

```bash
redis-cli -h <PRIMARY_ENDPOINT> -p 6379 DBSIZE
```

Use a real application operation that should access the cache, then check the metrics again.

Avoid `KEYS *` on a production Redis instance. Use `SCAN` when inspecting key patterns.

## 10.5 AWS-side verification

Check CloudWatch ElastiCache metrics:

- CurrConnections
- CacheHits
- CacheMisses
- NewConnections
- BytesUsedForCache

### Current Redis assessment

Previously verified:

| Check                     | Result                                 |
| ------------------------- | -------------------------------------- |
| AWS cluster status        | Available                              |
| Redis version             | 7.1.0                                  |
| Node type                 | cache.t3.micro                         |
| Security group            | Port 6379 allowed from the EKS node SG |
| Application configuration | Redis URL present                      |
| In-cluster PING           | PONG                                   |
| ExternalName connectivity | PONG                                   |

However:

```text
DBSIZE = 0
keyspace_hits = 0
```

This means no cached keys or cache hits were observed during that check.

**Conclusion:** Redis infrastructure and connectivity are working. Actual application-level caching still needs to be demonstrated through real application traffic.

---

# 11. Amazon EFS — Persistent File and Image Storage

EFS provides shared persistent file storage for Kubernetes workloads.

Your API and worker can mount the same EFS volume.

Unlike container-local storage, EFS files remain available after a pod is recreated.

## 11.1 Verify EFS filesystem

Check:

```bash
aws efs describe-file-systems \
  --file-system-id fs-0456886cdf984b936 \
  --region ap-south-1 \
  --query 'FileSystems[0].LifeCycleState'
```

Expected:

```text
available
```

## 11.2 Verify mount targets

```bash
aws efs describe-mount-targets \
  --file-system-id fs-0456886cdf984b936 \
  --region ap-south-1 \
  --query 'MountTargets[].{AZ:AvailabilityZoneName,State:LifeCycleState,IP:IpAddress}' \
  --output table
```

Each Availability Zone where nodes need EFS access should have an appropriate mount target.

## 11.3 Verify EFS CSI driver

```bash
kubectl get pods -n kube-system | grep efs
```

The EFS CSI controller and node components should be Running.

The CSI driver must have the required IAM permissions, commonly through IRSA or EKS Pod Identity.

## 11.4 Verify StorageClass, PV and PVC

```bash
kubectl get storageclass

kubectl get pv

kubectl get pvc -n placement
```

Describe the claim:

```bash
kubectl describe pvc placement-storage-pvc -n placement
```

Expected:

```text
Status: Bound
Access Modes: RWX
StorageClass: efs-sc
```

The PV should use the EFS CSI driver:

```text
efs.csi.aws.com
```

## 11.5 Verify actual mount inside application pods

Your API and worker mount EFS at:

```text
/app/storage
```

Check:

```bash
kubectl exec -it deployment/api \
  -n placement -- sh -c 'df -hT | grep -i nfs'
```

Also:

```bash
kubectl exec -it deployment/api \
  -n placement -- sh -c 'mount | grep nfs'
```

A real NFS4/EFS mount should be visible.

## 11.6 Verify persistence

Write a test file:

```bash
kubectl exec deployment/api \
  -n placement -- \
  sh -c 'echo "efs-test" > /app/storage/efs-check.txt'
```

Read it:

```bash
kubectl exec deployment/api \
  -n placement -- \
  cat /app/storage/efs-check.txt
```

Delete and recreate the pod, then read the file again.

The file should still exist.

If there are multiple replicas, write the file from one pod and read it from another.

## 11.7 Important: Fix EFS application write permissions

The previous live test found an important issue.

Observed:

```text
/app/storage
Owner: root:root
Permissions: 755

Application user:
UID 1000 (appuser)
```

The root test pod could write successfully, but the application user could not.

Observed error:

```text
Permission denied
```

This means the infrastructure mount works, but the application cannot currently write uploaded files.

### Recommended fix: EFS Access Point

Use an EFS Access Point with the application POSIX identity:

```text
UID: 1000
GID: 1000
```

Configure the access point with an appropriate root directory and creation permissions.

For a static EFS PV, its volume handle should reference the access point:

```yaml
spec:
  csi:
    driver: efs.csi.aws.com
    volumeHandle: fs-0456886cdf984b936::fsap-<ACCESS_POINT_ID>
```

Alternatively, if using dynamic provisioning, configure the EFS StorageClass with the required UID/GID and access-point provisioning parameters.

Another possible solution is an initContainer that fixes directory ownership or a compatible pod `fsGroup`, but test the behavior carefully with EFS and your CSI driver.

Do not assume that a successful root-user test proves the application can upload files.

### Re-test using the application user

After fixing permissions:

```bash
kubectl exec -n placement deployment/api -- \
  sh -c 'touch /app/storage/.write-test && rm /app/storage/.write-test && echo OK'
```

Expected:

```text
OK
```

Repeat for the worker if it also needs to write to EFS.

### Current EFS assessment

| Check                      | Result                              |
| -------------------------- | ----------------------------------- |
| EFS filesystem             | Available                           |
| Mount targets              | Available in two AZs                |
| Security group             | NFS 2049 permitted from EKS node SG |
| EFS CSI driver             | Running                             |
| PVC                        | Bound, RWX                          |
| API mount                  | Confirmed NFS4                      |
| Shared storage             | Confirmed                           |
| Persistence                | Root-level test passed              |
| Application UID 1000 write | Failed                              |

**Conclusion:** EFS is correctly provisioned and mounted, but the application upload workflow is not ready until POSIX write permissions are corrected.

---

# 12. Final Application Verification

After Argo CD has synchronized the manifests, check the Kubernetes workloads.

```bash
kubectl get pods -n placement

kubectl get deployments -n placement

kubectl get services -n placement

kubectl get ingress -n placement
```

Expected application workloads:

```text
api       Running
frontend  Running
worker    Running
```

Check logs:

```bash
kubectl logs deployment/api -n placement

kubectl logs deployment/frontend -n placement

kubectl logs deployment/worker -n placement
```

Check API health:

```bash
kubectl exec deployment/api -n placement -- \
  sh -c 'wget -qO- http://localhost:8080/api/health'
```

Check readiness:

```bash
kubectl exec deployment/api -n placement -- \
  sh -c 'wget -qO- http://localhost:8080/api/health/ready'
```

Previously observed responses:

```json
{"service":"placement-api","status":"ok"}
```

```json
{"status":"ready"}
```

Check the public application:

```bash
curl -I https://sabyasachisaha.portal.in
```

Check the API:

```bash
curl -i https://sabyasachisaha.portal.in/api/health
```

Check the Argo CD state:

```bash
argocd app get placement

argocd app diff placement

argocd app list
```


# 14. Operational Commands

## Argo CD

```bash
argocd app list

argocd app get placement

argocd app diff placement

argocd app sync placement

argocd app wait placement --health --timeout 300

argocd app history placement
```

## EKS

```bash
kubectl get nodes

kubectl get pods -A

kubectl get events -n placement \
  --sort-by=.lastTimestamp

kubectl describe deployment api -n placement
```

## ECR

```bash
aws ecr describe-repositories \
  --region ap-south-1

aws ecr list-images \
  --repository-name placement-backend \
  --region ap-south-1
```

## ACM

```bash
aws acm describe-certificate \
  --region ap-south-1 \
  --certificate-arn <CERTIFICATE_ARN>
```

## RDS

```bash
aws rds describe-db-instances \
  --region ap-south-1
```

## Redis

```bash
aws elasticache describe-cache-clusters \
  --region ap-south-1
```

## EFS

```bash
aws efs describe-file-systems \
  --region ap-south-1

aws efs describe-mount-targets \
  --file-system-id fs-0456886cdf984b936 \
  --region ap-south-1
```

---

# 15. Final Deployment Workflow

This is the complete operational sequence to follow whenever you release a new application version.

### Phase 1 — Application development

1. Modify application code.
2. Run local tests.
3. Commit changes.
4. Push to the application repository.

### Phase 2 — Continuous Integration

1. GitHub Actions starts.
2. CI checks out source code.
3. CI runs validation and tests.
4. GitHub authenticates to AWS using OIDC.
5. Docker images are built.
6. Images are tagged with commit SHA.
7. Images are pushed to ECR.
8. CI updates image tags in the GitOps repository.
9. CI commits and pushes GitOps changes.

### Phase 3 — Continuous Deployment

1. Argo CD detects the GitOps commit.
2. Argo CD fetches the repository.
3. It renders and compares manifests.
4. The application becomes OutOfSync.
5. Argo CD applies the new desired state.
6. Kubernetes updates deployments.
7. EKS nodes pull images from ECR.
8. Kubernetes creates replacement pods.
9. Readiness and health checks run.
10. Argo CD reports Synced and Healthy.

### Phase 4 — Infrastructure and application services

1. Verify RDS connectivity.
2. Verify Redis connectivity and actual cache usage.
3. Verify EFS mounts.
4. Verify that application UID 1000 can write to EFS.
5. Verify database migrations.
6. Verify application readiness and worker operation.

### Phase 5 — Public application access

1. Verify ACM certificate status is ISSUED.
2. Verify Cloudflare is authoritative for the domain.
3. Verify the ACM DNS validation CNAME.
4. Verify AWS Load Balancer Controller.
5. Verify ALB creation.
6. Verify ALB listeners and certificate.
7. Verify healthy target groups.
8. Point Cloudflare application DNS to the ALB.
9. Verify HTTPS and application routes.

---

# 16. Production Readiness Checklist

## CI/CD

- [ ] GitHub Actions CI succeeds.
- [ ] AWS OIDC authentication works.
- [ ] Docker images build successfully.
- [ ] All images are pushed to ECR.
- [ ] Image tags are unique and traceable.
- [ ] GitOps image tags are updated automatically.
- [ ] GitOps commit is pushed successfully.
- [ ] Argo CD detects Git changes.
- [ ] Argo CD reports Synced and Healthy.

## EKS

- [ ] EKS cluster is Active.
- [ ] Worker nodes are Ready.
- [ ] Application deployments are healthy.
- [ ] ECR pull permissions work.
- [ ] Resource requests and limits are configured.
- [ ] Health and readiness probes work.

## RDS

- [ ] RDS is Available.
- [ ] Database is in private subnets.
- [ ] Security group permits only required sources.
- [ ] Application credentials match RDS.
- [ ] PostgreSQL connection test succeeds.
- [ ] Database migrations have completed.
- [ ] Backups and deletion protection are configured.

## ElastiCache Redis

- [x] Redis cluster is Available.
- [x] EKS connectivity succeeds.
- [x] Redis PING returns PONG.
- [ ] Real application caching is verified.
- [ ] TLS and authentication are configured according to the intended security model.
- [ ] CloudWatch cache metrics are monitored.

## EFS

- [x] EFS filesystem is Available.
- [x] Mount targets are Available.
- [x] EFS CSI driver is Running.
- [x] PVC is Bound.
- [x] API and worker mount EFS.
- [x] Shared storage was verified.
- [x] Application UID 1000 can write files.
- [ ] Uploads persist across pod recreation.
- [ ] Application-level file upload is tested.

## ACM, ALB and Cloudflare

- [ ] Cloudflare is confirmed as authoritative DNS.
- [ ] ACM validation CNAME resolves publicly.
- [ ] ACM certificate status is ISSUED.
- [ ] AWS Load Balancer Controller is healthy.
- [ ] ALB is created.
- [ ] HTTP listener redirects to HTTPS.
- [ ] HTTPS listener uses the correct ACM certificate.
- [ ] Target groups report healthy.
- [ ] Cloudflare application CNAME points to the correct ALB.
- [ ] HTTPS application URL works.
- [ ] API and frontend routes work.

---
