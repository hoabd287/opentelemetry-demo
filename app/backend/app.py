"""
Backend Service - Business Logic
This service handles business logic and communicates with the database service.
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
from opentelemetry.trace import Status, StatusCode
import requests

# Initialize OpenTelemetry
resource = Resource.create({
    "service.name": "backend-service",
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

# Get database URL from environment
DATABASE_URL = os.getenv("DATABASE_URL", "http://database-service:5000")
tracer = trace.get_tracer(__name__)

# Custom exceptions
class OrderNotFoundError(Exception):
    """Custom exception for order not found"""
    pass

# In-memory order storage for demo purposes
# In production, this would be in a database
ORDERS = {
    1: {
        "id": 1,
        "customer_id": 100,
        "items": [
            {"product_id": 1, "quantity": 2, "price": 10.99},
            {"product_id": 2, "quantity": 1, "price": 5.99}
        ],
        "total": 27.97,
        "status": "completed"
    },
    2: {
        "id": 2,
        "customer_id": 101,
        "items": [
            {"product_id": 3, "quantity": 1, "price": 15.99}
        ],
        "total": 15.99,
        "status": "pending"
    }
}

def validate_order_id(order_id):
    """Validate order ID"""
    with tracer.start_as_current_span("validate_order_id") as span:
        span.set_attribute("order.id", order_id)
        if not isinstance(order_id, int) or order_id <= 0:
            span.set_status(Status(StatusCode.ERROR, "Invalid order ID"))
            raise ValueError(f"Invalid order ID: {order_id}")
        return True

def get_order_from_db(order_id):
    """
    Get order from database service
    This demonstrates distributed tracing across services
    """
    with tracer.start_as_current_span("get_order_from_db") as span:
        span.set_attribute("order.id", order_id)
        span.set_attribute("db.operation", "select")
        
        try:
            # Make request to database service
            db_url = f"{DATABASE_URL}/orders/{order_id}"
            span.set_attribute("db.url", db_url)
            
            response = requests.get(db_url, timeout=5)
            span.set_attribute("http.status_code", response.status_code)
            
            if response.status_code == 200:
                order = response.json()
                span.set_attribute("order.found", True)
                span.set_attribute("order.status", order.get("status", "unknown"))
                return order
            elif response.status_code == 404:
                span.set_status(Status(StatusCode.ERROR, "Order not found"))
                span.set_attribute("order.found", False)
                raise OrderNotFoundError(f"Order with ID {order_id} not found")
            else:
                span.set_status(Status(StatusCode.ERROR, f"Database error: {response.status_code}"))
                raise Exception(f"Database service returned status {response.status_code}")
                
        except requests.exceptions.RequestException as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, "Database connection failed"))
            raise
        except OrderNotFoundError:
            raise
        except Exception as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, str(e)))
            raise

def enrich_order_data(order):
    """Enrich order data with additional information"""
    with tracer.start_as_current_span("enrich_order_data") as span:
        span.set_attribute("order.id", order.get("id"))
        
        # Simulate some processing
        import time
        time.sleep(0.01)  # 10ms delay
        
        # Add enrichment
        order["enriched"] = True
        order["enrichment_timestamp"] = "2024-01-01T00:00:00Z"
        
        span.set_attribute("order.enriched", True)
        return order

@app.route("/health", methods=["GET"])
def health():
    """Health check endpoint"""
    return jsonify({"status": "healthy", "service": "backend"}), 200

@app.route("/orders/<int:order_id>", methods=["GET"])
def get_order(order_id):
    """
    Get order by ID
    This endpoint demonstrates distributed tracing and error handling
    """
    with tracer.start_as_current_span("get_order") as span:
        span.set_attribute("order.id", order_id)
        span.set_attribute("http.method", "GET")
        span.set_attribute("http.url", f"/orders/{order_id}")
        
        try:
            # Validate order ID
            validate_order_id(order_id)
            
            # Get order from database
            order = get_order_from_db(order_id)
            
            # Enrich order data
            order = enrich_order_data(order)
            
            span.set_attribute("http.status_code", 200)
            return jsonify(order), 200
            
        except OrderNotFoundError as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, str(e)))
            span.set_attribute("http.status_code", 404)
            span.set_attribute("error.type", "OrderNotFoundError")
            return jsonify({
                "error": str(e),
                "order_id": order_id
            }), 404
        except ValueError as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, str(e)))
            span.set_attribute("http.status_code", 400)
            span.set_attribute("error.type", "ValueError")
            return jsonify({
                "error": str(e),
                "order_id": order_id
            }), 400
        except Exception as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, str(e)))
            span.set_attribute("http.status_code", 500)
            span.set_attribute("error.type", type(e).__name__)
            return jsonify({
                "error": "Internal server error",
                "message": str(e)
            }), 500

@app.route("/orders", methods=["POST"])
def create_order():
    """
    Create a new order
    This endpoint demonstrates distributed tracing for order creation
    """
    with tracer.start_as_current_span("create_order") as span:
        span.set_attribute("http.method", "POST")
        span.set_attribute("http.url", "/orders")
        
        try:
            data = request.get_json()
            span.set_attribute("order.items_count", len(data.get("items", [])))
            span.set_attribute("order.customer_id", data.get("customer_id", "unknown"))
            span.set_attribute("order.total", data.get("total", 0))
            
            # Validate order data
            with tracer.start_as_current_span("validate_order") as validate_span:
                validate_span.set_attribute("order.validation.step", "data_validation")
                if not data.get("items") or len(data.get("items", [])) == 0:
                    validate_span.set_status(Status(StatusCode.ERROR, "Order must have at least one item"))
                    span.set_status(Status(StatusCode.ERROR, "Invalid order data"))
                    return jsonify({
                        "error": "Invalid order data",
                        "message": "Order must have at least one item"
                    }), 400
                validate_span.set_attribute("order.validation.valid", True)
            
            # Calculate total if not provided
            if "total" not in data or data["total"] == 0:
                with tracer.start_as_current_span("calculate_order_total") as calc_span:
                    calc_span.set_attribute("order.calculation.step", "total_calculation")
                    total = sum(item.get("price", 0) * item.get("quantity", 0) for item in data.get("items", []))
                    data["total"] = total
                    calc_span.set_attribute("order.total", total)
                    span.set_attribute("order.total", total)
            
            # Create order in database
            with tracer.start_as_current_span("write_order_to_db") as db_span:
                db_span.set_attribute("db.operation", "insert")
                db_span.set_attribute("db.service", "database-service")
                db_url = f"{DATABASE_URL}/orders"
                db_span.set_attribute("db.url", db_url)
                
                try:
                    response = requests.post(db_url, json=data, timeout=10)
                    db_span.set_attribute("http.status_code", response.status_code)
                    db_span.set_attribute("db.response.time_ms", response.elapsed.total_seconds() * 1000)
                    
                    if response.status_code == 201:
                        order = response.json()
                        db_span.set_attribute("db.write.success", True)
                        db_span.set_attribute("order.id", order.get("id"))
                        span.set_attribute("order.id", order.get("id"))
                        span.set_attribute("order.created", True)
                        span.set_attribute("http.status_code", 201)
                        return jsonify(order), 201
                    elif response.status_code == 503:
                        # Database write failed or timeout
                        error_data = response.json()
                        db_span.set_status(Status(StatusCode.ERROR, "Database write failed"))
                        db_span.set_attribute("error", True)
                        db_span.set_attribute("error.type", error_data.get("error_code", "DatabaseError"))
                        db_span.set_attribute("error.message", error_data.get("message", "Unknown error"))
                        
                        span.set_status(Status(StatusCode.ERROR, "Failed to create order in database"))
                        span.set_attribute("error", True)
                        span.set_attribute("error.type", "DatabaseWriteError")
                        span.set_attribute("http.status_code", 503)
                        return jsonify({
                            "error": "Failed to create order",
                            "message": error_data.get("message", "Database write failed"),
                            "error_code": error_data.get("error_code", "DB_WRITE_ERROR")
                        }), 503
                    else:
                        db_span.set_attribute("error", True)
                        span.set_attribute("error", True)
                        return jsonify(response.json()), response.status_code
                        
                except requests.exceptions.Timeout as e:
                    db_span.record_exception(e)
                    db_span.set_status(Status(StatusCode.ERROR, "Database write timeout"))
                    db_span.set_attribute("error", True)
                    db_span.set_attribute("error.type", "TimeoutError")
                    db_span.set_attribute("error.message", "Database write operation timed out")
                    
                    span.record_exception(e)
                    span.set_status(Status(StatusCode.ERROR, "Database write timeout"))
                    span.set_attribute("error", True)
                    span.set_attribute("error.type", "TimeoutError")
                    return jsonify({
                        "error": "Database write timeout",
                        "message": "The database write operation took too long. This may indicate database performance issues or high load.",
                        "error_code": "DB_WRITE_TIMEOUT"
                    }), 503
                except requests.exceptions.RequestException as e:
                    db_span.record_exception(e)
                    db_span.set_status(Status(StatusCode.ERROR, "Database connection failed"))
                    db_span.set_attribute("error", True)
                    db_span.set_attribute("error.type", type(e).__name__)
                    
                    span.record_exception(e)
                    span.set_status(Status(StatusCode.ERROR, "Failed to connect to database"))
                    span.set_attribute("error", True)
                    span.set_attribute("error.type", "ConnectionError")
                    return jsonify({
                        "error": "Failed to connect to database service",
                        "message": str(e),
                        "error_code": "DB_CONNECTION_ERROR"
                    }), 503
                
        except Exception as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, str(e)))
            span.set_attribute("error", True)
            span.set_attribute("error.type", type(e).__name__)
            return jsonify({
                "error": "Internal server error",
                "message": str(e)
            }), 500

if __name__ == "__main__":
    port = int(os.getenv("PORT", 5000))
    app.run(host="0.0.0.0", port=port, debug=False)

