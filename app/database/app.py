"""
Database Service - Data Layer
This service simulates a database and handles data operations.
"""
import os
from flask import Flask, jsonify, request
from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.resources import Resource
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.trace import Status, StatusCode
import time
import random

# Initialize OpenTelemetry
resource = Resource.create({
    "service.name": "database-service",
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

tracer = trace.get_tracer(__name__)

# Configuration for simulating database issues
# Set DB_SIMULATE_SLOW_WRITE=true to simulate slow writes
# Set DB_SIMULATE_WRITE_FAILURE=true to simulate write failures
DB_SIMULATE_SLOW_WRITE = os.getenv("DB_SIMULATE_SLOW_WRITE", "false").lower() == "true"
DB_SIMULATE_WRITE_FAILURE = os.getenv("DB_SIMULATE_WRITE_FAILURE", "false").lower() == "true"
DB_SLOW_WRITE_DELAY = float(os.getenv("DB_SLOW_WRITE_DELAY", "3.0"))  # seconds
DB_FAILURE_PROBABILITY = float(os.getenv("DB_FAILURE_PROBABILITY", "0.5"))  # 0.0 to 1.0

# In-memory database for demo purposes
# In production, this would be a real database
ORDERS_DB = {
    1: {
        "id": 1,
        "customer_id": 100,
        "items": [
            {"product_id": 1, "quantity": 2, "price": 10.99},
            {"product_id": 2, "quantity": 1, "price": 5.99}
        ],
        "total": 27.97,
        "status": "completed",
        "created_at": "2024-01-01T00:00:00Z"
    },
    2: {
        "id": 2,
        "customer_id": 101,
        "items": [
            {"product_id": 3, "quantity": 1, "price": 15.99}
        ],
        "total": 15.99,
        "status": "pending",
        "created_at": "2024-01-01T01:00:00Z"
    }
}

def simulate_db_query(order_id):
    """
    Simulate a database query
    This demonstrates how to instrument database operations
    """
    with tracer.start_as_current_span("db_query") as span:
        span.set_attribute("db.system", "in-memory")
        span.set_attribute("db.operation", "select")
        span.set_attribute("db.query", f"SELECT * FROM orders WHERE id={order_id}")
        span.set_attribute("order.id", order_id)
        
        # Simulate database query time
        query_time = 0.05  # 50ms
        time.sleep(query_time)
        
        span.set_attribute("db.query.duration_ms", query_time * 1000)
        
        # Simulate database lock wait (for error scenario)
        if order_id == 999:
            # Simulate slow query for non-existent order
            time.sleep(0.1)
            span.set_attribute("db.rows_returned", 0)
            span.set_attribute("order.found", False)
            return None
        
        order = ORDERS_DB.get(order_id)
        if order:
            span.set_attribute("db.rows_returned", 1)
            span.set_attribute("order.found", True)
            span.set_attribute("order.status", order.get("status", "unknown"))
        else:
            span.set_attribute("db.rows_returned", 0)
            span.set_attribute("order.found", False)
        
        return order

@app.route("/health", methods=["GET"])
def health():
    """Health check endpoint"""
    return jsonify({"status": "healthy", "service": "database"}), 200

@app.route("/orders/<int:order_id>", methods=["GET"])
def get_order(order_id):
    """
    Get order by ID from database
    This endpoint demonstrates database operation tracing
    """
    with tracer.start_as_current_span("get_order") as span:
        span.set_attribute("order.id", order_id)
        span.set_attribute("http.method", "GET")
        span.set_attribute("http.url", f"/orders/{order_id}")
        span.set_attribute("db.operation", "select")
        
        try:
            # Simulate database query
            order = simulate_db_query(order_id)
            
            if order:
                span.set_attribute("http.status_code", 200)
                span.set_attribute("order.found", True)
                return jsonify(order), 200
            else:
                span.set_status(Status(StatusCode.ERROR, "Order not found"))
                span.set_attribute("http.status_code", 404)
                span.set_attribute("order.found", False)
                span.set_attribute("error.type", "OrderNotFound")
                return jsonify({
                    "error": "Order not found",
                    "order_id": order_id
                }), 404
                
        except Exception as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, str(e)))
            span.set_attribute("http.status_code", 500)
            span.set_attribute("error.type", type(e).__name__)
            return jsonify({
                "error": "Database error",
                "message": str(e)
            }), 500

