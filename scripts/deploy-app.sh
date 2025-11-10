#!/bin/bash

set -e

echo "🚀 Building and deploying application..."

# Check if Docker is installed
if ! command -v docker &> /dev/null; then
    echo "❌ Docker is not installed. Please install it first."
    exit 1
fi

# Check if cluster exists
if ! kubectl cluster-info &> /dev/null; then
    echo "❌ Kubernetes cluster is not accessible. Please create a cluster first:"
    echo "   ./scripts/setup-cluster.sh"
    exit 1
fi

# Create namespace
echo "📦 Creating otel-demo namespace..."
kubectl apply -f k8s/namespace.yaml

# Build Docker images
echo "🔨 Building Docker images..."

# Build frontend
echo "  Building frontend..."
docker build -t frontend-service:latest app/frontend/
kind load docker-image frontend-service:latest --name otel-demo

# Build backend
echo "  Building backend..."
docker build -t backend-service:latest app/backend/
kind load docker-image backend-service:latest --name otel-demo

# Build database
echo "  Building database..."
docker build -t database-service:latest app/database/
kind load docker-image database-service:latest --name otel-demo

# Deploy services
echo "📦 Deploying services..."
kubectl apply -f k8s/database-deployment.yaml
kubectl apply -f k8s/backend-deployment.yaml
kubectl apply -f k8s/frontend-deployment.yaml

# Wait for deployments
echo "⏳ Waiting for deployments to be ready..."
kubectl wait --for=condition=available deployment/database -n otel-demo --timeout=300s
kubectl wait --for=condition=available deployment/backend -n otel-demo --timeout=300s
kubectl wait --for=condition=available deployment/frontend -n otel-demo --timeout=300s

echo "✅ Application deployed successfully!"
echo ""
echo "📋 To access the application:"
echo "   kubectl port-forward -n otel-demo svc/frontend-service 8080:80"
echo "   Then open http://localhost:8080"
echo ""
echo "📋 Service endpoints:"
echo "   Frontend: http://localhost:8080/api/orders/1"
echo "   Backend:  http://localhost:8080/api/orders/1"
echo "   Database: http://localhost:8080/api/orders/1"
echo ""
echo "💡 Generate traffic:"
echo "   ./scripts/generate-traffic.sh"


