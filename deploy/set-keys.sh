#!/usr/bin/env bash
# Envia as chaves para o segredo CLINIGRAPH_ENV do GitHub e republica (rode na SUA máquina; requer gh auth login).
#   bash deploy/set-keys.sh caminho/do/.env
# Para reaproveitar as chaves do appet:  bash deploy/set-keys.sh ../appet/server/.env
# Como no appet, o segredo vira o .env da VPS (o que não estiver nele é removido de lá), MENOS as chaves que a
# VPS gera e guarda: porta, endereço, senhas do banco, JWT e pasta de arquivos (nunca saem deste arquivo).
# Os nomes do appet (AI_ORDER, claude, CLAUDE_MODEL...) são aceitos.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="${CLINIGRAPH_GH_REPO:-LACibermedicina/clinigraph}"
ARQ="${1:-.env}"
[ -f "$ARQ" ] || { echo "Arquivo $ARQ não encontrado."; exit 1; }
command -v gh >/dev/null || { echo "Instale o GitHub CLI (gh) e rode: gh auth login"; exit 1; }
FORA='^(PORT|HOST|PUBLIC_URL|NODE_ENV|TRUST_PROXY|AUTH_MODE|STORAGE_DIR|JWT_SECRET|APP_DB_PASSWORD|DATABASE_URL|ADMIN_DATABASE_URL|ADMIN_DB_PASSWORD|POSTGRES_PASSWORD)='
FILTRADO=$(tr -d '\r' <"$ARQ" | grep -E '^[A-Za-z_][A-Za-z0-9_]*=' | grep -vE "$FORA" || true)
printf '%s\n' "$FILTRADO" | grep -qE '=.+' || { echo "Nenhuma chave preenchida em $ARQ."; exit 1; }
echo "Enviando $(printf '%s\n' "$FILTRADO" | wc -l) linhas; preenchidas: $(printf '%s\n' "$FILTRADO" | grep -E '=.+' | cut -d= -f1 | tr '\n' ' ')"
printf '%s\n' "$FILTRADO" | gh secret set CLINIGRAPH_ENV -R "$REPO"
gh workflow run deploy.yml -R "$REPO" --ref main
echo "✓ Chaves enviadas. Publicação em andamento: gh run watch -R $REPO"
