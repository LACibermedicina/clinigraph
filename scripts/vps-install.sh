#!/usr/bin/env bash
# CliniGraph 3D: instalacao, verificacao e atualizacao automaticas em VPS Debian 12+ / Ubuntu 22.04+,
# pensada para a VPS compartilhada dos apps m3d.pro (appet, revalida...): nao mexe nos outros sites nem no Node do sistema.
#   sudo ./scripts/vps-install.sh --domain clinigraph.m3d.pro --email voce@exemplo.com [--repo URL --branch main | --from DIR] [--env ARQ]
#   sudo ./scripts/vps-install.sh --check      # so verifica tudo; nao altera nada
#   sudo ./scripts/vps-install.sh --update     # atualiza codigo, dependencias e banco, e reinicia
#   ./scripts/vps-install.sh --dry-run         # mostra o que faria, sem alterar nada
# Opcoes: --env ARQ (chaves no formato .env, ex.: o segredo CLINIGRAPH_ENV; o arquivo e apagado depois)
#         --port N (so na 1a vez; sem ela, usa a primeira porta livre a partir de 3200)
#         --firewall (ativa o ufw se estiver desligado) --no-firewall --no-nginx --no-backup --ask-keys   (NODE_MAJOR=24)
set -Eeuo pipefail

APP_USER=clinigraph APP_DIR=/opt/clinigraph DATA_DIR=/var/lib/clinigraph ETC_DIR=/etc/clinigraph SERVICE=clinigraph
ENV_FILE=$ETC_DIR/clinigraph.env ADMIN_ENV=$ETC_DIR/admin.env BACKUP_DIR=/var/backups/clinigraph
NODE_HOME=/opt/clinigraph-node NODE_BIN="" PORT_START=3200
DB_NAME=clinigraph DB_APP=app_user DB_ADMIN=clinigraph_admin
NODE_MAJOR=${NODE_MAJOR:-24} MIN_NODE=22
MODE=install DOMAIN="" EMAIL="" REPO="" BRANCH=main SRC="" ENV_IN="" DRY=0 NO_FW=0 FW_FORCE=0 NO_BACKUP=0 NO_NGINX=0 ASK_KEYS=0 PORT_CLI="" PORT=""
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
RES=() FAILS=0 WARNS=0 N=0
# Chaves geradas e mantidas por este script: --env nunca as sobrescreve.
PROTECTED=" NODE_ENV PORT HOST TRUST_PROXY AUTH_MODE JWT_SECRET APP_DB_PASSWORD ADMIN_DB_PASSWORD DATABASE_URL ADMIN_DATABASE_URL POSTGRES_PASSWORD STORAGE_DIR PUBLIC_URL "

if [[ -t 1 ]]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' B=$'\e[1m' Z=$'\e[0m'; else G="" R="" Y="" B="" Z=""; fi
step() { N=$((N + 1)); printf '\n%s[%s] %s%s\n' "$B" "$N" "$*" "$Z"; }
ok()   { RES+=("OK::$1");   printf '  %s✔%s %s\n' "$G" "$Z" "$1"; }
warn() { RES+=("WARN::$1"); WARNS=$((WARNS + 1)); printf '  %s!%s %s\n' "$Y" "$Z" "$1"; }
bad()  { RES+=("FAIL::$1"); FAILS=$((FAILS + 1)); printf '  %s✘%s %s\n' "$R" "$Z" "$1"; }
skip() { printf '  - %s\n' "$1"; }
die()  { printf '\n%sErro:%s %s\n' "$R" "$Z" "$*" >&2; RES+=("FAIL::$*"); FAILS=$((FAILS + 1)); report; exit 1; }
run()  { if ((DRY)); then printf '   + %s\n' "$*"; else "$@"; fi; }
chk()  { local m=$1; shift; if ((DRY)); then skip "$m (simulado)"; elif "$@" >/dev/null 2>&1; then ok "$m"; else bad "$m"; fi; }
put()  { local path=$1 mode=$2 owner=$3; if ((DRY)); then printf '   + gravar %s\n' "$path"; cat >/dev/null; else cat >"$path"; chmod "$mode" "$path"; chown "$owner" "$path"; fi; }
usage() { sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while (($#)); do case "$1" in
  --check) MODE=check;; --update) MODE=update;; --dry-run) DRY=1;;
  --domain) DOMAIN=${2:?}; shift;; --email) EMAIL=${2:?}; shift;; --repo) REPO=${2:?}; shift;;
  --branch) BRANCH=${2:?}; shift;; --from) SRC=${2:?}; shift;; --port) PORT_CLI=${2:?}; shift;; --env) ENV_IN=${2:?}; shift;;
  --no-nginx) NO_NGINX=1;; --no-firewall) NO_FW=1;; --firewall) FW_FORCE=1;; --no-backup) NO_BACKUP=1;; --ask-keys) ASK_KEYS=1;;
  -h | --help) usage 0;; *) echo "Opcao desconhecida: $1" >&2; usage 1;;
