# Launch Postgres + Flask for local demo
$ErrorActionPreference = "Stop"
Set-Location (Split-Path $PSScriptRoot -Parent)
docker compose up -d
Set-Location backend
if (-not (Test-Path .env)) { Copy-Item .env.example .env }
$env:DATABASE_URL = "postgresql://cools:cools@127.0.0.1:5433/cools_spot"
python wsgi.py
