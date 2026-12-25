#!/usr/bin/env bash
# Tarefas administrativas (rodar como root):
#   clinigraph-admin user:create EMAIL [papel] [alias] [grupo]   (pede a senha sem mostrar)
#   clinigraph-admin user:senha LOGIN [SENHA] [papel] [apelido] [grupo]   (troca a senha; cria o login se não existir)
#   clinigraph-admin user:primeiro-acesso [LOGIN]   (volta o login, root por padrão, à senha de primeiro acesso; troca obrigatória)
#   clinigraph-admin user:convidar EMAIL [papel] [apelido] [grupo]   (libera o e-mail para entrar com Google, Microsoft ou Apple)
#   clinigraph-admin seed:demo EMAIL
set -euo pipefail
APP=/opt/clinigraph
NODE=$APP/node/bin/node; [ -x "$NODE" ] || NODE=$(sed -n "s/^ExecStart=\([^ ]*\).*/\1/p" /etc/systemd/system/clinigraph.service)
set -a; . "$APP/.env.admin"; set +a; cd "$APP"
case "${1:-}" in
  user:create) e=${2:?uso: clinigraph-admin user:create EMAIL [papel] [alias] [grupo]}; shift 2; read -r -s -p "Senha do novo usuário: " NEW_USER_PASSWORD; echo; export NEW_USER_PASSWORD; exec "$NODE" scripts/create-user.js "$e" "" "$@";;
  user:senha) l=${2:?uso: clinigraph-admin user:senha LOGIN [SENHA] [papel] [apelido] [grupo]}; s=${3:-}
    if [ -z "$s" ]; then read -r -s -p "Nova senha de $l: " s; echo; fi
    shift 2; [ $# -gt 0 ] && shift; NEW_USER_PASSWORD="$s" exec "$NODE" scripts/set-password.js "$l" "" "$@";;
  user:primeiro-acesso) l=${2:-root}; INI=$(sed -n 's/^ROOT_SENHA_INICIAL=//p' "$APP/.env" 2>/dev/null); MUST_CHANGE=1 NEW_USER_PASSWORD="${INI:-arcano}" exec "$NODE" scripts/set-password.js "$l" "" admin "Administração" "Grupo CliniGraph";;
  user:convidar) e=${2:?uso: clinigraph-admin user:convidar EMAIL [papel] [apelido] [grupo]}; shift 2; SO_CRIAR=1 NEW_USER_PASSWORD="$(openssl rand -base64 33)" exec "$NODE" scripts/set-password.js "$e" "" "${1:-pesquisador}" "${2:-Pesq.}" "${3:-Grupo CliniGraph}";;
  seed:demo) exec "$NODE" scripts/seed-demo.js "${2:?uso: clinigraph-admin seed:demo EMAIL}";;
  *) echo "uso: clinigraph-admin user:create EMAIL [papel] [alias] [grupo] | user:senha LOGIN [SENHA] [papel] [apelido] [grupo] | seed:demo EMAIL" >&2; exit 1;;
esac
