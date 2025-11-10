#!/bin/bash

set -e

echo "🚀 Generating traffic to create traces..."

FRONTEND_URL="http://localhost:8080"

# Check if frontend is accessible
if ! curl -s "${FRONTEND_URL}/health" > /dev/null; then
    echo "❌ Frontend service is not accessible. Please start port-forwarding:"
    echo "   kubectl port-forward -n otel-demo svc/frontend-service 8080:80"
    exit 1
fi

echo "📊 Generating traffic..."

# Generate successful requests
echo "  ✅ Generating successful requests..."
for i in {1..5}; do
    echo "    Request $i: GET /api/orders/1"
    curl -s "${FRONTEND_URL}/api/orders/1" > /dev/null
    sleep 1
done

# Generate error requests (order not found)
echo "  ❌ Generating error requests (order not found)..."
for i in {1..3}; do
    echo "    Request $i: GET /api/orders/999"
    curl -s "${FRONTEND_URL}/api/orders/999" > /dev/null
    sleep 1
done

# Generate successful requests again
echo "  ✅ Generating more successful requests..."
for i in {1..3}; do
    echo "    Request $i: GET /api/orders/2"
    curl -s "${FRONTEND_URL}/api/orders/2" > /dev/null
    sleep 1
done

echo ""
echo "✅ Traffic generation complete!"
echo ""
echo "📋 View traces in Grafana:"
echo "   1. kubectl port-forward -n tempo svc/grafana 3000:3000"
echo "   2. Open http://localhost:3000"
echo "   3. Navigate to Explore > Tempo"
echo "   4. Search for traces with service.name='frontend-service'"


