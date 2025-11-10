#!/bin/bash

set -e

echo "🐛 Simulating failed order creation scenario..."
echo ""
echo "This script will:"
echo "  1. Enable database write failures in the database service"
echo "  2. Create an order that will fail to write to the database"
echo "  3. Show you how to troubleshoot using traces in Grafana"
echo ""

FRONTEND_URL="http://localhost:8080"

# Check if frontend is accessible
if ! curl -s "${FRONTEND_URL}/health" > /dev/null; then
    echo "❌ Frontend service is not accessible. Please start port-forwarding:"
    echo "   kubectl port-forward -n otel-demo svc/frontend-service 8080:80"
    exit 1
fi

# Check if database deployment exists
if ! kubectl get deployment database -n otel-demo &> /dev/null; then
    echo "❌ Database deployment not found. Please deploy the application first:"
    echo "   ./scripts/deploy-app.sh"
    exit 1
fi

echo "📦 Configuring database service to simulate write failures..."
kubectl set env deployment/database -n otel-demo \
    DB_SIMULATE_SLOW_WRITE=false \
    DB_SIMULATE_WRITE_FAILURE=true \
    DB_FAILURE_PROBABILITY=1.0

echo "⏳ Waiting for database pod to restart..."
kubectl rollout status deployment/database -n otel-demo --timeout=60s

echo ""
echo "✅ Database service configured for write failures"
echo ""
echo "📝 Creating an order (this will fail due to database write error)..."
echo ""

# Create an order
ORDER_DATA='{
  "customer_id": 201,
  "items": [
    {"product_id": 1, "quantity": 3, "price": 10.99},
    {"product_id": 2, "quantity": 2, "price": 5.99}
  ],
  "total": 44.95
}'

echo "Order data:"
echo "$ORDER_DATA" | jq '.'
echo ""

RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "${FRONTEND_URL}/api/orders" \
    -H "Content-Type: application/json" \
    -d "$ORDER_DATA")

HTTP_CODE=$(echo "$RESPONSE" | tail -n1)
BODY=$(echo "$RESPONSE" | sed '$d')

echo "Response (HTTP $HTTP_CODE):"
echo "$BODY" | jq '.' 2>/dev/null || echo "$BODY"
echo ""

if [ "$HTTP_CODE" = "503" ]; then
    ERROR_CODE=$(echo "$BODY" | jq -r '.error_code' 2>/dev/null || echo "unknown")
    echo "❌ Order creation failed with 503 (Service Unavailable)"
    echo "   Error code: $ERROR_CODE"
    echo "   This indicates a database write failure"
elif [ "$HTTP_CODE" = "201" ]; then
    echo "⚠️  Order created successfully (failure simulation may not have triggered)"
    echo "   Try running the script again - failures are probabilistic"
else
    echo "⚠️  Unexpected response code: $HTTP_CODE"
fi

echo ""
echo "🔍 Troubleshooting Steps:"
echo ""
echo "1. Open Grafana:"
echo "   kubectl port-forward -n tempo svc/grafana 3000:3000"
echo "   Then open http://localhost:3000 (admin/admin)"
echo ""
echo "2. Navigate to Explore > Tempo"
echo ""
echo "3. Search for traces with:"
echo "   - service.name=\"frontend-service\""
echo "   - service.name=\"backend-service\""
echo "   - service.name=\"database-service\""
echo "   - error=true"
echo ""
echo "4. Look for the trace with:"
echo "   - http.method=\"POST\""
echo "   - http.url=\"/api/orders\""
echo "   - http.status_code=503"
echo ""
echo "5. In the trace, you should see:"
echo "   - Frontend: create_order span (with error)"
echo "   - Backend: create_order -> write_order_to_db spans (with error)"
echo "   - Database: create_order -> db_insert span (with error)"
echo ""
echo "6. The db_insert span will show:"
echo "   - error.type=\"DatabaseWriteError\""
echo "   - error.code=\"DB_WRITE_TIMEOUT\""
echo "   - error.message=\"Failed to acquire write lock on orders table\""
echo ""
echo "7. Check the span attributes for:"
echo "   - db.failure_check.chance (random value)"
echo "   - db.failure_check.threshold (0.5 or 1.0)"
echo "   - This shows why the failure occurred"
echo ""
echo "8. To simulate slow writes instead:"
echo "   kubectl set env deployment/database -n otel-demo \\"
echo "       DB_SIMULATE_SLOW_WRITE=true \\"
echo "       DB_SIMULATE_WRITE_FAILURE=false"
echo ""
echo "9. To restore normal operation:"
echo "   kubectl set env deployment/database -n otel-demo \\"
echo "       DB_SIMULATE_SLOW_WRITE=false \\"
echo "       DB_SIMULATE_WRITE_FAILURE=false"
echo ""

