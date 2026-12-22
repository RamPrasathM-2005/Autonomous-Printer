from flask import Blueprint, jsonify
from app.config import config

health_bp = Blueprint("health", __name__)

@health_bp.route("/health", methods=["GET"])
def health_check():
    from app.services.backend_client import backend_client
    return jsonify({
        "status": "healthy",
        "backend": backend_client.connection_status(),
        "agent_id": config.AGENT_ID,
        "simulation": config.MOCK_CUPS,
        "cups_server": config.CUPS_SERVER,
        "printer_name": config.PRINTER_NAME
    }), 200
