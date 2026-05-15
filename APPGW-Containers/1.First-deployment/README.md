# Azure Application Gateway for Containers — AKS Deployment

End-to-end setup for **Azure Application Gateway for Containers (AGC)** on AKS using the Kubernetes Gateway API. Scripts are run section-by-section, not as whole files.

---

## Architecture

```
AKS Cluster
  └── alb-infra namespace
        ├── ALB Controller (Helm)
        ├── ApplicationLoadBalancer CR  ←→  Azure AGC (subnet delegated to Microsoft.ServiceNetworking/trafficControllers)
        └── Gateway (azure-alb-external)
              └── HTTPRoute(s) → ClusterIP Services → Pods
```

---

## Scripts

| Script | What it does |
|--------|-------------|
| `azcli.sh` | Full infra setup: AKS, managed identity + OIDC federation, ALB controller (Helm), subnet delegation, ALB CR, Gateway |
| `multi-app-deploy.sh` | Deploy nginx + traefik apps; configure HTTPRoutes for path-prefix and hostname-based routing |
| `ssl-offloading.sh` | TLS termination at the Gateway listener using a Kubernetes Secret cert ref (port 443) |
| `traffic-splitting.sh` | Weighted traffic split between `backend-v1` (weight 5) and `backend-v2` (weight 1) via HTTPRoute |
| `traffic.sh` | Continuous `curl` loop to validate traffic split ratios live |

---

## Prerequisites

```bash
az login
az account set --subscription <SUBSCRIPTION_ID>
az extension add --name alb
# helm and kubectl must be installed
```

---

## Step-by-step: `azcli.sh`

### 1 — Register providers & create AKS

```bash
az provider register --namespace Microsoft.ContainerService
az provider register --namespace Microsoft.ServiceNetworking
# ...

az aks create \
  --resource-group rsg-agc \
  --name aks-agc-cluster01 \
  --network-plugin azure \
  --enable-oidc-issuer \
  --enable-workload-identity \
  --node-count 1
```

### 2 — Managed identity + OIDC federation

```bash
az identity create -g rsg-agc -n azure-alb-identity
az identity federated-credential create ...  # binds to alb-controller-sa service account
```

### 3 — Role assignments

| Role | Scope |
|------|-------|
| `Reader` | AKS MC resource group |
| `fbc52c3f-...` (AGC Configuration Manager) | AKS MC resource group |
| `Network Contributor` | ALB subnet |

### 4 — Install ALB Controller (Helm)

```bash
helm install alb-controller oci://mcr.microsoft.com/application-lb/charts/alb-controller \
  --namespace alb-infra --version 1.10.27 \
  --set albController.podIdentity.clientID=<clientId>
```

### 5 — Subnet delegation + ALB CR + Gateway

```bash
az network vnet subnet create ... --delegations 'Microsoft.ServiceNetworking/trafficControllers'

kubectl apply -f - # ApplicationLoadBalancer CR
kubectl apply -f - # Gateway (gatewayClassName: azure-alb-external)
```

Get the Gateway FQDN:
```bash
kubectl get gateway gateway-01 -n alb-infra -o jsonpath='{.status.addresses[0].value}'
```

---

## Multi-App Routing (`multi-app-deploy.sh`)

Deploys two apps (`nginx`, `traefik/whoami`) and routes by **path prefix** and **hostname**:

```yaml
# Path-based
rules:
- matches:
  - path:
      type: PathPrefix
      value: /nginx
  backendRefs:
  - name: nginx

# Hostname-based
hostnames:
- "nginx.programmingwithwolfgang.com"
```

---

## SSL Offloading (`ssl-offloading.sh`)

TLS terminates at the Gateway. Certificate is a Kubernetes `Secret` referenced in the listener:

```yaml
listeners:
- name: https-listener
  port: 443
  protocol: HTTPS
  tls:
    mode: Terminate
    certificateRefs:
    - kind: Secret
      name: listener-tls-secret
```

Test: `curl --insecure https://<fqdn>`

---

## Traffic Splitting (`traffic-splitting.sh`)

5:1 weighted split between two backend versions:

```yaml
rules:
- backendRefs:
  - name: backend-v1
    port: 8080
    weight: 5
  - name: backend-v2
    port: 8080
    weight: 1
```

Validate live with `traffic.sh`:
```bash
fqdn=$(kubectl get gateway gateway-01 -n test-infra -o jsonpath='{.status.addresses[0].value}')
fqdnIP=$(dig +short $fqdn)
while true; do
  curl -k --resolve traffic-split.com:80:$fqdnIP http://traffic-split.com --silent | jq .pod
  sleep 1
done
```

---

## Key Variables

Defined at the top of `azcli.sh` — edit before running:

| Variable | Default |
|----------|---------|
| `RESOURCE_GROUP` | `rsg-agc` |
| `AKS_NAME` | `aks-agc-cluster01` |
| `LOCATION` | `westus` |
| `INFRASTRUCTURE_NAMESPACE` | `alb-infra` |
| `ALB_SUBNET_NAME` | `subnet-alb` |
| `SUBNET_ADDRESS_PREFIX` | `10.225.0.0/24` |
| `ALB_NAME` | `alb-appgwc` |
| `GATEWAY_NAME` | `gateway-01` |
