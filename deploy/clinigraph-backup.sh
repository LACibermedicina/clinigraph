#!/bin/bash
# Backup do CliniGraph: banco (pg_dump), arquivos dos casos (storage) e configuração (.env e .env.admin).
# Guarda 14 cópias diárias + a primeira de cada mês por 6 meses, em /opt/clinigraph/backups (acesso só do root).
set -euo pipefail
APP=/opt/clinigraph
DST=$APP/backups
mkdir -p "$DST"; chmod 700 "$DST"
STAMP=$(date +%Y%m%d-%H%M%S)
ARQ="$DST/clinigraph-$STAMP.tar.gz"; n=1; while [ -e "$ARQ" ]; do ARQ="$DST/clinigraph-$STAMP-$n.tar.gz"; n=$((n+1)); done
PGPORT=$(grep -E '^DATABASE_URL=' "$APP/.env" | sed -E 's#.*@[^:/]+:([0-9]+)/.*#\1#'); export PGPORT=${PGPORT:-5432}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
(cd / && runuser -u postgres -- pg_dump -Fc clinigraph) > "$W/db.dump"
[ -d "$APP/storage" ] && tar -C "$APP" -cf "$W/storage.tar" storage
cp -p "$APP/.env" "$APP/.env.admin" "$W/" 2>/dev/null || true
tar -C "$W" -czf "$ARQ.tmp" . && mv "$ARQ.tmp" "$ARQ"
chmod 600 "$ARQ"
# retenção: mantém os 14 mais recentes e o primeiro de cada um dos últimos 6 meses
cd "$DST"
KEEP=$( (ls -1t clinigraph-*.tar.gz | head -14; for m in $(seq 0 5); do mes=$(date -d "-$m month" +%Y%m); { ls -1 clinigraph-"${mes}"*.tar.gz 2>/dev/null || true; } | head -1; done) | sort -u)
for f in clinigraph-*.tar.gz; do echo "$KEEP" | grep -qx "$f" || rm -f "$f"; done
echo "$(date) backup ok: $ARQ ($(du -h "$ARQ" | cut -f1))"
