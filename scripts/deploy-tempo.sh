#!/bin/bash

set -e

echo "🚀 Deploying Grafana Tempo..."

# Check if helm is installed
if ! command -v helm &> /dev/null; then
    echo "❌ helm is not installed. Please install it first:"
    echo "   brew install helm  # macOS"
    echo "   or visit: https://helm.sh/docs/intro/install/"
    exit 1
fi

# Check if cluster exists
if ! kubectl cluster-info &> /dev/null; then
    echo "❌ Kubernetes cluster is not accessible. Please create a cluster first:"
    echo "   ./scripts/setup-cluster.sh"
    exit 1
fi

# Create tempo namespace
echo "📦 Creating tempo namespace..."
kubectl apply -f k8s/tempo-namespace.yaml

# Add Grafana Helm repository
echo "📦 Adding Grafana Helm repository..."
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update

# Deploy Tempo with metrics generator enabled for Service Graph
echo "📦 Deploying Tempo with metrics generator..."
helm upgrade --install tempo grafana/tempo \
  --namespace tempo \
  --set tempo.traces.otlp.grpc.enabled=true \
  --set tempo.traces.otlp.grpc.endpoint=0.0.0.0:4317 \
  --set tempo.traces.otlp.http.enabled=true \
  --set tempo.traces.otlp.http.endpoint=0.0.0.0:4318 \
  --set serviceAccount.create=true \
  --set 'tempo.metricsGenerator.enabled=true' \
  --set 'tempo.metricsGenerator.registry.externalLabels.source=tempo' \
  --set 'tempo.metricsGenerator.storage.path=/var/tempo/generator' \
  --set 'tempo.metricsGenerator.remoteWrite[0].url=http://prometheus-operated.tempo.svc.cluster.local:9090/api/v1/write' \
  --set 'tempo.metricsGenerator.remoteWrite[0].sendExemplars=true' \
  --set 'tempo.overrides.defaults.metrics_generator.processors[0]=service-graphs' \
  --set 'tempo.overrides.defaults.metrics_generator.processors[1]=span-metrics' \
  --wait

# Create datasource configuration first (before deploying Grafana)
echo "📦 Creating Grafana datasource configuration..."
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
          tracesToLogs:
            datasourceUid: loki
            tags: ['job', 'instance', 'pod', 'namespace']
            mappedTags: [{ key: 'service.name', value: 'service' }]
            mapTagNamesEnabled: false
            spanStartTimeShift: '1h'
            spanEndTimeShift: '1h'
            filterByTraceID: false
            filterBySpanID: false
          tracesToMetrics:
            datasourceUid: prometheus
            tags: [{ key: 'service.name', value: 'service' }, { key: 'job' }]
            queries:
              - name: 'Sample query'
                query: 'sum(rate(tempo_spanmetrics_latency_bucket{$$__tags}[5m]))'
          serviceMap:
            datasourceUid: prometheus
            enabled: true
          nodeGraph:
            enabled: true
          search:
            hide: false
          lokiSearch:
            datasourceUid: loki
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

# Add Prometheus Community Helm repository
echo "📦 Adding Prometheus Community Helm repository..."
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts 2>/dev/null || true
helm repo update

# Deploy Prometheus to scrape Tempo metrics
echo "📦 Deploying Prometheus..."
helm upgrade --install prometheus prometheus-community/prometheus \
  --namespace tempo \
  --set server.retention=24h \
  --set server.persistentVolume.enabled=false \
  --set server.extraArgs[0]="--storage.tsdb.path=/prometheus" \
  --set server.extraArgs[1]="--storage.tsdb.retention.time=24h" \
  --set 'server.extraScrapeConfigs[0].job_name=tempo' \
  --set 'server.extraScrapeConfigs[0].kubernetes_sd_configs[0].role=pod' \
  --set 'server.extraScrapeConfigs[0].kubernetes_sd_configs[0].namespaces[0].names[0]=tempo' \
  --set 'server.extraScrapeConfigs[0].relabel_configs[0].source_labels[0]=__meta_kubernetes_pod_label_app_kubernetes_io_name' \
  --set 'server.extraScrapeConfigs[0].relabel_configs[0].action=keep' \
  --set 'server.extraScrapeConfigs[0].relabel_configs[0].regex=tempo' \
  --set 'server.extraScrapeConfigs[0].relabel_configs[1].source_labels[0]=__meta_kubernetes_pod_ip' \
  --set 'server.extraScrapeConfigs[0].relabel_configs[1].action=replace' \
  --set 'server.extraScrapeConfigs[0].relabel_configs[1].target_label=__address__' \
  --set 'server.extraScrapeConfigs[0].relabel_configs[1].replacement=\${1}:3200' \
  --set 'server.serviceAccount.create=true' \
  --set 'server.serviceAccount.name=prometheus-server' \
  --set 'rbac.create=true' \
  --set 'rbac.pspEnabled=false' \
  --wait || echo "Note: Using alternative Prometheus configuration"

# Create RBAC resources for Prometheus (full permissions for demo)
echo "📦 Creating RBAC resources for Prometheus..."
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

# If the above fails, create a simple Prometheus deployment with RBAC
if ! kubectl get deployment prometheus-server -n tempo &> /dev/null; then
    echo "📦 Creating simple Prometheus deployment with RBAC..."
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

# Patch existing Prometheus deployments to use the correct service account
echo "📦 Updating existing Prometheus deployments to use correct service account..."
for deployment in $(kubectl get deployment -n tempo -o name | grep -i prometheus); do
    kubectl patch $deployment -n tempo -p '{"spec":{"template":{"spec":{"serviceAccountName":"prometheus-server"}}}}' || true
done

# Wait for Prometheus to be ready
echo "⏳ Waiting for Prometheus to be ready..."
kubectl wait --for=condition=ready pod -l app=prometheus -n tempo --timeout=300s || \
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=prometheus -n tempo --timeout=300s || true

# Update Prometheus ConfigMap with correct scrape configuration
echo "📦 Updating Prometheus configuration..."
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

# Restart Prometheus pods to pick up the new service account and configuration
echo "🔄 Restarting Prometheus pods to apply new service account and configuration..."
kubectl rollout restart deployment/prometheus-server -n tempo 2>/dev/null || \
for deployment in $(kubectl get deployment -n tempo -o name | grep -i prometheus); do
    kubectl rollout restart $deployment -n tempo || true
done

# Deploy Grafana with datasource ConfigMap mounted
echo "📦 Deploying Grafana..."
helm upgrade --install grafana grafana/grafana \
  --namespace tempo \
  --set adminPassword=admin \
  --set service.type=ClusterIP \
  --set service.port=3000 \
  --set 'extraConfigmapMounts[0].name=grafana-datasources' \
  --set 'extraConfigmapMounts[0].mountPath=/etc/grafana/provisioning/datasources' \
  --set 'extraConfigmapMounts[0].configMap=grafana-datasources' \
  --set 'extraConfigmapMounts[0].readOnly=true' \
  --wait

echo "✅ Grafana Tempo deployed successfully!"
echo ""
echo "📋 To access Grafana:"
echo "   kubectl port-forward -n tempo svc/grafana 3000:3000"
echo "   Then open http://localhost:3000 (admin/admin)"
echo ""
echo "⏳ Waiting for all pods to be ready..."
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=tempo -n tempo --timeout=300s
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=grafana -n tempo --timeout=300s

echo "✅ All Tempo components are ready!"


