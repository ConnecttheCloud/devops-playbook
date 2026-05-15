# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This directory contains shell scripts for deploying **Azure Application Gateway for Containers (AGC)** on AKS using the Kubernetes Gateway API. The scripts are sequential setup steps, not reusable modules — each is meant to be run section-by-section rather than executed as a whole.

## Script Responsibilities

| Script | Purpose |
|--------|---------|
| `azcli.sh` | End-to-end infrastructure setup: AKS cluster, managed identity + OIDC federation, ALB controller (Helm), subnet delegation, ALB CR, Gateway resource |
| `multi-app-deploy.sh` | Deploy multiple apps (nginx, traefik using `containous/whoami` / `traefik/whoami`) and configure HTTPRoutes with path-prefix and hostname-based routing |
| `ssl-offloading.sh` | TLS termination at the Gateway listener using a Kubernetes Secret cert ref |
| `traffic-splitting.sh` | Weighted traffic split between `backend-v1` and `backend-v2` via HTTPRoute `weight` fields |
| `traffic.sh` | Continuous `curl` loop resolving the AGC FQDN to validate traffic split ratios |

## Architecture

```
AKS Cluster
  └── alb-infra namespace
        ├── ALB Controller (Helm chart from mcr.microsoft.com/application-lb/charts/alb-controller)
        ├── ApplicationLoadBalancer CR  ←→  Azure AGC resource (subnet delegated to Microsoft.ServiceNetworking/trafficControllers)
        └── Gateway (gatewayClassName: azure-alb-external)
              └── HTTPRoute(s) in app namespaces → ClusterIP Services → Pods
```

**Key design points:**
- Uses the **Kubernetes Gateway API** (`gateway.networking.k8s.io/v1`), not the legacy Ingress API.
- ALB Controller authenticates to Azure via **Workload Identity** (OIDC federated credential on `azure-alb-identity` managed identity, bound to `system:serviceaccount:alb-infra:alb-controller-sa`).
- Two RBAC roles are required on the managed identity: the AGC Configuration Manager role (`fbc52c3f-...`) on the MC resource group, and Network Contributor (`4d97b98b-...`) on the VNet for subnet association.
- The ALB subnet (`subnet-alb`, `10.225.0.0/24`) must be delegated to `Microsoft.ServiceNetworking/trafficControllers` before the `ApplicationLoadBalancer` CR is created.

## Key Variables

Defined at the top of `azcli.sh` — change these before running:

```bash
SUBSCRIPTION_ID='<your subscription id>'
AKS_NAME='aks-agc-cluster01'
RESOURCE_GROUP='rsg-agc'
LOCATION='westus'
VM_SIZE='Standard_B2s'
INFRASTRUCTURE_NAMESPACE='alb-infra'
GATEWAY_CLASS_NAME='azure-alb-external'
GATEWAY_NAME='gateway-01'
ALB_NAME='alb-test'
ALB_SUBNET_NAME='subnet-alb'
SUBNET_ADDRESS_PREFIX='10.225.0.0/24'
```

## Running the Scripts

Scripts are not executable end-to-end; copy and run individual sections. Prerequisites:

```bash
az login
az account set --subscription $SUBSCRIPTION_ID
az extension add --name alb
helm  # must be installed
kubectl  # must be configured after az aks get-credentials
```

Verify the Gateway is ready and get its FQDN:
```bash
kubectl get gateway $GATEWAY_NAME -n $INFRASTRUCTURE_NAMESPACE -o jsonpath='{.status.addresses[0].value}'
```

Test routing:
```bash
fqdn=$(kubectl get gateway gateway-01 -n test-infra -o jsonpath='{.status.addresses[0].value}')
fqdnIP=$(dig +short $fqdn)
curl -k --resolve traffic-split.com:80:$fqdnIP http://traffic-split.com --verbose
```

## Notes

- `multi-app-deploy.sh` mixes bash and PowerShell (`$Variable = @"..."@`) syntax — the PowerShell blocks are reference material, not runnable in bash.
- The ALB controller Helm chart version is pinned to `1.10.27` in `azcli.sh`; update deliberately.
- After creating the managed identity, a `sleep 60` is needed for AAD replication before role assignments succeed.
