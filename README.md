# OpenTelemetry Tracing Demo

A complete demo environment for implementing and demonstrating OpenTelemetry distributed tracing in a microservices architecture.

## Overview

This demo includes:

- **Kind Cluster**: Local Kubernetes cluster for running the application
- **Grafana Tempo**: Distributed tracing backend for storing traces
- **Grafana**: Visualization dashboard for viewing traces
- **Flask Application**: Multi-component Python application with:
  - Frontend service (API Gateway)
  - Backend service (Business Logic)
  - Database service (Data Layer)

## Quick Start

```bash
# 1. Create the kind cluster
./scripts/setup-cluster.sh

# 2. Deploy Grafana Tempo
./scripts/deploy-tempo.sh

# 3. Deploy the application
./scripts/deploy-app.sh

# 4. Access Grafana (in a separate terminal)
kubectl port-forward -n tempo svc/grafana 3000:3000
# Open http://localhost:3000 (admin/admin)

# 5. Access the application (in a separate terminal)
kubectl port-forward -n otel-demo svc/frontend-service 8080:80
# Open http://localhost:8080

# 6. Generate traffic
./scripts/generate-traffic.sh
```

## Documentation

Comprehensive documentation is available in the `docs/` folder:

- [README.md](docs/README.md) - Overview and table of contents
- [SETUP.md](docs/SETUP.md) - Detailed setup instructions
- [IMPLEMENTATION.md](docs/IMPLEMENTATION.md) - OpenTelemetry implementation details
- [BEST_PRACTICES.md](docs/BEST_PRACTICES.md) - Best practices for implementing OpenTelemetry
- [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) - Using traces for troubleshooting
- [SERVICE_GRAPH.md](docs/SERVICE_GRAPH.md) - Service Graph view for visualizing service dependencies
- [ARCHITECTURE.md](docs/ARCHITECTURE.md) - Architecture diagram and component overview

## Architecture

```
┌─────────────┐
│   Frontend  │ ──┐
│   (Flask)   │   │
└─────────────┘   │
                  │ HTTP Requests
┌─────────────┐   │
│   Backend   │ ◄─┘
│   (Flask)   │ ──┐
└─────────────┘   │
                  │ HTTP Requests
┌─────────────┐   │
│  Database   │ ◄─┘
│   Service   │
└─────────────┘

All services send traces to ──► Grafana Tempo
```

## Project Structure

```
otel/
├── app/                    # Application code
│   ├── frontend/          # Frontend service
│   ├── backend/           # Backend service
│   └── database/          # Database service
├── docs/                  # Documentation
│   ├── README.md
│   ├── SETUP.md
│   ├── IMPLEMENTATION.md
│   ├── BEST_PRACTICES.md
│   └── TROUBLESHOOTING.md
├── k8s/                   # Kubernetes manifests
│   ├── namespace.yaml
│   ├── frontend-deployment.yaml
│   ├── backend-deployment.yaml
│   ├── database-deployment.yaml
│   └── tempo-namespace.yaml
├── kind/                  # Kind cluster configuration
│   └── cluster-config.yaml
├── scripts/               # Setup and deployment scripts
│   ├── setup-cluster.sh
│   ├── deploy-tempo.sh
│   ├── deploy-app.sh
│   ├── generate-traffic.sh
│   ├── configure-service-graph.sh
│   ├── simulate-slow-order.sh
│   ├── simulate-failed-order.sh
│   └── cleanup.sh
└── README.md             # This file
```

## Features

### OpenTelemetry Implementation

- **Auto-instrumentation**: Flask and HTTP requests are automatically instrumented
- **Manual instrumentation**: Custom spans for business logic
- **Context propagation**: Trace context flows through all services
- **Error handling**: Exceptions are recorded in spans
- **Rich attributes**: Business context is added to spans

### Demo Scenarios

1. **Normal Request Flow**: Trace a successful request through all services
2. **Error Handling**: Trace an error (order not found) through the system
3. **Performance Analysis**: Identify bottlenecks using trace timing
4. **Troubleshooting**: Use traces to debug issues
5. **Service Graph**: Visualize service dependencies and interactions

### Service Graph

- **Service Graph View**: Visual representation of service relationships
- **Request Rates**: Monitor requests per second between services
- **Error Rates**: Track error rates between services
- **Latency Metrics**: Analyze latency between services

## Prerequisites

- Docker Desktop (or Docker Engine + Docker Compose)
- kubectl
- kind (Kubernetes in Docker)
- Python 3.9+ (for local development)
- Helm 3.x (for deploying Tempo)

## Cleanup

To remove all resources:

```bash
./scripts/cleanup.sh
```

This will delete the Kind cluster and all associated resources.

## Troubleshooting

### Cluster Issues

```bash
# Check cluster status
kubectl cluster-info --context kind-otel-demo

# Check nodes
kubectl get nodes

# Check pods
kubectl get pods -A
```

### Application Issues

```bash
# Check application pods
kubectl get pods -n otel-demo

# View logs
kubectl logs -n otel-demo deployment/frontend
kubectl logs -n otel-demo deployment/backend
kubectl logs -n otel-demo deployment/database
```

### Tempo Issues

```bash
# Check Tempo pods
kubectl get pods -n tempo

# View Tempo logs
kubectl logs -n tempo deployment/tempo
kubectl logs -n tempo deployment/grafana
```

## Service Graph Configuration

The Service Graph feature is automatically configured when you deploy Tempo. However, if you need to configure it manually or verify the setup, follow these steps:

### Quick Setup

The Service Graph is automatically configured when you run:
```bash
./scripts/deploy-tempo.sh
```

This script configures:
- Tempo with metrics generator enabled
- Prometheus with remote write receiver enabled
- Grafana with Tempo and Prometheus datasources
- RBAC permissions for Prometheus

### Manual Configuration

If you need to configure Service Graph manually, use the step-by-step script:

```bash
./scripts/configure-service-graph.sh
```

This script will guide you through:
1. Verifying Tempo metrics generator is enabled
2. Configuring Prometheus remote write receiver
3. Setting up Prometheus scrape configuration
4. Configuring Grafana datasources
5. Verifying Service Graph is working

### Viewing Service Graph

1. **Port-forward Grafana**:
   ```bash
   kubectl port-forward -n tempo svc/grafana 3000:3000
   ```

2. **Open Grafana**: http://localhost:3000 (admin/admin)

3. **Navigate to Service Graph**:
   - Go to **Explore** > Select **Tempo** datasource
   - Select **Service Graph** as the query type
   - View the service graph showing relationships between services

4. **Generate Traffic** (if needed):
   ```bash
   ./scripts/generate-traffic.sh
   ```

For detailed information, see [SERVICE_GRAPH.md](docs/SERVICE_GRAPH.md).

## Next Steps

1. Read the [SETUP.md](docs/SETUP.md) for detailed setup instructions
2. Review [IMPLEMENTATION.md](docs/IMPLEMENTATION.md) to understand the OpenTelemetry implementation
3. Check [BEST_PRACTICES.md](docs/BEST_PRACTICES.md) for implementation best practices
4. Explore [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) to learn how to use traces for debugging
5. Configure [Service Graph](docs/SERVICE_GRAPH.md) to visualize service dependencies

## License

This is a demo project for educational purposes.


