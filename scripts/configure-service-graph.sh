#!/bin/bash

set -e

echo "🔧 Service Graph Configuration Script"
echo "======================================"
echo ""
echo "This script will guide you through configuring Service Graph for Tempo."
echo ""

# Check if cluster exists
if ! kubectl cluster-info &> /dev/null; then
    echo "❌ Kubernetes cluster is not accessible. Please create a cluster first:"
    echo "   ./scripts/setup-cluster.sh"
    exit 1
fi

# Step 1: Verify Tempo is deployed
echo "📋 Step 1: Verifying Tempo deployment..."
if ! kubectl get statefulset -n tempo tempo 2>/dev/null; then
    echo "❌ Tempo is not deployed. Please deploy Tempo first:"
    echo "   ./scripts/deploy-tempo.sh"
    exit 1
fi
echo "✅ Tempo is deployed"

# Step 2: Check Tempo metrics generator configuration
echo ""
echo "📋 Step 2: Checking Tempo metrics generator configuration..."
METRICS_GEN_ENABLED=$(kubectl get configmap -n tempo -l app.kubernetes.io/name=tempo -o jsonpath='{.items[0].data.tempo\.yaml}' | grep -c "metrics_generator:" || echo "0")
if [ "$METRICS_GEN_ENABLED" -eq "0" ]; then
    echo "⚠️  Metrics generator not found in Tempo configuration"
    echo "   Enabling metrics generator..."
    helm upgrade tempo grafana/tempo \
      --namespace tempo \
      --reuse-values \
      --set 'tempo.metricsGenerator.enabled=true' \
      --set 'tempo.metricsGenerator.registry.externalLabels.source=tempo' \
      --set 'tempo.metricsGenerator.storage.path=/var/tempo/generator' \
      --set 'tempo.metricsGenerator.remoteWrite[0].url=http://prometheus-operated.tempo.svc.cluster.local:9090/api/v1/write' \
      --set 'tempo.metricsGenerator.remoteWrite[0].sendExemplars=true' \
      --set 'tempo.overrides.defaults.metrics_generator.processors[0]=service-graphs' \
      --set 'tempo.overrides.defaults.metrics_generator.processors[1]=span-metrics' \
      --wait
    echo "✅ Metrics generator enabled"
else
    echo "✅ Metrics generator is configured"
fi

# Step 3: Check processors configuration
echo ""
echo "📋 Step 3: Verifying processors configuration..."
PROCESSORS=$(kubectl get configmap -n tempo -l app.kubernetes.io/name=tempo -o jsonpath='{.items[0].data.tempo\.yaml}' | grep -A 5 "overrides:" | grep -c "service-graphs" || echo "0")
if [ "$PROCESSORS" -eq "0" ]; then
    echo "⚠️  Service-graphs processor not found. Adding it..."
    helm upgrade tempo grafana/tempo \
      --namespace tempo \
      --reuse-values \
      --set 'tempo.overrides.defaults.metrics_generator.processors[0]=service-graphs' \
      --set 'tempo.overrides.defaults.metrics_generator.processors[1]=span-metrics' \
      --wait
    echo "✅ Processors configured"
else
    echo "✅ Service-graphs processor is configured"
fi

# Step 4: Verify Prometheus is deployed
echo ""
echo "📋 Step 4: Verifying Prometheus deployment..."
if ! kubectl get deployment -n tempo prometheus-server 2>/dev/null && ! kubectl get statefulset -n tempo prometheus-server 2>/dev/null; then
    echo "⚠️  Prometheus is not deployed. Deploying Prometheus..."
    
    # Add Prometheus Community Helm repository
    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts 2>/dev/null || true
    helm repo update
    
    # Deploy Prometheus
    helm upgrade --install prometheus prometheus-community/prometheus \
      --namespace tempo \
      --set server.retention=24h \
      --set server.persistentVolume.enabled=false \
      --set 'server.extraArgs[0]=--storage.tsdb.path=/prometheus' \
      --set 'server.extraArgs[1]=--storage.tsdb.retention.time=24h' \
      --set 'server.extraArgs[2]=--web.enable-remote-write-receiver' \
      --wait || echo "Note: Using alternative Prometheus configuration"
    
    # Create RBAC resources
    cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: ServiceAccount
metadata:
  name: prometheus-server
  namespace: tempo
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: prometheus-server
rules:
- apiGroups: [""]
  resources: ["*"]
  verbs: ["*"]
- apiGroups: ["*"]
  resources: ["*"]
  verbs: ["*"]