@app.route("/orders", methods=["POST"])
def create_order():
    """
    Create a new order in database
    This endpoint can simulate slow writes or write failures for troubleshooting scenarios
    """
    with tracer.start_as_current_span("create_order") as span:
        span.set_attribute("http.method", "POST")
        span.set_attribute("http.url", "/orders")
        span.set_attribute("db.operation", "insert")
        span.set_attribute("db.simulate_slow_write", DB_SIMULATE_SLOW_WRITE)
        span.set_attribute("db.simulate_write_failure", DB_SIMULATE_WRITE_FAILURE)
        
        try:
            data = request.get_json()
            
            # Generate new order ID
            new_id = max(ORDERS_DB.keys()) + 1 if ORDERS_DB else 1
            data["id"] = new_id
            data["created_at"] = "2024-01-01T00:00:00Z"
            
            span.set_attribute("order.id", new_id)
            span.set_attribute("order.items_count", len(data.get("items", [])))
            span.set_attribute("order.customer_id", data.get("customer_id", "unknown"))
            span.set_attribute("order.total", data.get("total", 0))
            
            # Simulate database insert with potential issues
            with tracer.start_as_current_span("db_insert") as insert_span:
                insert_span.set_attribute("db.operation", "insert")
                insert_span.set_attribute("db.table", "orders")
                insert_span.set_attribute("db.statement", f"INSERT INTO orders (id, customer_id, items, total) VALUES ({new_id}, {data.get('customer_id')}, ...)")
                
                # Check for simulated write failure
                if DB_SIMULATE_WRITE_FAILURE:
                    failure_chance = random.random()
                    insert_span.set_attribute("db.failure_check.chance", failure_chance)
                    insert_span.set_attribute("db.failure_check.threshold", DB_FAILURE_PROBABILITY)
                    
                    if failure_chance < DB_FAILURE_PROBABILITY:
                        # Simulate database connection timeout or write lock
                        insert_span.set_status(Status(StatusCode.ERROR, "Database write failed: Connection timeout"))
                        insert_span.set_attribute("error", True)
                        insert_span.set_attribute("error.type", "DatabaseWriteError")
                        insert_span.set_attribute("error.message", "Failed to acquire write lock on orders table")
                        insert_span.set_attribute("error.code", "DB_WRITE_TIMEOUT")
                        
                        span.set_status(Status(StatusCode.ERROR, "Database write failed"))
                        span.set_attribute("http.status_code", 503)
                        span.set_attribute("error", True)
                        span.set_attribute("error.type", "DatabaseWriteError")
                        return jsonify({
                            "error": "Database write failed",
                            "message": "Failed to acquire write lock on orders table. The database may be experiencing high load or connection issues.",
                            "error_code": "DB_WRITE_TIMEOUT",
                            "order_id": new_id
                        }), 503
                
                # Simulate slow write (database lock wait, slow disk I/O, etc.)
                if DB_SIMULATE_SLOW_WRITE:
                    insert_span.set_attribute("db.slow_write.delay_seconds", DB_SLOW_WRITE_DELAY)
                    insert_span.set_attribute("db.slow_write.reason", "Simulating database lock wait or slow disk I/O")
                    
                    # Simulate waiting for database lock
                    with tracer.start_as_current_span("db_wait_for_lock") as lock_span:
                        lock_span.set_attribute("db.operation", "wait_for_lock")
                        lock_span.set_attribute("db.lock.type", "write_lock")
                        lock_span.set_attribute("db.lock.table", "orders")
                        lock_span.set_attribute("db.lock.wait_time_ms", DB_SLOW_WRITE_DELAY * 1000)
                        time.sleep(DB_SLOW_WRITE_DELAY)
                        lock_span.set_attribute("db.lock.acquired", True)
                    
                    # Simulate slow disk write
                    with tracer.start_as_current_span("db_disk_write") as disk_span:
                        disk_span.set_attribute("db.operation", "disk_write")
                        disk_span.set_attribute("db.disk.write_size_bytes", len(str(data)))
                        time.sleep(0.5)  # Additional delay for disk I/O
                        disk_span.set_attribute("db.disk.write_duration_ms", 500)
                else:
                    # Normal insert time
                    time.sleep(0.03)  # 30ms insert time
                
                # Actually write to database (if we got here)
                ORDERS_DB[new_id] = data
                insert_span.set_attribute("db.rows_affected", 1)
                insert_span.set_attribute("db.write.success", True)
            
            span.set_attribute("http.status_code", 201)
            span.set_attribute("order.created", True)
            return jsonify(data), 201
            
        except Exception as e:
            span.record_exception(e)
            span.set_status(Status(StatusCode.ERROR, str(e)))
            span.set_attribute("http.status_code", 500)
            span.set_attribute("error.type", type(e).__name__)
            return jsonify({
                "error": "Database error",
                "message": str(e)
            }), 500

if __name__ == "__main__":
    port = int(os.getenv("PORT", 5000))
    app.run(host="0.0.0.0", port=port, debug=False)


