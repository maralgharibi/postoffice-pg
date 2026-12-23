"""Entry point: gunicorn wsgi:app  (or, for development: flask --app wsgi run)."""
from postoffice import create_app

app = create_app()
