fqdn=$(kubectl get gateway gateway-01 -n test-infra -o jsonpath='{.status.addresses[0].value}')
fqdnIP=$(dig +short $fqdn)
while true; do
    curl -k --resolve traffic-split.com:80:$fqdnIP http://traffic-split.com -H 'Connection: close' --silent | jq .pod
    sleep 1
done
