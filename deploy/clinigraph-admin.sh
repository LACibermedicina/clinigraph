#!/usr/bin/env bash
# Tarefas administrativas (rodar como root):
#   clinigraph-admin user:create EMAIL [papel] [alias] [grupo]   (pede a senha sem mostrar)
#   clinigraph-admin seed:demo EMAIL
set -euo pipefail
APP=/opt/clinigraph
NODE=$APP/node/bin/node; [ -x "$NODE" ] || NODE=$(sed -n "s/^ExecStart=\([^ ]*\).*/\1/p" /etc/systemd/system/clinigraph.service)
set -a; . "$APP/.env.admin"; set +a; cd "$APP"
case "${1:-}" in
  user:create) e=${2:?uso: clinigraph-admin user:create EMAIL [papel] [alias] [grupo]}; shift 2; read -r -s -p "Senha do novo usuário: " NEW_USER_PASSWORD; echo; export NEW_USER_PASSWORD; exec "$NODE" scripts/create-user.js "$e" "" "$@";;
  seed:demo) exec "$NODE" scripts/seed-demo.js "${2:?uso: clinigraph-admin seed:demo EMAIL}";;
  *) echo "uso: clinigraph-admin user:create EMAIL [papel] [alias] [grupo] | seed:demo EMAIL" >&2; exit 1;;
esac
