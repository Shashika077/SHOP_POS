from flask import Flask
from dotenv import load_dotenv
import os

load_dotenv()


def create_app():
    app = Flask(__name__, template_folder="templates", static_folder="static")
    app.secret_key = os.getenv("FLASK_SECRET_KEY", "dev-change-me")
    app.config["DATABASE_URL"] = os.getenv(
        "DATABASE_URL", "postgresql://cools:cools@127.0.0.1:5433/cools_spot"
    )
    app.config["OWNER_USER"] = os.getenv("OWNER_USER", "owner")
    app.config["OWNER_PASSWORD"] = os.getenv("OWNER_PASSWORD", "demo-owner-pass")
    app.config["DEVICE_TOKEN"] = os.getenv("DEVICE_TOKEN", "demo-device-token")

    from . import db, routes, dashboard, forecast_api, catalog

    db.init_app(app)
    routes.register(app)
    dashboard.register(app)
    forecast_api.register(app)
    from . import calendar_api

    calendar_api.register(app)
    catalog.register(app)
    return app