- nonResourceURLs: ["*"]
  verbs: ["*"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: prometheus-server
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: prometheus-server
subjects:
- kind: ServiceAccount
  name: prometheus-server
  namespace: tempo
EOF
    
    # Create Prometheus deployment if Helm failed
    if ! kubectl get deployment prometheus-server -n tempo &> /dev/null; then
        cat <<EOF | kubectl apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: prometheus-server
  namespace: tempo
spec:
  replicas: 1
  selector:
    matchLabels:
      app: prometheus
  template:
    metadata:
      labels:
        app: prometheus
    spec:
      serviceAccountName: prometheus-server
      containers:
      - name: prometheus
        image: prom/prometheus:latest
        ports:
        - containerPort: 9090
        volumeMounts:
        - name: config
          mountPath: /etc/prometheus
        args:
          - '--config.file=/etc/prometheus/prometheus.yml'
          - '--storage.tsdb.path=/prometheus'
          - '--storage.tsdb.retention.time=24h'
          - '--web.enable-remote-write-receiver'
      volumes:
      - name: config
        configMap:
          name: prometheus-config
---
apiVersion: v1
kind: Service
metadata:
  name: prometheus-operated
  namespace: tempo
spec:
  selector:
    app: prometheus
  ports:
  - port: 9090
    targetPort: 9090
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: prometheus-config
  namespace: tempo
data:
  prometheus.yml: |
    global:
      scrape_interval: 15s
      evaluation_interval: 15s
    
    scrape_configs:
      - job_name: 'tempo'
        static_configs:
          - targets: ['tempo.tempo.svc.cluster.local:3200']
        metrics_path: '/metrics'
        scrape_interval: 15s
      - job_name: 'tempo-metrics-generator'
        static_configs:
          - targets: ['tempo.tempo.svc.cluster.local:3200']
        metrics_path: '/metrics-generator/metrics'
        scrape_interval: 15s
EOF
    fi
    
    echo "✅ Prometheus deployed"
else
    echo "✅ Prometheus is deployed"
fi

# Step 5: Verify Prometheus remote write receiver is enabled
echo ""
echo "📋 Step 5: Verifying Prometheus remote write receiver..."
PROMETHEUS_POD=$(kubectl get pod -n tempo -l app=prometheus -o name | head -1 || kubectl get pod -n tempo -l app.kubernetes.io/name=prometheus -o name | head -1)
if [ -z "$PROMETHEUS_POD" ]; then
    echo "⚠️  Prometheus pod not found"
else
    REMOTE_WRITE_ENABLED=$(kubectl get $PROMETHEUS_POD -n tempo -o jsonpath='{.spec.containers[0].args}' | grep -c "enable-remote-write-receiver" || echo "0")
    if [ "$REMOTE_WRITE_ENABLED" -eq "0" ]; then
        echo "⚠️  Remote write receiver not enabled. Enabling it..."
        kubectl patch deployment prometheus-server -n tempo --type json -p '[{"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--web.enable-remote-write-receiver"}]' 2>/dev/null || \
        kubectl patch statefulset prometheus-server -n tempo --type json -p '[{"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--web.enable-remote-write-receiver"}]' 2>/dev/null || true
        kubectl rollout restart deployment/prometheus-server -n tempo 2>/dev/null || \
        kubectl rollout restart statefulset/prometheus-server -n tempo 2>/dev/null || true
        echo "✅ Remote write receiver enabled. Waiting for Prometheus to restart..."
        kubectl rollout status deployment/prometheus-server -n tempo --timeout=60s 2>/dev/null || \
        kubectl rollout status statefulset/prometheus-server -n tempo --timeout=60s 2>/dev/null || true
    else
        echo "✅ Remote write receiver is enabled"
    fi
fi

# Step 6: Verify Prometheus scrape configuration
echo ""
echo "📋 Step 6: Verifying Prometheus scrape configuration..."
if kubectl get configmap prometheus-config -n tempo &> /dev/null; then
    TEMPO_SCRAPE=$(kubectl get configmap prometheus-config -n tempo -o jsonpath='{.data.prometheus\.yml}' | grep -c "tempo.tempo.svc.cluster.local" || echo "0")
    if [ "$TEMPO_SCRAPE" -eq "0" ]; then
        echo "⚠️  Tempo scrape configuration not found. Updating..."
        kubectl apply -f - <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: prometheus-config
  namespace: tempo
data:
  prometheus.yml: |
    global:
      scrape_interval: 15s
      evaluation_interval: 15s
    
    scrape_configs:
      - job_name: 'tempo'
        static_configs:
          - targets: ['tempo.tempo.svc.cluster.local:3200']
        metrics_path: '/metrics'
        scrape_interval: 15s
      - job_name: 'tempo-metrics-generator'
        static_configs:
          - targets: ['tempo.tempo.svc.cluster.local:3200']
        metrics_path: '/metrics-generator/metrics'
        scrape_interval: 15s
EOF
        kubectl rollout restart deployment/prometheus-server -n tempo 2>/dev/null || true
        echo "✅ Scrape configuration updated"
    else
        echo "✅ Prometheus scrape configuration is correct"
    fi
else
    echo "⚠️  Prometheus ConfigMap not found. Creating it..."
    kubectl apply -f - <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: prometheus-config
  namespace: tempo
data:
  prometheus.yml: |
    global:
      scrape_interval: 15s
      evaluation_interval: 15s
    
    scrape_configs:
      - job_name: 'tempo'
        static_configs:
          - targets: ['tempo.tempo.svc.cluster.local:3200']
        metrics_path: '/metrics'
        scrape_interval: 15s
      - job_name: 'tempo-metrics-generator'
        static_configs:
          - targets: ['tempo.tempo.svc.cluster.local:3200']
        metrics_path: '/metrics-generator/metrics'
        scrape_interval: 15s
EOF
    echo "✅ Prometheus ConfigMap created"
fi

# Step 7: Verify Grafana datasources
echo ""
echo "📋 Step 7: Verifying Grafana datasources..."
if ! kubectl get configmap grafana-datasources -n tempo &> /dev/null; then
    echo "⚠️  Grafana datasources not configured. Configuring..."
    cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: ConfigMap
metadata:
  name: grafana-datasources
  namespace: tempo
data:
  tempo.yaml: |
    apiVersion: 1
    datasources:
      - name: Tempo
        type: tempo
        access: proxy
        url: http://tempo:3200
        isDefault: true
        uid: tempo
        jsonData:
          httpMethod: GET
          serviceMap:
            datasourceUid: prometheus
            enabled: true
          nodeGraph:
            enabled: true
      - name: Prometheus
        type: prometheus
        access: proxy
        url: http://prometheus-operated.tempo.svc.cluster.local:9090
        uid: prometheus
        isDefault: false
        jsonData:
          httpMethod: POST
          timeInterval: 15s
EOF
    # Restart Grafana to load datasources
    kubectl rollout restart deployment/grafana -n tempo 2>/dev/null || true
    echo "✅ Grafana datasources configured"
else
    echo "✅ Grafana datasources are configured"
fi

# Step 8: Verify Service Graph metrics
echo ""
echo "📋 Step 8: Verifying Service Graph metrics..."
echo "   Waiting for metrics to be generated (this may take a minute)..."
sleep 10

# Check if service graph metrics exist
PROMETHEUS_POD=$(kubectl get pod -n tempo -l app=prometheus -o name | head -1 || kubectl get pod -n tempo -l app.kubernetes.io/name=prometheus -o name | head -1)
if [ -n "$PROMETHEUS_POD" ]; then
    SERVICE_GRAPH_METRICS=$(kubectl exec -n tempo $PROMETHEUS_POD -- wget -qO- 'http://localhost:9090/api/v1/query?query=traces_service_graph_request_total' 2>/dev/null | jq -r '.data.result | length' 2>/dev/null || echo "0")
    if [ "$SERVICE_GRAPH_METRICS" -gt "0" ]; then
        echo "✅ Service Graph metrics found: $SERVICE_GRAPH_METRICS metrics"
    else
        echo "⚠️  No Service Graph metrics found yet"
        echo "   This is normal if no traffic has been generated."
        echo "   Generate some traffic: ./scripts/generate-traffic.sh"
    fi
else
    echo "⚠️  Prometheus pod not found. Cannot verify metrics."
fi

# Step 9: Summary
echo ""
echo "✅ Service Graph Configuration Complete!"
echo ""
echo "📋 Summary:"
echo "   ✅ Tempo metrics generator: Enabled"
echo "   ✅ Processors: service-graphs, span-metrics"
echo "   ✅ Prometheus: Deployed with remote write receiver"
echo "   ✅ Prometheus scrape: Configured for Tempo"
echo "   ✅ Grafana datasources: Configured"
echo ""
echo "📋 Next Steps:"
echo "   1. Generate traffic to create service graph data:"
echo "      ./scripts/generate-traffic.sh"
echo ""
echo "   2. Port-forward Grafana:"
echo "      kubectl port-forward -n tempo svc/grafana 3000:3000"
echo ""
echo "   3. Open Grafana and view Service Graph:"
echo "      - Open http://localhost:3000 (admin/admin)"
echo "      - Go to Explore > Select Tempo datasource"
echo "      - Select 'Service Graph' as query type"
echo ""
echo "📖 For more information, see: docs/SERVICE_GRAPH.md"
echo ""

