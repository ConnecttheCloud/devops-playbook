# Register required resource providers on Azure.
az provider register --namespace Microsoft.ContainerService
az provider register --namespace Microsoft.Network
az provider register --namespace Microsoft.NetworkFunction
az provider register --namespace Microsoft.ServiceNetworking

# Install Azure CLI extensions.
az extension add --name alb

AKS_NAME='aks-agc-cluster01'
RESOURCE_GROUP='rsg-agc'
LOCATION='westus'
VM_SIZE='Standard_B2s'

az group create --name $RESOURCE_GROUP --location $LOCATION

az aks create \
    --resource-group $RESOURCE_GROUP \
    --name $AKS_NAME \
    --location $LOCATION \
    --node-vm-size $VM_SIZE \
    --network-plugin azure \
    --enable-oidc-issuer \
    --enable-workload-identity \
    --generate-ssh-key \
    --node-count 1

az aks get-credentials --resource-group $RESOURCE_GROUP --name $AKS_NAME --overwrite-existing


IDENTITY_RESOURCE_NAME='azure-alb-identity'
FEDERATED_IDENTITY_NAME='azure-alb-identity'
INFRASTRUCTURE_NAMESPACE='alb-infra2'
GATEWAY_CLASS_NAME='azure-alb-external'
GATEWAY_NAME='gateway-01'
ALB_NAME='alb-appgwc'

az identity create --resource-group $RESOURCE_GROUP --name $IDENTITY_RESOURCE_NAME
principalId="$(az identity show -g $RESOURCE_GROUP -n $IDENTITY_RESOURCE_NAME --query principalId -o tsv)"
echo $principalId

echo "Waiting 60 seconds to allow for replication of the identity..."
sleep 60

MC_RG=$(az aks show --name $AKS_NAME --resource-group $RESOURCE_GROUP --query "nodeResourceGroup" -otsv | tr -d '\r')
MC_RG_ID=$(az group show --name $MC_RG --query id -otsv)

echo "Apply Reader role to the AKS managed cluster resource group for the newly provisioned identity"
az role assignment create --assignee-object-id $principalId \
 --assignee-principal-type ServicePrincipal --scope $MC_RG_ID --role "Reader" -o table # Reader role

# "Set up federation with AKS OIDC issuer"
CONTROLLER_SERVICE_ACCOUNT='alb-controller-sa'
FEDERATED_SUBJECT="system:serviceaccount:${INFRASTRUCTURE_NAMESPACE}:${CONTROLLER_SERVICE_ACCOUNT}"
AKS_OIDC_ISSUER="$(az aks show -n "$AKS_NAME" -g "$RESOURCE_GROUP" --query "oidcIssuerProfile.issuerUrl" -o tsv)"

## Delete only if needed
# az identity federated-credential delete --name "$FEDERATED_IDENTITY_NAME" --identity-name "$IDENTITY_RESOURCE_NAME" \
#  --resource-group "$RESOURCE_GROUP" --yes

az identity federated-credential create --name "$FEDERATED_IDENTITY_NAME" --identity-name "$IDENTITY_RESOURCE_NAME" \
 --resource-group "$RESOURCE_GROUP" --issuer "$AKS_OIDC_ISSUER" \
 --subject "$FEDERATED_SUBJECT" \
 --audiences "api://AzureADTokenExchange" \
 --output table

az identity federated-credential show -g "$RESOURCE_GROUP" --identity-name "$IDENTITY_RESOURCE_NAME" -n "$FEDERATED_IDENTITY_NAME"


kubectl create ns "$INFRASTRUCTURE_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
sleep 3

helm install alb-controller oci://mcr.microsoft.com/application-lb/charts/alb-controller \
 --namespace "$INFRASTRUCTURE_NAMESPACE" --version 1.10.27 \
 --set albController.namespace="$INFRASTRUCTURE_NAMESPACE" \
 --set albController.podIdentity.clientID="$(az identity show -g "$RESOURCE_GROUP" \
      -n "$IDENTITY_RESOURCE_NAME" --query clientId -o tsv)"

kubectl get pods -n $INFRASTRUCTURE_NAMESPACE --watch

kubectl get gatewayclass $GATEWAY_CLASS_NAME -o yaml


AKS_NAME=$AKS_NAME
RESOURCE_GROUP=$RESOURCE_GROUP

