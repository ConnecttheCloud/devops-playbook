# === PowerShell variable reference (not runnable in bash) ===
# $InfrastructureNamespace="alb-infra"
# $GatewayName="gateway-01"
# $NginxNamespace="nginx-ns"
# $NginxHttpRoute="nginx-http-route"
# $NginxAppName="nginx"
# $NginxUrl="nginx.programmingwithwolfgang.com"


INFRASTRUCTURE_NAMESPACE='alb-infra'
NGINX_NAMESPACE='nginx-ns'
NGINX_HTTP_ROUTE='nginx-http-route'
NGINX_APP_NAME='nginx'
NGINX_URL='nginx.programmingwithwolfgang.com'
GATEWAY_CLASS_NAME='azure-alb-external'
GATEWAY_NAME='gateway-01'
ALB_NAME='alb-test'


fqdn=$(kubectl get gateway $GATEWAY_NAME -n $INFRASTRUCTURE_NAMESPACE -o jsonpath='{.status.addresses[0].value}')
echo $fqdn
kubectl get gateway $GATEWAY_NAME -n $INFRASTRUCTURE_NAMESPACE -o yaml

kubectl create ns $NGINX_NAMESPACE

kubectl apply -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $NGINX_APP_NAME
  namespace: $NGINX_NAMESPACE
  labels:
    app: $NGINX_APP_NAME
spec:
  replicas: 1
  selector:
    matchLabels:
      app: $NGINX_APP_NAME
  template:
    metadata:
      labels:
        app: $NGINX_APP_NAME
    spec:
      containers:
      - name: $NGINX_APP_NAME
        image: traefik/whoami:latest
        ports:
        - containerPort: 80
        resources:
          requests:
            cpu: "100m"
            memory: "64Mi"
---
apiVersion: v1
kind: Service
metadata:
  name: $NGINX_APP_NAME
  namespace: $NGINX_NAMESPACE
  labels:
    app: $NGINX_APP_NAME
spec:
  type: ClusterIP
  selector:
    app: $NGINX_APP_NAME
  ports:
  - port: 80
    targetPort: 80
    protocol: TCP
    name: http
EOF


kubectl get all -n $NGINX_NAMESPACE


# Path-based routing for nginx
kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: $NGINX_HTTP_ROUTE
  namespace: $NGINX_NAMESPACE
spec:
  parentRefs:
  - name: $GATEWAY_NAME
    namespace: $INFRASTRUCTURE_NAMESPACE
  rules:
  - matches:
    - path:
        type: PathPrefix
        value: /nginx
    backendRefs:
    - name: $NGINX_APP_NAME
      port: 80
EOF


kubectl get httproute $NGINX_HTTP_ROUTE -n $NGINX_NAMESPACE -o yaml


# Hostname-based routing for nginx
kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: $NGINX_HTTP_ROUTE
  namespace: $NGINX_NAMESPACE
spec:
  parentRefs:
  - name: $GATEWAY_NAME
    namespace: $INFRASTRUCTURE_NAMESPACE
  hostnames:
  - "$NGINX_URL"
  rules:
  - backendRefs:
    - name: $NGINX_APP_NAME
      port: 80
EOF


TRAEFIK_NAMESPACE='traefik-ns'
TRAEFIK_HTTP_ROUTE='traefik-http-route'
TRAEFIK_APP_NAME='traefik'
TRAEFIK_URL='traefik.programmingwithwolfgang.com'

kubectl create ns $TRAEFIK_NAMESPACE

kubectl apply -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ${TRAEFIK_APP_NAME}-deployment
  namespace: $TRAEFIK_NAMESPACE
  labels:
    app: $TRAEFIK_APP_NAME
spec:
  replicas: 1
  selector:
    matchLabels:
      app: $TRAEFIK_APP_NAME
  template:
    metadata:
      labels:
        app: $TRAEFIK_APP_NAME
    spec:
      containers:
      - name: whoami
        image: traefik/whoami:latest
        ports:
        - containerPort: 80
        resources:
          requests:
            cpu: "100m"
            memory: "64Mi"
---
apiVersion: v1
kind: Service
metadata:
  name: $TRAEFIK_APP_NAME
  namespace: $TRAEFIK_NAMESPACE
  labels:
    app: $TRAEFIK_APP_NAME
spec:
  type: ClusterIP
  selector:
    app: $TRAEFIK_APP_NAME
  ports:
  - port: 80
    targetPort: 80
    protocol: TCP
    name: http
EOF

kubectl get all -n $TRAEFIK_NAMESPACE

# Path-based routing for traefik
kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: $TRAEFIK_HTTP_ROUTE
  namespace: $TRAEFIK_NAMESPACE
spec:
  parentRefs:
  - name: $GATEWAY_NAME
    namespace: $INFRASTRUCTURE_NAMESPACE
  rules:
  - matches:
    - path:
        type: PathPrefix
        value: /traefik
    backendRefs:
    - name: $TRAEFIK_APP_NAME
      port: 80
EOF

# Hostname-based routing for traefik
kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: $TRAEFIK_HTTP_ROUTE
  namespace: $TRAEFIK_NAMESPACE
spec:
  parentRefs:
  - name: $GATEWAY_NAME
    namespace: $INFRASTRUCTURE_NAMESPACE
  hostnames:
  - "$TRAEFIK_URL"
  rules:
  - backendRefs:
    - name: $TRAEFIK_APP_NAME
      port: 80
EOF


------------------------------

kubectl apply -f https://raw.githubusercontent.com/MicrosoftDocs/azure-docs/refs/heads/main/articles/application-gateway/for-containers/examples/traffic-split-scenario/deployment.yaml

kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: gateway-01
  namespace: test-infra
  annotations:
    alb.networking.azure.io/alb-namespace: alb-infra2
    alb.networking.azure.io/alb-name: alb-test
spec:
  gatewayClassName: azure-alb-external
  listeners:
  - name: http-listener
    port: 80
    protocol: HTTP
    allowedRoutes:
      namespaces:
        from: Same
EOF

kubectl get gateway gateway-01 -n test-infra -o yaml -w


kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: contoso-route
  namespace: test-infra
spec:
  parentRefs:
  - name: gateway-01
  hostnames:
  - "contoso.com"
  rules:
  - backendRefs:
    - name: backend-v1
      port: 8080
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: fabrikam-route
  namespace: test-infra
spec:
  parentRefs:
  - name: gateway-01
  hostnames:
  - "fabrikam.com"
  rules:
  - backendRefs:
    - name: backend-v2
      port: 8080
EOF

kubectl get httproute contoso-route -n test-infra -o yaml -w
kubectl get httproute fabrikam-route -n test-infra -o yaml -w

fqdn=$(kubectl get gateway gateway-01 -n test-infra -o jsonpath='{.status.addresses[0].value}')

fqdnIp=$(dig +short $fqdn)
curl -k --resolve contoso.com:80:$fqdnIp http://contoso.com | jq .pod

fqdnIp=$(dig +short $fqdn)
curl -k --resolve fabrikam.com:80:$fqdnIp http://fabrikam.com | jq .pod