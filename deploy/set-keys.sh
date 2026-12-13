#!/usr/bin/env bash
# Envia as chaves para o segredo CLINIGRAPH_ENV do GitHub e republica (rode na SUA máquina; requer gh auth login).
#   bash deploy/set-keys.sh caminho/do/.env
# Para reaproveitar as chaves do appet:  bash deploy/set-keys.sh ../appet/server/.env
# Os nomes do appet (AI_ORDER, claude, CLAUDE_MODEL...) são aceitos. Senhas do banco, JWT, porta e
# PUBLIC_URL nunca saem deste arquivo: são gerados e mantidos na VPS, e as linhas vazias são ignoradas.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="${CLINIGRAPH_GH_REPO:-LACibermedicina/clinigraph}"
ARQ="${1:-.env}"
[ -f "$ARQ" ] || { echo "Arquivo $ARQ não encontrado."; exit 1; }
command -v gh >/dev/null || { echo "Instale o GitHub CLI (gh) e rode: gh auth login"; exit 1; }
FORA='^(NODE_ENV|PORT|HOST|TRUST_PROXY|AUTH_MODE|JWT_SECRET|APP_DB_PASSWORD|ADMIN_DB_PASSWORD|DATABASE_URL|ADMIN_DATABASE_URL|POSTGRES_PASSWORD|STORAGE_DIR|PUBLIC_URL)='
FILTRADO=$(tr -d '\r' <"$ARQ" | grep -E '^[A-Za-z_][A-Za-z0-9_]*=.+' | grep -vE "$FORA" || true)
[ -n "$FILTRADO" ] || { echo "Nenhuma chave preenchida em $ARQ."; exit 1; }
echo "Enviando $(printf '%s\n' "$FILTRADO" | wc -l) chaves: $(printf '%s\n' "$FILTRADO" | cut -d= -f1 | tr '\n' ' ')"
printf '%s\n' "$FILTRADO" | gh secret set CLINIGRAPH_ENV -R "$REPO"
gh workflow run deploy.yml -R "$REPO" --ref main
echo "✓ Chaves enviadas. Publicação em andamento: gh run watch -R $REPO"
