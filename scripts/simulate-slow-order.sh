#!/bin/bash

set -e

echo "🐛 Simulating slow order creation scenario..."
echo ""
echo "This script will:"
echo "  1. Enable slow database writes in the database service"
echo "  2. Create an order that will be slow to process"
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

echo "📦 Configuring database service to simulate slow writes..."
kubectl set env deployment/database -n otel-demo \
    DB_SIMULATE_SLOW_WRITE=true \
    DB_SLOW_WRITE_DELAY=3.0

echo "⏳ Waiting for database pod to restart..."
kubectl rollout status deployment/database -n otel-demo --timeout=60s

echo ""
echo "✅ Database service configured for slow writes"
echo ""
echo "📝 Creating an order (this will be slow due to database lock wait)..."
echo ""

# Create an order
ORDER_DATA='{
  "customer_id": 200,
  "items": [
    {"product_id": 1, "quantity": 2, "price": 10.99},
    {"product_id": 2, "quantity": 1, "price": 5.99}
  ],
  "total": 27.97
}'

echo "Order data:"
echo "$ORDER_DATA" | jq '.'
echo ""

START_TIME=$(date +%s)
RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "${FRONTEND_URL}/api/orders" \
    -H "Content-Type: application/json" \
    -d "$ORDER_DATA")
END_TIME=$(date +%s)

HTTP_CODE=$(echo "$RESPONSE" | tail -n1)
BODY=$(echo "$RESPONSE" | sed '$d')
DURATION=$((END_TIME - START_TIME))

echo "Response (HTTP $HTTP_CODE):"
echo "$BODY" | jq '.' 2>/dev/null || echo "$BODY"
echo ""
echo "⏱️  Request duration: ${DURATION} seconds"
echo ""

if [ "$HTTP_CODE" = "201" ]; then
    ORDER_ID=$(echo "$BODY" | jq -r '.id' 2>/dev/null || echo "unknown")
    echo "✅ Order created successfully (ID: $ORDER_ID)"
    echo "   Note: This order took ${DURATION} seconds due to simulated database lock wait"
elif [ "$HTTP_CODE" = "503" ]; then
    echo "❌ Order creation failed with 503 (Service Unavailable)"
    echo "   This indicates a database write timeout or failure"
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
echo "   - error=true (to find failed requests)"
echo ""
echo "4. Look for the trace with:"
echo "   - http.method=\"POST\""
echo "   - http.url=\"/api/orders\""
echo ""
echo "5. In the trace, you should see:"
echo "   - Frontend: create_order span"
echo "   - Backend: create_order -> write_order_to_db spans"
echo "   - Database: create_order -> db_insert -> db_wait_for_lock -> db_disk_write spans"
echo ""
echo "6. The db_wait_for_lock span will show the delay (3 seconds)"
echo "   - Check the span attributes: db.lock.wait_time_ms"
echo "   - This indicates the database is waiting for a write lock"
echo ""
echo "7. To simulate write failures instead:"
echo "   kubectl set env deployment/database -n otel-demo \\"
echo "       DB_SIMULATE_SLOW_WRITE=false \\"
echo "       DB_SIMULATE_WRITE_FAILURE=true"
echo ""
echo "8. To restore normal operation:"
echo "   kubectl set env deployment/database -n otel-demo \\"
echo "       DB_SIMULATE_SLOW_WRITE=false \\"
echo "       DB_SIMULATE_WRITE_FAILURE=false"
echo ""

