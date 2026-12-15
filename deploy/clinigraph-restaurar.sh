#!/bin/bash
# Restaura um backup do CliniGraph (banco e arquivos dos casos).  Uso: clinigraph-restaurar [arquivo.tar.gz]   (sem argumento: o mais recente)
# O .env e o .env.admin do backup NÃO são restaurados (as senhas atuais do banco continuam valendo); ficam em /root/clinigraph-restaurado-*/ para consulta.
set -euo pipefail
APP=/opt/clinigraph; DST=$APP/backups
ARQ=${1:-$(ls -1t "$DST"/clinigraph-*.tar.gz 2>/dev/null | head -1)}
[ -f "$ARQ" ] || { echo "Backup não encontrado. Disponíveis:"; ls -1t "$DST" 2>/dev/null | head; exit 1; }
echo "Vou restaurar: $ARQ"; read -r -p "Isso substitui os casos e arquivos atuais. Digite RESTAURAR para continuar: " c < /dev/tty
[ "$c" = "RESTAURAR" ] || { echo "Cancelado."; exit 1; }
W=/root/clinigraph-restaurado-$(date +%Y%m%d-%H%M%S); mkdir -p "$W"; chmod 700 "$W"; tar -xzf "$ARQ" -C "$W"   # abre antes da cópia de segurança
/usr/local/bin/clinigraph-backup >/dev/null 2>&1 || true   # cópia de segurança do estado atual antes
PGPORT=$(grep -E '^DATABASE_URL=' "$APP/.env" | sed -E 's#.*@[^:/]+:([0-9]+)/.*#\1#'); export PGPORT=${PGPORT:-5432}
systemctl stop clinigraph
# o root abre o arquivo e o entrega ao postgres pela entrada padrão (a pasta é só do root)
if ! (cd / && runuser -u postgres -- pg_restore --clean --if-exists --exit-on-error -d clinigraph) < "$W/db.dump"; then
  systemctl start clinigraph || true
  echo "✘ O banco NÃO foi restaurado (erro acima). Nada dos arquivos foi alterado; o app voltou como estava."; exit 1
fi
if [ -f "$W/storage.tar" ]; then rm -rf "$APP/storage.antigo"; [ -d "$APP/storage" ] && mv "$APP/storage" "$APP/storage.antigo"; tar -xf "$W/storage.tar" -C "$APP"; chown -R clinigraph:clinigraph "$APP/storage"; chmod 700 "$APP/storage"; fi
rm -f "$W/db.dump" "$W/storage.tar"
systemctl start clinigraph && echo "✓ Restaurado e app reiniciado. Os arquivos anteriores ficaram em $APP/storage.antigo (apague depois de conferir)."
