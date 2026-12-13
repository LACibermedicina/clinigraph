#!/usr/bin/env bash
# Instalacao local (Linux/macOS/WSL). Gera segredos locais aleatorios; NAO grava chaves de IA.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v node >/dev/null || { echo "Instale o Node.js 22+"; exit 1; }
[ "$(node -p 'process.versions.node.split(".")[0]')" -ge 22 ] || { echo "Node 22+ necessario"; exit 1; }
rnd() { head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
if [ ! -f .env ]; then
  cp .env.example .env
  PG=$(rnd); APP=$(rnd); JWT=$(rnd)
  sed -i.bak "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$PG|;s|^APP_DB_PASSWORD=.*|APP_DB_PASSWORD=$APP|;s|^JWT_SECRET=.*|JWT_SECRET=$JWT|;s|^DATABASE_URL=.*|DATABASE_URL=postgres://app_user:$APP@localhost:5432/clinigraph|;s|^ADMIN_DATABASE_URL=.*|ADMIN_DATABASE_URL=postgres://postgres:$PG@localhost:5432/clinigraph|" .env
  rm -f .env.bak; chmod 600 .env
  echo "Criado .env com segredos locais. Preencha as chaves de IA/Agora nele (somente la)."
fi
npm install
if command -v docker >/dev/null; then
  docker compose up -d db
  echo "Banco iniciando (schema aplicado automaticamente na primeira vez)."
else
  echo "Docker ausente: aplique db/01_schema.sql no seu Postgres/Supabase (veja README)."
fi
npm test
echo; echo "Pronto. Proximos passos:"
echo "  1) edite .env com suas chaves NOVAS (as antigas devem ser revogadas)"
echo "  2) npm run user:create -- voce@exemplo.com 'SenhaForte#1' pesquisador \"Pesq. A1\""
echo "  3) npm run dev  ->  http://localhost:3000"
echo "     (arquivos dos casos ficam em ./storage; veja ALLOW_AI_FILE_TRANSCRIPTION no .env)"