CLUSTER_SUBNET_ID=$(az vmss list --resource-group $MC_RG \
  --query '[0].virtualMachineProfile.networkProfile.networkInterfaceConfigurations[0].ipConfigurations[0].subnet.id' -o tsv)

echo "Cluster Subnet ID: $CLUSTER_SUBNET_ID" && echo "MC Resource Group: $MC_RG"

read -d '' VNET_NAME VNET_RESOURCE_GROUP VNET_ID <<< $(az network vnet show --ids $CLUSTER_SUBNET_ID --query '[name, resourceGroup, id]' -o tsv)


SUBNET_ADDRESS_PREFIX='10.225.0.0/24'
ALB_SUBNET_NAME='subnet-alb' # subnet name can be any non-reserved subnet name (i.e. GatewaySubnet, AzureFirewallSubnet, AzureBastionSubnet would all be invalid)

az network vnet subnet create --resource-group $VNET_RESOURCE_GROUP --vnet-name $VNET_NAME --name $ALB_SUBNET_NAME \
--address-prefixes $SUBNET_ADDRESS_PREFIX --delegations 'Microsoft.ServiceNetworking/trafficControllers'

sleep 2

ALB_SUBNET_ID=$(az network vnet subnet show --name $ALB_SUBNET_NAME --resource-group $VNET_RESOURCE_GROUP --vnet-name $VNET_NAME --query '[id]' --output tsv)
echo "ALB Subnet ID: $ALB_SUBNET_ID"

IDENTITY_RESOURCE_NAME='azure-alb-identity'

MC_RG=$(az aks show --name $AKS_NAME --resource-group $RESOURCE_GROUP --query "nodeResourceGroup" -otsv | tr -d '\r')

MC_RG_ID=$(az group show --name $MC_RG --query id -otsv)
principalId=$(az identity show -g $RESOURCE_GROUP -n $IDENTITY_RESOURCE_NAME --query principalId -otsv)

# Delegate AppGw for Containers Configuration Manager role to AKS Managed Cluster RG
az role assignment create --assignee-object-id $principalId --assignee-principal-type ServicePrincipal --scope $MC_RG_ID --role "fbc52c3f-28ad-4303-a892-8a056630b8f1"

# Delegate Network Contributor permission to VNET
# az role assignment create --assignee-object-id $principalId --assignee-principal-type ServicePrincipal --scope $VNET_ID --role "4d97b98b-1d4f-4787-a291-c67834d212e7"

# Delegate Network Contributor permission for join to association subnet
az role assignment create --assignee-object-id $principalId \
--assignee-principal-type ServicePrincipal --scope $ALB_SUBNET_ID \
--role "Network Contributor" # Network Contributor role


sleep 20

# Create ALB
kubectl apply -f - <<EOF
apiVersion: alb.networking.azure.io/v1
kind: ApplicationLoadBalancer
metadata:
  name: $ALB_NAME
  namespace: $INFRASTRUCTURE_NAMESPACE
spec:
  associations:
  - $ALB_SUBNET_ID
EOF

kubectl get applicationloadbalancer $ALB_NAME \
  -n $INFRASTRUCTURE_NAMESPACE -o yaml --watch

kubectl get pods -n $INFRASTRUCTURE_NAMESPACE

kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: $GATEWAY_NAME
  namespace: $INFRASTRUCTURE_NAMESPACE
  annotations:
    alb.networking.azure.io/alb-namespace: $INFRASTRUCTURE_NAMESPACE
    alb.networking.azure.io/alb-name: alb-test
spec:
  gatewayClassName: $GATEWAY_CLASS_NAME
  listeners:
  - name: http-listener
    port: 80
    protocol: HTTP
    allowedRoutes:
      namespaces:
        from: All
EOF

k get gateway $GATEWAY_NAME -n $INFRASTRUCTURE_NAMESPACE -o yaml --watch
k get gateway $GATEWAY_NAME -n $INFRASTRUCTURE_NAMESPACE -o jsonpath='{.status.addresses[0].value}'


fqdn=c9hba5f3g8b9awc6.fz08.alb.azure.com
fqdnIP=$(dig +short $fqdn)
echo $fqdnIP

curl -k --resolve contoso:443:$fqdnIP https://contoso.com --verbose

kubectl get httproute -A