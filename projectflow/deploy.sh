#!/usr/bin/env bash
# Usage: ./deploy.sh
# Builds and (re)starts all containers, then runs DB migrations.
# Safe to re-run any time you `git pull` new code.
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "❌ .env not found. Run: cp .env.example .env   then edit it with real values."
  exit 1
fi

echo "🔨 Building images..."
docker compose build

echo "🚀 Starting containers..."
docker compose up -d

echo "⏳ Waiting for MySQL to be healthy..."
until [ "$(docker inspect -f '{{.State.Health.Status}}' projectflow_db 2>/dev/null)" = "healthy" ]; do
  sleep 2
done

echo "🗄️  Running database migrations..."
docker compose exec -T backend npm run migrate

echo "✅ Deployed. Check status with: docker compose ps"
echo "   Tail logs with:              docker compose logs -f"
