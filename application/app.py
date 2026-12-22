import os
import logging

from fastapi import FastAPI
from prometheus_fastapi_instrumentator import Instrumentator

# Application configuration
APP_ENV = os.getenv("APP_ENV", "development")
LOG_LEVEL = os.getenv("LOG_LEVEL", "INFO")

# Logging configuration
logging.basicConfig(
    level=LOG_LEVEL,
    format="%(asctime)s %(levelname)s %(message)s"
)

logger = logging.getLogger(__name__)

# Initialize application
app = FastAPI(
    title="Marketplace API",
    version="1.0.0"
)

# Sample product catalog
products = [
    {"id": 1, "name": "Denim Jacket", "price_cad": 45},
    {"id": 2, "name": "Sneakers", "price_cad": 80},
    {"id": 3, "name": "T-Shirt", "price_cad": 25}
]


@app.get("/")
def home():
    return {
        "application": "Marketplace API",
        "environment": APP_ENV,
        "version": "1.0.0"
    }


@app.get("/api/products")
def get_products():
    logger.info("Products endpoint requested")
    return products


@app.get("/health/live")
def liveness():
    return {"status": "alive"}


@app.get("/health/ready")
def readiness():
    return {"status": "ready"}


# Prometheus metrics
Instrumentator().instrument(app).expose(app)
