#!/bin/bash

set -e

echo "🧹 Cleaning up OpenTelemetry demo environment..."

# Check if cluster exists
if kind get clusters | grep -q "^otel-demo$"; then
    echo "🗑️  Deleting Kind cluster 'otel-demo'..."
    kind delete cluster --name otel-demo
    echo "✅ Cluster deleted"
else
    echo "ℹ️  Cluster 'otel-demo' does not exist"
fi

echo ""
echo "✅ Cleanup complete!"