esac; shift; done
[[ -z $DOMAIN || $DOMAIN =~ ^[A-Za-z0-9.-]+$ ]] || { echo "Dominio invalido" >&2; exit 1; }
[[ -z $EMAIL || $EMAIL =~ ^[^@\ ]+@[^@\ ]+\.[^@\ ]+$ ]] || { echo "E-mail invalido" >&2; exit 1; }
[[ -z $PORT_CLI || ($PORT_CLI =~ ^[0-9]+$ && PORT_CLI -gt 1000 && PORT_CLI -lt 65536) ]] || { echo "Porta invalida (use 1001-65535)" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a

apt_i() { run apt-get install -y -qq "$@"; }
envget() { [[ -f $ENV_FILE ]] && { grep -E "^$1=" "$ENV_FILE" 2>/dev/null | head -1 | cut -d= -f2-; } || true; }
envset() { local t; t=$(mktemp); grep -v "^$1=" "$ENV_FILE" >"$t" || true; printf '%s=%s\n' "$1" "$2" >>"$t"; cat "$t" >"$ENV_FILE"; rm -f "$t"; }
envdef() { [[ -n $(envget "$1") ]] || envset "$1" "$2"; }
envdel() { local t; t=$(mktemp); grep -v "^$1=" "$ENV_FILE" >"$t" || true; cat "$t" >"$ENV_FILE"; rm -f "$t"; }
envadd() { grep -q "^$1=" "$ENV_FILE" || printf '%s=%s\n' "$1" "$2" >>"$ENV_FILE"; }
pg_su() { (cd / && runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 "$@"); }
pg_q()  { (cd / && runuser -u postgres -- psql -X -tA -d "$1" -c "$2" 2>/dev/null); }
pg_has() { [[ "$(pg_q "$1" "$2")" == 1 ]]; }
# Usa o cluster PostgreSQL ativo de versao mais alta (em VPS compartilhada a porta pode nao ser 5432).
pg_detect() { command -v pg_lsclusters >/dev/null 2>&1 || return 0; local p; p=$(pg_lsclusters -h 2>/dev/null | awk '$4=="online"{print $1" "$3}' | sort -n | tail -1 | cut -d' ' -f2); [[ -z $p ]] || export PGPORT=$p; }
pg_port() { echo "${PGPORT:-5432}"; }
wait_http() { local _; for _ in $(seq 1 30); do curl -fsS -m 3 "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
public_ip() { curl -4 -fsS -m 8 https://api.ipify.org 2>/dev/null || true; }
port_busy() { ss -ltnH 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1\$"; }
major_of() { "$1" -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0; }
# Node: o privado em $NODE_HOME (nao interfere nos outros apps) ou o do sistema, se ja for >= MIN_NODE.
find_node() {
  NODE_BIN=""
  if [[ -x $NODE_HOME/bin/node ]] && (($(major_of "$NODE_HOME/bin/node") >= MIN_NODE)); then NODE_BIN=$NODE_HOME/bin/node; return 0; fi
  local s; s=$(command -v node 2>/dev/null || true)
  if [[ -n $s ]] && (($(major_of "$s") >= MIN_NODE)); then NODE_BIN=$s; return 0; fi
  return 1
}
with_node() { PATH="$(dirname "${NODE_BIN:-/usr/bin/node}"):$PATH" "$@"; }

# ---------------------------------------------------------------- 1. servidor
preflight() {
  step "Verificando o servidor"
  if ((DRY)); then skip "verificações do servidor (simulado)"; return; fi
  [[ $EUID -eq 0 ]] || die "Execute como root: sudo $0"
  [[ -r /etc/os-release ]] || die "Não foi possível identificar o sistema."
  # shellcheck disable=SC1091
  . /etc/os-release
  case "${ID:-}" in
    ubuntu) ((${VERSION_ID%%.*} >= 22)) || die "Ubuntu 22.04 ou mais novo é necessário (encontrado ${VERSION_ID})." ;;
    debian) ((${VERSION_ID%%.*} >= 12)) || die "Debian 12 ou mais novo é necessário (encontrado ${VERSION_ID})." ;;
    *) die "Sistema não suportado (${PRETTY_NAME:-?}). Use Debian 12+ ou Ubuntu 22.04+." ;;
  esac
  ok "Sistema: ${PRETTY_NAME}"
  case "$(uname -m)" in x86_64 | aarch64) ok "Arquitetura $(uname -m)" ;; *) die "Arquitetura não suportada: $(uname -m)" ;; esac
  [[ -d /run/systemd/system ]] && ok "systemd presente" || die "systemd é necessário."
  local mem disk; mem=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo); disk=$(df -Pm / | awk 'NR==2{print $4}')
  ((mem >= 900)) && ok "Memória: ${mem} MB" || warn "Pouca memória (${mem} MB); recomendado 1 GB ou mais."
  ((disk >= 3000)) && ok "Disco livre: ${disk} MB" || bad "Pouco espaço em disco (${disk} MB livres)."
  if [[ $MODE != check ]]; then curl -fsS -m 10 -o /dev/null https://nodejs.org/dist/ && ok "Acesso à internet" || die "Sem acesso à internet (necessário para instalar pacotes)."; fi
}

# A porta fica gravada no .env na 1a vez e nunca muda depois (como no appet).
resolve_port() {
  if ((DRY)); then PORT=${PORT_CLI:-$PORT_START}; return; fi
  local cur; cur=$(envget PORT)
  if [[ -n $cur ]]; then
    [[ -z $PORT_CLI || $PORT_CLI == "$cur" ]] || warn "a porta $cur já está gravada em $ENV_FILE; --port $PORT_CLI ignorado."
    PORT=$cur; return
  fi
  [[ $MODE == install ]] || die "Porta não encontrada em $ENV_FILE. Rode a instalação primeiro."
  if [[ -n $PORT_CLI ]]; then port_busy "$PORT_CLI" && die "A porta $PORT_CLI já está em uso por outro programa."; PORT=$PORT_CLI; return; fi
  PORT=$PORT_START; while port_busy "$PORT"; do PORT=$((PORT + 1)); done
}

# ---------------------------------------------------------------- 2. pacotes base
verify_base() { local c; for c in curl git openssl rsync gpg dig ss xz; do chk "comando $c disponível" command -v "$c"; done; }
install_base() {
  step "Pacotes básicos"
  run apt-get update -qq
  apt_i ca-certificates curl gnupg git openssl rsync dnsutils iproute2 xz-utils
  verify_base
}

