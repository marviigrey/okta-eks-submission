# CI/CD Pipeline: Okta/EKS Infrastructure Management

## Why EKS?

When presented with the choice between EC2, ECS, and EKS, I chose **EKS (Elastic Kubernetes Service)** for the following reasons:

EC2 is a solid foundation but requires significant manual effort to manage scaling, rolling updates, and workload isolation, work that Kubernetes handles natively. ECS is a managed container platform that works well too, but it is proprietary to AWS, which creates vendor lock-in and limits portability.

EKS runs Kubernetes on AWS, giving us the best of both worlds: the operational simplicity of a managed control plane, combined with the portability and ecosystem of Kubernetes. Critically, EKS supports native OIDC integration, which means Okta can be connected directly as an identity provider for the cluster. Engineers log into Kubernetes using their existing Okta credentials with no separate credential management required. This Okta + EKS integration is the architectural centrepiece of this design.

---

## Overview

This repository defines a fully automated CI/CD pipeline that manages two systems together as code:

- **Okta** — identity, access, groups, MFA, and SSO configuration
- **EKS** — Kubernetes cluster, worker nodes, and Okta OIDC integration

Every change goes through Git. The pipeline validates, scans for security issues, plans, and deploys automatically. 
No manual console access is needed for either system.

---

## How Okta and EKS Work in Sync

This is the core of the design. Here is how the two systems are linked:

1. Okta manages user groups (e.g. `prod-engineers`, `prod-admins`)
2. Those groups are assigned to an AWS SSO app in Okta via SAML
3. The EKS cluster is configured to trust Okta as an OIDC identity provider
4. Okta group membership flows through as Kubernetes RBAC group claims
5. Engineers run `kubectl` commands using their Okta login with no AWS IAM keys needed

When a new engineer joins, they are added to the right Okta group. That is the only step needed. Access to both AWS (via SSO) and the Kubernetes cluster (via OIDC) is granted automatically. When someone leaves, removing them from Okta revokes everything.

---

## Pipeline Stages
```
git push
    │
    ▼
Stage 1 — Validate
    terraform fmt + validate (Okta and EKS modules)
    │
    ▼
Stage 2 — Security Scan
    tfsec + Checkov (catches misconfigurations before anything deploys)
    │
    ├──► Stage 3 — Plan (Pull Requests only)
    │         terraform plan → result posted as PR comment
    │
    ├──► Stage 4 — Deploy Staging (on push to staging branch)
    │         terraform apply → Okta + EKS → Post-deployment checks
    │
    └──► Stage 5 — Deploy Production (on push to main)
              manual approval gate → terraform apply → Post-deployment checks
```

### Stage 1: Validate
Runs `terraform fmt` to enforce consistent formatting, and `terraform validate` to catch configuration errors before any cloud resources are touched. It is fast and cheap and runs on every push.

### Stage 2: Security Scan
Two tools run in parallel:
- **tfsec** — catches common Terraform misconfigurations (e.g. public cluster endpoints, unencrypted secrets)
- **Checkov** — policy-as-code checks against AWS and Okta best practices. Results are uploaded to GitHub's Security tab as SARIF reports.

No deployment proceeds if security checks fail.

### Stage 3: Plan (Pull Requests)
On every pull request, a full `terraform plan` is run against both modules. The plan output is posted as a comment on the PR so reviewers can see exactly what will change before approving. This replaces the need to guess what a merge will do.

### Stage 4: Deploy to Staging
Triggered automatically when code is pushed to the `staging` branch. Applies to both Okta and EKS changes without manual input. Post-deployment checks run afterwards to confirm the cluster is healthy and Okta's identity provider is correctly attached.

### Stage 5: Deploy to Production
Triggered when code is pushed to `main`. A **manual approval gate** (configured in GitHub Environments) must be passed before `terraform apply` runs. This ensures someone reviews the change before it reaches production. Post-deployment checks run afterwards.

---

## Repository Structure
```
.
├── .github/
│   └── workflows/
│       └── deploy.yml          # CI/CD pipeline definition
├── terraform/
│   ├── okta/
│   │   └── main.tf             # Okta groups, SSO app, MFA, password policy
│   └── eks/
│       └── main.tf             # EKS cluster, node group, Okta OIDC integration
├── scripts/
│   └── takehometest.sh         # Post-deployment health checks
└── README.md
```

---

## Security Decisions

| Decision | Reason |
|----------|--------|
| AWS authentication via OIDC (not access keys) | Credentials are minted per pipeline run and expire automatically. No long-lived secrets stored in GitHub. |
| EKS public endpoint disabled | Cluster API is only reachable from within the VPC or via VPN. |
| Kubernetes secrets encrypted at rest via KMS | Prevents secrets from being readable if raw etcd data is ever accessed. |
| All control plane logs sent to CloudWatch | Full audit trail of API calls, authentication events, and scheduler decisions. |
| MFA enforced on all Okta users | Prevents account takeover even if a password is compromised. |
| Separate Terraform state per module | A change to Okta cannot accidentally affect EKS, and vice versa. |

---

## Secrets Required in GitHub

| Secret | Description |
|--------|-------------|
| `AWS_DEPLOY_ROLE_ARN_STAGING` | IAM role ARN for staging (assumed via OIDC) |
| `AWS_DEPLOY_ROLE_ARN_PROD` | IAM role ARN for production (assumed via OIDC) |
| `OKTA_ORG_NAME` | Your Okta organisation name |
| `OKTA_API_TOKEN_STAGING` | Okta API token for staging |
| `OKTA_API_TOKEN_PROD` | Okta API token for production |

---

## Rollback

- **EKS**: Kubernetes rolling updates keep the previous ReplicaSet. A failed deploy is rolled back with `kubectl rollout undo` or by reverting the Git commit and re-running the pipeline.
- **Okta**: Terraform state captures the previous configuration. Reverting the Git commit and re-running the pipeline restores the prior state.


## Architecture Diagram

![CI/CD Pipeline Architecture](images/cicd-okta-eks-diagram.svg)