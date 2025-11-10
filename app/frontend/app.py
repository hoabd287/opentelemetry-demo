"""
Frontend Service - API Gateway
This service acts as the entry point and routes requests to backend services.
"""
import os
from flask import Flask, jsonify, request
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.resources import Resource
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.instrumentation.requests import RequestsInstrumentor
import requests

# Initialize OpenTelemetry
resource = Resource.create({
    "service.name": "frontend-service",
    "service.version": "1.0.0",
    "deployment.environment": "demo"
})

trace.set_tracer_provider(TracerProvider(resource=resource))

otlp_endpoint = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://tempo.tempo.svc.cluster.local:4317")
otlp_exporter = OTLPSpanExporter(
    endpoint=otlp_endpoint,
    insecure=True
)

span_processor = BatchSpanProcessor(otlp_exporter)
trace.get_tracer_provider().add_span_processor(span_processor)

# Create Flask app
app = Flask(__name__)

# Instrument Flask
FlaskInstrumentor().instrument_app(app)
RequestsInstrumentor().instrument()

# Get backend URL from environment
BACKEND_URL = os.getenv("BACKEND_URL", "http://backend-service:5000")
tracer = trace.get_tracer(__name__)

@app.route("/health", methods=["GET"])
def health():
    """Health check endpoint"""
    return jsonify({"status": "healthy", "service": "frontend"}), 200

@app.route("/api/orders/<int:order_id>", methods=["GET"])
def get_order(order_id):
    """
    Get order details by ID
    This endpoint demonstrates distributed tracing across services
    """
    with tracer.start_as_current_span("get_order") as span:
        span.set_attribute("order.id", order_id)
        span.set_attribute("http.method", "GET")
        span.set_attribute("http.url", f"/api/orders/{order_id}")
        
        try:
            # Make request to backend service
            backend_url = f"{BACKEND_URL}/orders/{order_id}"
            span.set_attribute("backend.url", backend_url)
            
            response = requests.get(backend_url, timeout=5)
            span.set_attribute("http.status_code", response.status_code)
            
            if response.status_code == 200:
                return jsonify(response.json()), 200
            elif response.status_code == 404:
                span.set_attribute("error", True)
                span.set_attribute("error.type", "OrderNotFound")
                return jsonify({
                    "error": "Order not found",
                    "order_id": order_id
                }), 404
            else:
                span.set_attribute("error", True)
                return jsonify({
                    "error": "Backend service error",
                    "status_code": response.status_code
                }), response.status_code
                
        except requests.exceptions.RequestException as e:
            span.record_exception(e)
            span.set_attribute("error", True)
            span.set_attribute("error.type", type(e).__name__)
            return jsonify({
                "error": "Failed to connect to backend service",
                "message": str(e)
            }), 503
        except Exception as e:
            span.record_exception(e)
            span.set_attribute("error", True)
            span.set_attribute("error.type", type(e).__name__)
            return jsonify({
                "error": "Internal server error",
                "message": str(e)
            }), 500

@app.route("/api/orders", methods=["POST"])
def create_order():
    """
    Create a new order
    """
    with tracer.start_as_current_span("create_order") as span:
        span.set_attribute("http.method", "POST")
        span.set_attribute("http.url", "/api/orders")
        
        try:
            data = request.get_json()
            span.set_attribute("order.items_count", len(data.get("items", [])))
            
            # Make request to backend service
            backend_url = f"{BACKEND_URL}/orders"
            response = requests.post(backend_url, json=data, timeout=5)
            span.set_attribute("http.status_code", response.status_code)
            
            if response.status_code == 201:
                return jsonify(response.json()), 201
            else:
                span.set_attribute("error", True)
                return jsonify(response.json()), response.status_code
                
        except requests.exceptions.RequestException as e:
            span.record_exception(e)
            span.set_attribute("error", True)
            return jsonify({
                "error": "Failed to connect to backend service",
                "message": str(e)
            }), 503
        except Exception as e:
            span.record_exception(e)
            span.set_attribute("error", True)
            return jsonify({
                "error": "Internal server error",
                "message": str(e)
            }), 500

if __name__ == "__main__":
    port = int(os.getenv("PORT", 5000))
    app.run(host="0.0.0.0", port=port, debug=False)