# ---------------------------------------------------------------- 3. Node.js
verify_node() {
  if ((DRY)); then skip "Node.js (simulado)"; return; fi
  if find_node; then ok "Node.js $("$NODE_BIN" -v) em $NODE_BIN, npm $(with_node npm -v)"; else bad "Node.js >= $MIN_NODE ausente"; fi
}
install_node() {
  step "Node.js"
  if ((! DRY)) && find_node; then ok "Node.js $("$NODE_BIN" -v) já disponível ($NODE_BIN)"; verify_node; return; fi
  # Instala um Node privado em $NODE_HOME, com checagem SHA-256, sem trocar o Node do sistema usado pelos outros apps.
  local arch base sums line file sha tmp
  case "$(uname -m)" in x86_64) arch=x64 ;; aarch64) arch=arm64 ;; esac
  base="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x"
  if ((DRY)); then skip "baixar Node ${NODE_MAJOR} de $base para $NODE_HOME (simulado)"; return; fi
  sums=$(curl -fsSL "$base/SHASUMS256.txt") || die "Não consegui baixar a lista de versões do Node.js."
  line=$(grep -E " node-v[0-9.]+-linux-${arch}\.tar\.xz$" <<<"$sums" | head -1); [[ -n $line ]] || die "Node ${NODE_MAJOR} para linux-${arch} não encontrado."
  file=${line##* } sha=${line%% *} tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/$file" "$base/$file" || die "Falha ao baixar $file."
  echo "$sha  $tmp/$file" | sha256sum -c --quiet - || die "Checagem SHA-256 do Node.js falhou."
  rm -rf "$NODE_HOME.novo"; install -d -m 0755 "$NODE_HOME.novo"
  tar -xJf "$tmp/$file" -C "$NODE_HOME.novo" --strip-components=1 --no-same-owner
  rm -rf "$NODE_HOME" "$tmp"; mv "$NODE_HOME.novo" "$NODE_HOME"
  ok "Node.js $("$NODE_HOME/bin/node" -v) instalado em $NODE_HOME (o Node do sistema não foi alterado)"
  verify_node
}

# ---------------------------------------------------------------- 4. PostgreSQL + pgvector
verify_pg() {
  chk "serviço postgresql ativo" systemctl is-active --quiet postgresql
  chk "PostgreSQL aceita conexões (porta $(pg_port))" pg_isready -q
  chk "extensão pgvector disponível" pg_has postgres "select 1 from pg_available_extensions where name='vector'"
  if ((! DRY)); then
    local l; l=$(pg_q postgres "show listen_addresses" || true)
    [[ $l == localhost || $l == 127.0.0.1 ]] && ok "PostgreSQL escuta só em $l" || warn "PostgreSQL escuta em '$l': confirme que o firewall bloqueia a porta $(pg_port)."
  fi
}
install_postgres() {
  step "PostgreSQL e pgvector"
  apt_i postgresql postgresql-contrib
  run systemctl enable --now postgresql
  if ((! DRY)); then
    pg_detect
    local major; major=$(pg_q postgres "show server_version_num" | cut -c1-2)
    [[ -n $major ]] || major=$(find /usr/lib/postgresql -maxdepth 1 -mindepth 1 -printf '%f\n' | sort -n | tail -1)
    [[ -n $major ]] || die "PostgreSQL não foi instalado."
    ok "PostgreSQL $major na porta $(pg_port)"
    if ! dpkg -s "postgresql-${major}-pgvector" >/dev/null 2>&1; then
      apt-get install -y -qq "postgresql-${major}-pgvector" || {
        echo "   pgvector não está nos repositórios do sistema; adicionando o repositório oficial do PostgreSQL (PGDG)."
        /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
        apt-get install -y -qq "postgresql-${major}-pgvector" || die "Não foi possível instalar o pgvector."
      }
    fi
    # Sem reiniciar o PostgreSQL: outros apps podem usá-lo, e o pgvector carrega no "create extension".
  else skip "instalar postgresql-<versão>-pgvector (simulado)"; fi
  verify_pg
}

# ---------------------------------------------------------------- 5. usuário e pastas
verify_user() {
  chk "usuário de sistema $APP_USER" id "$APP_USER"
  chk "pasta de arquivos $DATA_DIR/storage (modo 700, dono $APP_USER)" test "$(stat -c '%a %U' "$DATA_DIR/storage" 2>/dev/null)" = "700 $APP_USER"
}
setup_user_dirs() {
  step "Usuário e pastas"
  id "$APP_USER" >/dev/null 2>&1 || run useradd --system --home-dir "$APP_DIR" --no-create-home --shell /usr/sbin/nologin "$APP_USER"
  run install -d -m 0750 -o root -g "$APP_USER" "$ETC_DIR"
  run install -d -m 0700 -o "$APP_USER" -g "$APP_USER" "$DATA_DIR" "$DATA_DIR/storage"
  run install -d -m 0755 "$APP_DIR"
  verify_user
}

