#!/bin/bash

set -e

echo "🚀 Setting up Kind cluster for OpenTelemetry demo..."

# Check if kind is installed
if ! command -v kind &> /dev/null; then
    echo "❌ kind is not installed. Please install it first:"
    echo "   brew install kind  # macOS"
    echo "   or visit: https://kind.sigs.k8s.io/docs/user/quick-start/#installation"
    exit 1
fi

# Check if kubectl is installed
if ! command -v kubectl &> /dev/null; then
    echo "❌ kubectl is not installed. Please install it first:"
    echo "   brew install kubectl  # macOS"
    echo "   or visit: https://kubernetes.io/docs/tasks/tools/"
    exit 1
fi

# Check if cluster already exists
if kind get clusters | grep -q "^otel-demo$"; then
    echo "⚠️  Cluster 'otel-demo' already exists. Deleting it first..."
    kind delete cluster --name otel-demo
fi

# Create the cluster
echo "📦 Creating Kind cluster 'otel-demo'..."
kind create cluster --name otel-demo --config kind/cluster-config.yaml

# Wait for cluster to be ready
echo "⏳ Waiting for cluster to be ready..."
kubectl wait --for=condition=Ready nodes --all --timeout=300s

# Set kubectl context
kubectl config use-context kind-otel-demo

echo "✅ Kind cluster 'otel-demo' is ready!"
echo ""
echo "📋 Cluster info:"
kubectl cluster-info --context kind-otel-demo