# ---------------------------------------------------------------- 6. código e dependências
git_sync() {
  local key=/root/.ssh/clinigraph_deploy t=0
  if [[ $REPO == git@* || $REPO == ssh://* ]]; then
    if [[ ! -f $key ]]; then run install -d -m 0700 /root/.ssh; run ssh-keygen -q -t ed25519 -N "" -C "clinigraph-deploy@$(hostname)" -f "$key"; fi
    export GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
    until ((DRY)) || git ls-remote "$REPO" >/dev/null 2>&1; do
      t=$((t + 1))
      echo "   Adicione esta chave PÚBLICA como Deploy key (somente leitura) no repositório (Settings > Deploy keys):"; cat "$key.pub"
      if ((t >= 3)) || [[ ! -t 0 ]]; then die "Sem acesso ao repositório. Adicione a chave acima e execute o script de novo."; fi
      read -r -p "   Pressione Enter depois de adicionar a chave... " _
    done
  fi
  if [[ -d $APP_DIR/.git ]]; then
    run git -C "$APP_DIR" fetch --quiet origin "$BRANCH"; run git -C "$APP_DIR" reset --hard --quiet "origin/$BRANCH"
  else
    [[ ! -e $APP_DIR || -z "$(ls -A "$APP_DIR" 2>/dev/null)" ]] || die "$APP_DIR já existe e não é um repositório git. Mova-o ou use --from."
    run git clone --quiet --branch "$BRANCH" "$REPO" "$APP_DIR"
  fi
}
verify_code() {
  chk "código em $APP_DIR" test -f "$APP_DIR/package.json" -a -f "$APP_DIR/server/index.js"
  chk "dependências do Node instaladas" bash -c "cd '$APP_DIR' && '${NODE_BIN:-node}' -e \"for (const m of ['express','pg','jose','helmet','express-rate-limit','agora-token']) require(m)\""
  chk "arquivos de migração do banco presentes" test -f "$APP_DIR/db/01_schema.sql"
}
fetch_code() {
  step "Código da aplicação"
  if [[ -n $REPO ]]; then git_sync; else
    local src=${SRC:-$(cd "$SCRIPT_DIR/.." && pwd)}
    [[ -f $src/package.json && -d $src/server ]] || die "Informe --repo URL ou --from DIR (código não encontrado em $src)."
    run install -d -m 0755 "$APP_DIR"
    if [[ $(cd "$src" && pwd) != "$APP_DIR" ]]; then run rsync -a --delete --exclude node_modules --exclude .git --exclude .env --exclude storage "$src"/ "$APP_DIR"/; fi
  fi
  run chown -R root:"$APP_USER" "$APP_DIR"
  run chmod -R go-w,a+rX "$APP_DIR"
  step "Dependências do Node"
  if ((DRY)); then skip "npm ci --omit=dev (simulado)"; else
    find_node || die "Node.js >= $MIN_NODE não encontrado."
    (cd "$APP_DIR" && if [[ -f package-lock.json ]]; then with_node npm ci --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error; else with_node npm install --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error; fi)
    chmod -R go-w,a+rX "$APP_DIR/node_modules"
  fi
  verify_code
}

# ---------------------------------------------------------------- 7. configuração e segredos
verify_env() {
  chk "arquivo de configuração $ENV_FILE (modo 640, root:$APP_USER)" test "$(stat -c '%a %U:%G' "$ENV_FILE" 2>/dev/null)" = "640 root:$APP_USER"
  chk "arquivo do administrador $ADMIN_ENV (modo 600, root)" test "$(stat -c '%a %U' "$ADMIN_ENV" 2>/dev/null)" = "600 root"
  if ((! DRY)) && [[ -f $ENV_FILE ]]; then
    local k miss=""
    for k in DATABASE_URL JWT_SECRET STORAGE_DIR AUTH_MODE HOST PORT; do [[ -n $(envget "$k") ]] || miss="$miss $k"; done
    [[ -z $miss ]] && ok "variáveis obrigatórias preenchidas" || bad "variáveis vazias:$miss"
    (($(envget JWT_SECRET | wc -c) > 32)) && ok "JWT_SECRET forte (32+ caracteres)" || bad "JWT_SECRET curto ou ausente"
    local any=0; for k in ANTHROPIC_API_KEY GEMINI_API_KEY GOOGLE_API_KEY OPENAI_API_KEY OPENAI_ALT_API_KEY POLLINATIONS_API_KEY; do [[ -n $(envget "$k") ]] && any=1; done
    ((any)) && ok "ao menos uma chave de IA configurada" || warn "nenhuma chave de IA configurada: a IA ficará indisponível (o resto funciona). Use o segredo CLINIGRAPH_ENV ou deploy/configurar.sh."
  fi
}
merge_env() { # aplica as chaves de um arquivo .env (ex.: segredo CLINIGRAPH_ENV ou o .env do appet), sem tocar nas protegidas
  local line k v n=0
  [[ -f $ENV_IN ]] || { warn "arquivo de chaves $ENV_IN não encontrado (já aplicado antes?); mantidas as chaves atuais."; return 0; }
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%$'\r'}
    [[ $line =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || continue
    k=${line%%=*} v=${line#*=}
    [[ $PROTECTED == *" $k "* || -z $v ]] && continue
    envset "$k" "$v"; n=$((n + 1))
    [[ $k != AI_ORDER ]] || envdel AI_PROVIDER_ORDER # a ordem do appet passa a valer
  done <"$ENV_IN"
  rm -f "$ENV_IN"
  ok "$n chaves aplicadas a partir de $ENV_IN (o arquivo foi apagado)"
}
setup_env() {
  step "Configuração e segredos"
  if ((DRY)); then skip "criar/atualizar $ENV_FILE e $ADMIN_ENV com segredos aleatórios${ENV_IN:+ e aplicar $ENV_IN} (simulado)"; return; fi
  [[ -f $ENV_FILE ]] || { : >"$ENV_FILE"; chown root:"$APP_USER" "$ENV_FILE"; chmod 640 "$ENV_FILE"; }
  local appw adminw jwt; appw=$(envget APP_DB_PASSWORD); adminw=$(envget ADMIN_DB_PASSWORD); jwt=$(envget JWT_SECRET)
  [[ -n $appw ]] || appw=$(openssl rand -hex 24); [[ -n $adminw ]] || adminw=$(openssl rand -hex 24); [[ -n $jwt ]] || jwt=$(openssl rand -hex 32)
  envdef NODE_ENV production; envdef PORT "$PORT"; envdef HOST 127.0.0.1; envdef TRUST_PROXY 1; envdef AUTH_MODE local
  envdef JWT_SECRET "$jwt"; envdef APP_DB_PASSWORD "$appw"; envdef ADMIN_DB_PASSWORD "$adminw"
  envdef DATABASE_URL "postgres://$DB_APP:$appw@127.0.0.1:$(pg_port)/$DB_NAME"; envdef STORAGE_DIR "$DATA_DIR/storage"
  [[ -z $DOMAIN ]] || envset PUBLIC_URL "https://$DOMAIN"
  [[ -n $(envget AI_ORDER) ]] || envdef AI_PROVIDER_ORDER anthropic,gemini,openai,pollinations; envdef AI_TIMEOUT_MS 20000; envdef ALLOW_AI_FILE_TRANSCRIPTION false; envdef AI_POLLINATIONS_ANON false
  local k; for k in ANTHROPIC_API_KEY GEMINI_API_KEY OPENAI_API_KEY POLLINATIONS_API_KEY AGORA_APP_ID AGORA_APP_CERTIFICATE NCBI_API_KEY SOFFICE_BIN; do envadd "$k" ""; done
  [[ -z $ENV_IN ]] || merge_env
  if ((ASK_KEYS)); then
    echo "   Digite as chaves NOVAS (a digitação não aparece; Enter deixa como está):"
    for k in ANTHROPIC_API_KEY GEMINI_API_KEY OPENAI_API_KEY POLLINATIONS_API_KEY AGORA_APP_ID AGORA_APP_CERTIFICATE; do
      read -r -s -p "   $k: " v; echo; [[ -z $v ]] || envset "$k" "$v"
    done
  fi
  chown root:"$APP_USER" "$ENV_FILE"; chmod 640 "$ENV_FILE"
  [[ -f $ADMIN_ENV ]] || : >"$ADMIN_ENV"; chmod 600 "$ADMIN_ENV"
  printf 'ADMIN_DATABASE_URL=postgres://%s:%s@127.0.0.1:%s/%s\nJWT_SECRET=%s\nAUTH_MODE=local\n' "$DB_ADMIN" "$(envget ADMIN_DB_PASSWORD)" "$(pg_port)" "$DB_NAME" "$(envget JWT_SECRET)" >"$ADMIN_ENV"
  verify_env
}

# ---------------------------------------------------------------- 8. banco de dados
verify_db() {
  chk "banco $DB_NAME existe" pg_has postgres "select 1 from pg_database where datname='$DB_NAME'"
  if ((! DRY)); then
    local want have; want=$(find "$APP_DIR/db" -maxdepth 1 -type f \( -name '*.sql' -o -name '*.sh' \) | wc -l); have=$(pg_q "$DB_NAME" "select count(*) from _migrations" || echo 0)
    ((have == want && want > 0)) && ok "migrações aplicadas ($have de $want)" || bad "migrações aplicadas: $have de $want"
  fi
  chk "extensão pgvector ativa no banco" pg_has "$DB_NAME" "select 1 from pg_extension where extname='vector'"
  chk "RLS ativo em cases, case_files e notifications" pg_has "$DB_NAME" "select 1 from (select count(*) c from pg_class where relname in ('cases','case_files','notifications') and relrowsecurity) s where c=3"
  chk "papel $DB_APP sem superusuário e sem bypass de RLS" pg_has "$DB_NAME" "select 1 from pg_roles where rolname='$DB_APP' and not rolsuper and not rolbypassrls"
  if ((! DRY)); then
    PGPASSWORD=$(envget APP_DB_PASSWORD) psql -X -h 127.0.0.1 -p "$(pg_port)" -U "$DB_APP" -d "$DB_NAME" -tAc "select count(*) from cases" >/dev/null 2>&1 && ok "$DB_APP conecta por TCP com a senha configurada" || bad "$DB_APP não conseguiu conectar por TCP"
  fi
}
setup_db() {
  step "Banco de dados e migrações"
  if ((DRY)); then skip "criar banco, papéis e aplicar db/*.sql e db/*.sh em ordem (simulado)"; verify_db; return; fi
  local appw adminw f n; appw=$(envget APP_DB_PASSWORD); adminw=$(envget ADMIN_DB_PASSWORD)
  [[ "$(pg_q postgres "select 1 from pg_database where datname='$DB_NAME'")" == 1 ]] || (cd / && runuser -u postgres -- createdb "$DB_NAME")
  pg_su -d postgres <<SQL
do \$\$ begin
  if not exists (select from pg_roles where rolname='$DB_ADMIN') then create role $DB_ADMIN login superuser password '$adminw';
  else alter role $DB_ADMIN login superuser password '$adminw'; end if;
end \$\$;
SQL
  pg_su -d "$DB_NAME" -c "create table if not exists _migrations(name text primary key, applied_at timestamptz default now())"
  for f in "$APP_DIR"/db/*; do
    n=$(basename "$f"); [[ $n == *.sql || $n == *.sh ]] || continue
    if [[ "$(pg_q "$DB_NAME" "select 1 from _migrations where name='$n'")" == 1 ]]; then echo "   = $n (já aplicada)"; continue; fi
    echo "   > aplicando $n"
    if [[ $n == *.sql ]]; then pg_su -1 -d "$DB_NAME" <"$f" || die "Falha ao aplicar $n"
    else (cd / && runuser -u postgres -- env POSTGRES_USER=postgres POSTGRES_DB="$DB_NAME" APP_DB_PASSWORD="$appw" bash "$f") || die "Falha ao aplicar $n"; fi
    pg_su -d "$DB_NAME" -c "insert into _migrations(name) values('$n')"
  done
  verify_db
}

# ---------------------------------------------------------------- 9. serviço
verify_service() {
  chk "serviço $SERVICE habilitado na inicialização" systemctl is-enabled --quiet "$SERVICE"
  chk "serviço $SERVICE ativo" systemctl is-active --quiet "$SERVICE"
  if ((! DRY)); then
    wait_http "http://127.0.0.1:$PORT/api/health" && ok "API responde em /api/health (porta $PORT)" || bad "API não respondeu em /api/health (porta $PORT)"
    wait_http "http://127.0.0.1:$PORT/api/ready" && ok "API alcança o banco (/api/ready)" || bad "API não alcança o banco (/api/ready)"
    ! ss -ltnH | awk '{print $4}' | grep -qE "^(0\.0\.0\.0|\[::\]|\*):$PORT$" && ok "porta $PORT escuta só em 127.0.0.1" || bad "porta $PORT exposta fora do servidor"
  fi
}
install_service() {
  step "Serviço systemd"
  ((DRY)) || find_node || die "Node.js >= $MIN_NODE não encontrado."
  put "/etc/systemd/system/$SERVICE.service" 0644 root:root <<UNIT
[Unit]
Description=CliniGraph 3D
After=network-online.target postgresql.service
Wants=network-online.target
Requires=postgresql.service

[Service]
Type=simple
User=$APP_USER
Group=$APP_USER
WorkingDirectory=$APP_DIR
EnvironmentFile=$ENV_FILE
ExecStart=${NODE_BIN:-/usr/bin/node} server/index.js
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
PrivateDevices=true
ProtectKernelTunables=true
ProtectControlGroups=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
ReadWritePaths=$DATA_DIR

[Install]
WantedBy=multi-user.target
UNIT
  run systemctl daemon-reload
  run systemctl enable "$SERVICE"
  run systemctl restart "$SERVICE"
  verify_service
  if ((! DRY)) && ! systemctl is-active --quiet "$SERVICE"; then journalctl -u "$SERVICE" -n 25 --no-pager || true; fi
}

# ---------------------------------------------------------------- 10. proxy reverso e HTTPS
# Convive com os outros sites da VPS: usa o nginx ou o Caddy que já estiver rodando e só grava o arquivo do CliniGraph.
proxy_mode() {
  if ((DRY)); then echo nginx; return; fi
  systemctl is-active --quiet nginx 2>/dev/null && { echo nginx; return; }
  systemctl is-active --quiet caddy 2>/dev/null && { echo caddy; return; }
  if port_busy 80 || port_busy 443; then echo outro; else echo nenhum; fi
}
nginx_paths() {
  if [[ -d /etc/nginx/sites-available ]]; then NGX_CONF=/etc/nginx/sites-available/clinigraph.conf NGX_LINK=/etc/nginx/sites-enabled/clinigraph.conf
  else NGX_CONF=/etc/nginx/conf.d/clinigraph.conf NGX_LINK=""; fi
}
cert_dir() { echo "/etc/letsencrypt/live/$DOMAIN"; }
nginx_conf() { # imprime a configuração; com certificado, HTTP redireciona para HTTPS
  local name=${DOMAIN:-_} cert; cert=$(cert_dir)
  local proxy="    client_max_body_size 12m;
    server_tokens off;
    access_log /var/log/nginx/clinigraph.access.log;
    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$clinigraph_conexao;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 120s;
    }"
  echo "# CliniGraph 3D — gerado por scripts/vps-install.sh (regravado a cada execução)"
  echo "map \$http_upgrade \$clinigraph_conexao { default upgrade; '' close; }"
  echo "server {"
  echo "    listen 80; listen [::]:80; server_name $name;"
  echo "    location /.well-known/acme-challenge/ { root /var/www/html; }"
  if [[ -n $DOMAIN && -f $cert/fullchain.pem ]]; then
    echo "    location / { return 301 https://\$host\$request_uri; }"
    echo "}"
    echo "server {"
    echo "    listen 443 ssl http2; listen [::]:443 ssl http2; server_name $name;"
    echo "    ssl_certificate $cert/fullchain.pem; ssl_certificate_key $cert/privkey.pem;"
    [[ ! -f /etc/letsencrypt/options-ssl-nginx.conf ]] || echo "    include /etc/letsencrypt/options-ssl-nginx.conf;"
  fi
  echo "$proxy"
  echo "}"
}
write_nginx() {
  nginx_paths
  local old=""; [[ ! -f $NGX_CONF ]] || old=$(cat "$NGX_CONF")
  nginx_conf | put "$NGX_CONF" 0644 root:root
  [[ -z $NGX_LINK ]] || run ln -sfn "$NGX_CONF" "$NGX_LINK"
  [[ ! -L /etc/nginx/sites-enabled/clinigraph ]] || run rm -f /etc/nginx/sites-enabled/clinigraph # nome usado pela versão anterior
  if ((DRY)); then return; fi
  if ! nginx -t >/dev/null 2>&1; then
    nginx -t 2>&1 | tail -3
    if [[ -n $old ]]; then printf '%s\n' "$old" >"$NGX_CONF"; else rm -f "$NGX_CONF" ${NGX_LINK:+"$NGX_LINK"}; fi
    die "A configuração do nginx ficou inválida; o arquivo anterior foi restaurado e os outros sites não foram afetados."
  fi
  systemctl reload nginx
}
verify_nginx() {
  ((NO_NGINX)) && { skip "proxy dispensado (--no-nginx)"; return; }
  if ((DRY)); then chk "nginx ativo" true; return; fi
  local mode; mode=$(proxy_mode)
  case $mode in
    nginx) chk "nginx ativo" systemctl is-active --quiet nginx; chk "configuração do nginx válida" nginx -t ;;
    caddy) chk "Caddy ativo" systemctl is-active --quiet caddy ;;
    *) bad "nenhum nginx ou Caddy ativo encaminha para o CliniGraph"; return ;;
  esac
  if [[ -n $DOMAIN && ( $mode == caddy || -f $(cert_dir)/fullchain.pem ) ]]; then
    curl -fsS -m 8 --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/api/ready" >/dev/null 2>&1 && ok "HTTPS de $DOMAIN encaminha para a API" || bad "HTTPS de $DOMAIN não encaminhou para a API"
  else
    curl -fsS -m 5 -H "Host: ${DOMAIN:-_}" http://127.0.0.1/api/ready >/dev/null 2>&1 && ok "proxy encaminha para a API" || bad "proxy não encaminhou para a API"
  fi
  if [[ $mode == nginx && -n $DOMAIN ]]; then
    local pem; pem=$(cert_dir)/fullchain.pem
    if [[ -f $pem ]]; then
      openssl x509 -checkend $((20 * 86400)) -noout -in "$pem" >/dev/null && ok "certificado HTTPS válido por mais de 20 dias" || bad "certificado HTTPS vence em menos de 20 dias"
      systemctl list-timers 2>/dev/null | grep -q certbot && ok "renovação automática do certificado agendada" || warn "timer de renovação do certbot não encontrado"
    else warn "sem certificado HTTPS para $DOMAIN ainda"; fi
  fi
  [[ -z $DOMAIN ]] || { curl -fsS -m 10 "https://$DOMAIN/api/health" >/dev/null 2>&1 && ok "https://$DOMAIN no ar" || warn "https://$DOMAIN ainda não abre de fora (DNS, Cloudflare ou certificado)."; }
}
install_nginx() {
  ((NO_NGINX)) && { step "Proxy reverso"; skip "dispensado (--no-nginx); aponte seu proxy para 127.0.0.1:$PORT"; return; }
  step "Proxy reverso ($DOMAIN -> 127.0.0.1:$PORT) e HTTPS"
  [[ -n $DOMAIN ]] || warn "sem domínio: o acesso é HTTP sem criptografia. Não use com dados reais de pacientes."
  local mode; mode=$(proxy_mode)
  case $mode in
    outro) bad "as portas 80/443 estão com outro programa (nem nginx nem Caddy). Configure nele: $DOMAIN -> http://127.0.0.1:$PORT"; return ;;
    caddy)
      [[ -n $DOMAIN ]] || { bad "o Caddy precisa de --domain"; return; }
      local cf=/etc/caddy/Caddyfile
      run sed -i '/# clinigraph-inicio/,/# clinigraph-fim/d' "$cf"
      printf '# clinigraph-inicio (gerado por scripts/vps-install.sh)\n%s {\n    request_body {\n        max_size 12MB\n    }\n    reverse_proxy 127.0.0.1:%s\n}\n# clinigraph-fim\n' "$DOMAIN" "$PORT" | { if ((DRY)); then cat >/dev/null; else cat >>"$cf"; fi; }
      if ((! DRY)); then caddy validate --config "$cf" --adapter caddyfile >/dev/null 2>&1 || die "Caddyfile inválido após a alteração; revise $cf."; systemctl reload caddy; fi
      ok "Caddy: $DOMAIN -> 127.0.0.1:$PORT (o Caddy emite o HTTPS sozinho)"
      verify_nginx; return ;;
    nenhum) apt_i nginx; run systemctl enable --now nginx ;;
  esac
  run install -d -m 0755 /var/www/html
  write_nginx
  ok "nginx: arquivo próprio do CliniGraph (os outros sites não foram alterados)"
  if [[ -n $DOMAIN ]] && ((! DRY)) && [[ ! -f $(cert_dir)/fullchain.pem ]]; then
    local ip dns; ip=$(public_ip); dns=$(dig +short A "$DOMAIN" | tail -1 || true)
    if [[ -n $ip && $dns == "$ip" ]]; then
      command -v certbot >/dev/null 2>&1 || apt_i certbot
      local mail=(--register-unsafely-without-email); [[ -z $EMAIL ]] || mail=(-m "$EMAIL")
      if certbot certonly --webroot -w /var/www/html -d "$DOMAIN" -n --agree-tos --no-eff-email "${mail[@]}" >/dev/null 2>&1; then
        write_nginx; ok "certificado HTTPS emitido para $DOMAIN (Let's Encrypt)"
      else bad "certbot falhou para $DOMAIN (a porta 80 está aberta no provedor?)"; fi
    else warn "DNS de $DOMAIN (${dns:-sem registro}) não aponta para este servidor (${ip:-IP desconhecido}). Crie o registro A (sem proxy da Cloudflare) e rode de novo."; fi
  elif ((DRY)) && [[ -n $DOMAIN ]]; then skip "emitir certificado HTTPS para $DOMAIN com certbot --webroot (simulado)"; fi
  if ((! DRY)); then
    install -d /etc/letsencrypt/renewal-hooks/deploy && printf '#!/bin/sh\nsystemctl reload nginx\n' >/etc/letsencrypt/renewal-hooks/deploy/recarregar-nginx.sh && chmod 755 /etc/letsencrypt/renewal-hooks/deploy/recarregar-nginx.sh
    # Marco Civil (art. 15): registros de acesso guardados por 6 meses
    printf '/var/log/nginx/clinigraph.access.log {\n    daily\n    rotate 190\n    missingok\n    notifempty\n    compress\n    delaycompress\n    dateext\n    sharedscripts\n    postrotate\n        [ -s /run/nginx.pid ] && kill -USR1 "$(cat /run/nginx.pid)" || true\n    endscript\n}\n' >/etc/logrotate.d/clinigraph
    ok "registros de acesso guardados por 190 dias (/var/log/nginx/clinigraph.access.log)"
  fi
  verify_nginx
}

# ---------------------------------------------------------------- 11. firewall
ssh_ports() { sshd -T 2>/dev/null | awk '/^port /{print $2}' | sort -u; }
ufw_active() { command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; }
verify_fw() {
  ((NO_FW)) && { skip "firewall dispensado (--no-firewall)"; return; }
  if ((DRY)); then skip "ufw (simulado)"; return; fi
  if ! ufw_active; then warn "ufw desligado: use o firewall do provedor da VPS ou rode com --firewall."; return; fi
  ok "ufw ativo"
  local p; for p in $(ssh_ports) 80 443; do ufw status | grep -qE "^$p(/tcp)? +ALLOW" && ok "porta $p liberada" || warn "porta $p não aparece como liberada no ufw"; done
}
setup_firewall() {
  step "Firewall (ufw)"
  ((NO_FW)) && { skip "dispensado (--no-firewall)"; return; }
  local p ports; ports=$( ((DRY)) && echo 22 || ssh_ports ); [[ -n $ports ]] || { ports=22; warn "porta do SSH não detectada; liberando 22 por segurança."; }
  if ((DRY)) || ufw_active; then
    for p in $ports 80 443; do run ufw allow "$p/tcp"; done
  elif ((FW_FORCE)); then
    command -v ufw >/dev/null 2>&1 || apt_i ufw
    for p in $ports 80 443; do run ufw allow "$p/tcp"; done
    run ufw default deny incoming; run ufw default allow outgoing; run ufw --force enable
  else
    skip "ufw desligado: não foi ativado para não afetar os outros apps desta VPS (use --firewall para ativar)"
  fi
  verify_fw
}

# ---------------------------------------------------------------- 12. backup e utilitários
verify_backup() {
  ((NO_BACKUP)) && { skip "backup dispensado (--no-backup)"; return; }
  chk "timer de backup diário ativo" systemctl is-active --quiet clinigraph-backup.timer
  chk "backup existe em $BACKUP_DIR" bash -c "ls $BACKUP_DIR/clinigraph-*.tar.gz >/dev/null 2>&1"
}
setup_backup() {
  step "Backup diário e utilitários"
  ((DRY)) || find_node || true
  put /usr/local/bin/clinigraph-admin 0750 root:root <<ADM
#!/usr/bin/env bash
# Tarefas administrativas: clinigraph-admin user:create EMAIL [papel] [alias] [grupo]  |  seed:demo EMAIL
set -euo pipefail
set -a; . $ADMIN_ENV; set +a; cd $APP_DIR
case "\${1:-}" in
  user:create) e=\${2:?uso: clinigraph-admin user:create EMAIL [papel] [alias] [grupo]}; shift 2; read -r -s -p "Senha do novo usuário: " NEW_USER_PASSWORD; echo; export NEW_USER_PASSWORD; exec ${NODE_BIN:-node} scripts/create-user.js "\$e" "" "\$@";;
  seed:demo) exec ${NODE_BIN:-node} scripts/seed-demo.js "\${2:?uso: clinigraph-admin seed:demo EMAIL}";;
  *) echo "uso: clinigraph-admin user:create EMAIL [papel] [alias] [grupo] | seed:demo EMAIL" >&2; exit 1;;
esac
ADM
  if ((NO_BACKUP)); then skip "backup dispensado (--no-backup)"; return; fi
  put /usr/local/bin/clinigraph-backup 0750 root:root <<BKP
#!/usr/bin/env bash
# Backup do CliniGraph: banco (pg_dump), arquivos dos casos e configuração, num único .tar.gz (só root).
# Guarda os 14 mais recentes + o primeiro de cada um dos últimos 6 meses. Contém dados sensíveis: a cópia externa é cifrada.
set -euo pipefail
D=$BACKUP_DIR; install -d -m 0700 "\$D"; T=\$(date +%Y%m%d-%H%M); W=\$(mktemp -d); trap 'rm -rf "\$W"' EXIT
(cd / && runuser -u postgres -- pg_dump -p $(pg_port) -Fc $DB_NAME) >"\$W/db.dump"
tar -C $DATA_DIR -cf "\$W/storage.tar" storage
cp -a $ETC_DIR "\$W/etc"
tar -C "\$W" -czf "\$D/clinigraph-\$T.tar.gz.tmp" db.dump storage.tar etc && mv "\$D/clinigraph-\$T.tar.gz.tmp" "\$D/clinigraph-\$T.tar.gz"
chmod 600 "\$D/clinigraph-\$T.tar.gz"
cd "\$D"
KEEP=\$( (ls -1t clinigraph-*.tar.gz | head -14; for m in 0 1 2 3 4 5; do { ls -1 clinigraph-\$(date -d "-\$m month" +%Y%m)*.tar.gz 2>/dev/null || true; } | head -1; done) | sort -u)
for f in clinigraph-*.tar.gz; do echo "\$KEEP" | grep -qx "\$f" || rm -f "\$f"; done
echo "\$(date) backup ok: \$D/clinigraph-\$T.tar.gz (\$(du -h "\$D/clinigraph-\$T.tar.gz" | cut -f1))"
BKP
  put /etc/systemd/system/clinigraph-backup.service 0644 root:root <<'SVC'
[Unit]
Description=Backup do CliniGraph 3D
[Service]
Type=oneshot
ExecStart=/usr/local/bin/clinigraph-backup
SVC
  put /etc/systemd/system/clinigraph-backup.timer 0644 root:root <<'TMR'
[Unit]
Description=Backup diario do CliniGraph 3D
[Timer]
OnCalendar=*-*-* 03:40:00
Persistent=true
[Install]
WantedBy=timers.target
TMR
  run systemctl daemon-reload
  run systemctl enable --now clinigraph-backup.timer
  if ((DRY)) || ! ls "$BACKUP_DIR"/clinigraph-*.tar.gz >/dev/null 2>&1; then run systemctl start clinigraph-backup.service; fi
  verify_backup
}

# ---------------------------------------------------------------- relatório
report() {
  printf '\n%s== Resumo ==%s\n' "$B" "$Z"
  local r; for r in "${RES[@]:-}"; do [[ $r == FAIL::* ]] && printf '  %s✘%s %s\n' "$R" "$Z" "${r#FAIL::}"; done
  for r in "${RES[@]:-}"; do [[ $r == WARN::* ]] && printf '  %s!%s %s\n' "$Y" "$Z" "${r#WARN::}"; done
  local okn=0; for r in "${RES[@]:-}"; do [[ $r == OK::* ]] && okn=$((okn + 1)); done
  printf '  %s verificações OK, %s avisos, %s falhas.\n' "$okn" "$WARNS" "$FAILS"
}
next_steps() {
  local url; if [[ -n $DOMAIN ]]; then url="https://$DOMAIN/"; else url="http://$(public_ip)/"; fi
  cat <<TXT

Próximos passos:
  1) Chaves (IA, Agora, e-mail): segredo CLINIGRAPH_ENV no GitHub (mesmo formato do .env do appet)
     ou, aqui na VPS:  sudo bash $APP_DIR/deploy/configurar.sh
  2) Crie o primeiro usuário:   sudo clinigraph-admin user:create voce@exemplo.com pesquisador "Pesq. A1"
  3) Acesse: $url
  4) Verificar tudo de novo: sudo bash $APP_DIR/scripts/vps-install.sh --check
  5) Testar cada provedor:   sudo bash $APP_DIR/deploy/diagnostico.sh
  6) Logs:                   sudo journalctl -u $SERVICE -f
  Backups em $BACKUP_DIR (contêm dados sensíveis: a cópia externa do GitHub é cifrada com BACKUP_PASSWORD).
TXT
}

verify_all() { verify_base; verify_node; verify_pg; verify_user; verify_code; verify_env; verify_db; verify_service; verify_nginx; verify_fw; verify_backup; }
main() {
  ((DRY)) || pg_detect
  case $MODE in
    check) preflight; resolve_port; find_node || true; step "Verificação completa (nada é alterado)"; verify_all ;;
    update) preflight; resolve_port; install_node; fetch_code; setup_env; setup_db; install_service; verify_code ;;
    install) preflight; resolve_port; install_base; install_node; install_postgres; setup_user_dirs; fetch_code; setup_env; setup_db; install_service; install_nginx; setup_firewall; setup_backup ;;
  esac
  report
  [[ $MODE == install ]] && ((FAILS == 0)) && next_steps
  ((FAILS == 0))
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main; fi
