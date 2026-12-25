#!/usr/bin/env bash
# Instala ou atualiza o CliniGraph 3D numa VPS Linux (Ubuntu/Debian), atrás de proxy reverso com HTTPS.
# Mesmo modelo do appet. Uso (root ou sudo), na pasta do app (/opt/clinigraph):
#   bash deploy/vps-preparar.sh --dominio clinigraph.m3d.pro [--email voce@exemplo.com] [--porta 3200] [--env /tmp/clinigraph.env] [--env-comum /tmp/m3d.env]
# Credenciais comuns a todos os apps (IA, e-mail, Agora, Stripe…) ficam em /etc/m3d/comum.env: veja deploy/m3d-env.sh.
# É o que o GitHub Actions roda a cada push na main. Pode rodar quantas vezes quiser:
#   1. Node.js 22+ (se o do sistema for mais antigo, instala um Node só do CliniGraph em ./node, sem mexer nos outros apps);
#   2. PostgreSQL + pgvector (usa o cluster que já existir; não reinicia);
#   3. porta própria a partir de 3200 (só na 1ª vez; fica gravada em .env) e app preso em 127.0.0.1;
#   4. .env com as características do CliniGraph + chaves (--env), banco, papéis e migrações;
#   5. serviço systemd "clinigraph", proxy reverso do domínio (nginx existente, Caddy existente ou instala nginx) e HTTPS;
#   6. registros de acesso (190 dias), backup diário e conferência.
set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then exec sudo -E bash "$0" "$@"; fi
cd "$(dirname "$0")/.."
APP_DIR="$(pwd)"
APP_USER="clinigraph"
PORTA_BASE=3200          # appet usa 3100; o CliniGraph começa em 3200
DB_NOME=clinigraph DB_APP=app_user DB_ADMIN=clinigraph_admin
NODE_MIN=22 NODE_MAJOR=24

DOMINIO=""; EMAIL=""; PORTA_PEDIDA=""; ENV_NOVO=""; ENV_COMUM=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dominio) DOMINIO="${2:-}"; shift 2 ;;
    --email) EMAIL="${2:-}"; shift 2 ;;
    --porta) PORTA_PEDIDA="${2:-}"; shift 2 ;;
    --env) ENV_NOVO="${2:-}"; shift 2 ;;
    --env-comum) ENV_COMUM="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; exit 2 ;;
  esac
done
[ -n "$DOMINIO" ] || { echo "Informe --dominio (ex.: --dominio clinigraph.m3d.pro)" >&2; exit 2; }
[[ $DOMINIO =~ ^[A-Za-z0-9.-]+$ ]] || { echo "Domínio inválido" >&2; exit 2; }
URL="https://$DOMINIO"

ok()  { printf '\033[32m✔\033[0m %s\n' "$*"; }
av()  { printf '\033[33m!\033[0m %s\n' "$*"; }
erro(){ printf '\033[31m✘\033[0m %s\n' "$*" >&2; }
titulo(){ printf '\n\033[1m== %s ==\033[0m\n' "$*"; }
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
apt_instalar(){ command -v apt-get >/dev/null 2>&1 || { erro "Sem apt-get: instale manualmente: $*"; return 1; }; apt-get update -qq >/dev/null; apt-get install -y -qq "$@" >/dev/null; }

# ---------- 0) DNS ----------
titulo "DNS de $DOMINIO"
IP_VPS="$(curl -fsS4 --max-time 6 https://api.ipify.org 2>/dev/null || { hostname -I 2>/dev/null || true; } | awk '{print $1}')"
IP_DNS="$( { getent ahostsv4 "$DOMINIO" 2>/dev/null || true; } | awk 'NR==1{print $1}')"
DNS_OK=0
if [ -z "$IP_DNS" ]; then av "$DOMINIO ainda não resolve. Crie um registro A: $DOMINIO -> $IP_VPS (o HTTPS fica para a próxima execução)."
elif [ "$IP_DNS" != "$IP_VPS" ]; then av "$DOMINIO aponta para $IP_DNS, mas esta VPS é $IP_VPS (Cloudflare com proxy laranja também causa isso)."
else DNS_OK=1; ok "$DOMINIO -> $IP_VPS"; fi

# ---------- 1) Node.js ----------
titulo "Node.js"
for c in ss:iproute2 curl:curl rsync:rsync xz:xz-utils sha256sum:coreutils; do command -v "${c%%:*}" >/dev/null 2>&1 || apt_instalar "${c#*:}" ca-certificates; done
versao(){ "$1" -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0; }
# O serviço roda como "clinigraph", isolado de /root e /home (ProtectHome): um Node do nvm ou de pasta pessoal não serve.
node_do_sistema(){
  local c; c="$(command -v node 2>/dev/null || true)"; [ -n "$c" ] || return 1
  c="$(readlink -f "$c")"
  case "$c" in /root/*|/home/*) av "Ignorando o Node em $c (pasta pessoal; o serviço não tem acesso)."; return 1 ;; esac
  [ "$(versao "$c")" -ge "$NODE_MIN" ] || return 1
  echo "$c"
}
NODE=""
if [ -x "$APP_DIR/node/bin/node" ] && [ "$(versao "$APP_DIR/node/bin/node")" -ge "$NODE_MIN" ]; then NODE="$APP_DIR/node/bin/node"
elif SIS="$(node_do_sistema)"; then NODE="$SIS"
else
  # Node privado do CliniGraph, conferido por SHA-256; o Node do sistema (usado pelo appet) fica como está.
  case "$(uname -m)" in x86_64) ARQ=x64 ;; aarch64) ARQ=arm64 ;; *) erro "Arquitetura não suportada: $(uname -m)"; exit 1 ;; esac
  BASE="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x"
  av "Sem Node $NODE_MIN+ utilizável pelo serviço: instalando Node $NODE_MAJOR só para o CliniGraph em $APP_DIR/node…"
  LINHA="$(curl -fsSL "$BASE/SHASUMS256.txt" | grep -E " node-v[0-9.]+-linux-$ARQ\.tar\.xz$" | head -1)"
  [ -n "$LINHA" ] || { erro "Não encontrei o Node $NODE_MAJOR para linux-$ARQ."; exit 1; }
  TMP="$(mktemp -d)"; ARQV="${LINHA##* }"
  curl -fsSL -o "$TMP/$ARQV" "$BASE/$ARQV"
  echo "${LINHA%% *}  $TMP/$ARQV" | sha256sum -c --quiet - || { erro "Checagem SHA-256 do Node falhou."; exit 1; }
  rm -rf "$APP_DIR/node.novo"; mkdir -p "$APP_DIR/node.novo"
  tar -xJf "$TMP/$ARQV" -C "$APP_DIR/node.novo" --strip-components=1 --no-same-owner
  rm -rf "$APP_DIR/node" "$TMP"; mv "$APP_DIR/node.novo" "$APP_DIR/node"
  NODE="$APP_DIR/node/bin/node"
fi
NODE_DIR="$(dirname "$NODE")"
ok "Node $("$NODE" -v) · npm $(PATH="$NODE_DIR:$PATH" npm -v) ($NODE)"
id "$APP_USER" >/dev/null 2>&1 || useradd --system --no-create-home --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"

# ---------- 2) PostgreSQL + pgvector ----------
titulo "PostgreSQL e pgvector"
command -v psql >/dev/null 2>&1 && systemctl is-active --quiet postgresql || { av "Instalando o PostgreSQL…"; apt_instalar postgresql postgresql-contrib; systemctl enable --now postgresql >/dev/null 2>&1; }
# usa o cluster ativo de versão mais alta (a porta pode não ser 5432 numa VPS compartilhada)
PG_LINHA="$(pg_lsclusters -h 2>/dev/null | awk '$4=="online"{print $1" "$3}' | sort -n | tail -1)"
[ -n "$PG_LINHA" ] || { erro "Nenhum cluster PostgreSQL ativo (pg_lsclusters)."; exit 1; }
PG_VER="${PG_LINHA%% *}"; export PGPORT="${PG_LINHA##* }"
psql_su(){ (cd / && runuser -u postgres -- psql -X -q -v ON_ERROR_STOP=1 "$@"); }
psql_q(){ (cd / && runuser -u postgres -- psql -X -tA -d "$1" -c "$2" 2>/dev/null) || true; }
if ! dpkg -s "postgresql-$PG_VER-pgvector" >/dev/null 2>&1; then
  apt_instalar "postgresql-$PG_VER-pgvector" || {
    av "pgvector não está nos repositórios do sistema; adicionando o repositório oficial do PostgreSQL (PGDG)."
    /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y >/dev/null
    apt_instalar "postgresql-$PG_VER-pgvector" || { erro "Não foi possível instalar o pgvector."; exit 1; }
  }
fi
ok "PostgreSQL $PG_VER na porta $PGPORT, com pgvector (sem reiniciar: outros apps podem usá-lo)"

# ---------- 3) porta (só escolhe na primeira vez) e .env ----------
titulo "Porta e .env"
ENVC="$APP_DIR/.env"; ENVADM="$APP_DIR/.env.admin"
[ -f "$ENVC" ] || { cp "$APP_DIR/.env.example" "$ENVC"; sed -i '/^PORT=/d' "$ENVC"; }
chown root:root "$ENVC"; chmod 600 "$ENVC"
lerenv(){ { grep -E "^$1=" "${2:-$ENVC}" 2>/dev/null || true; } | tail -1 | cut -d= -f2-; }
gravar(){ local t; t="$(mktemp)"; grep -vE "^$1=" "$ENVC" > "$t" || true; printf '%s=%s\n' "$1" "$2" >> "$t"; cat "$t" > "$ENVC"; rm -f "$t"; }
apagar(){ local t; t="$(mktemp)"; grep -vE "^$1=" "$ENVC" > "$t" || true; cat "$t" > "$ENVC"; rm -f "$t"; }
padrao(){ [ -n "$(lerenv "$1")" ] || gravar "$1" "$2"; }
ocupada(){ ss -ltnH 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1\$"; }
livre_a_partir(){ local p="$1"; while ocupada "$p"; do p=$((p+1)); done; echo "$p"; }
# chaves geradas e mantidas na VPS: o segredo CLINIGRAPH_ENV nunca as substitui
PROTEGIDAS='^(PORT|HOST|PUBLIC_URL|NODE_ENV|TRUST_PROXY|AUTH_MODE|STORAGE_DIR|JWT_SECRET|APP_DB_PASSWORD|DATABASE_URL|ADMIN_DATABASE_URL|ADMIN_DB_PASSWORD|POSTGRES_PASSWORD|M3D_CONTA_URL|M3D_CLIENT_ID|M3D_CLIENT_SECRET)='

if [ -n "$ENV_NOVO" ] && [ -f "$ENV_NOVO" ]; then
  # como no appet, o segredo substitui o .env inteiro, menos as chaves protegidas (porta, senhas do banco, JWT…)
  { tr -d '\r' < "$ENV_NOVO" | grep -E '^[A-Za-z_][A-Za-z0-9_]*=' | grep -vE "$PROTEGIDAS" || true
    grep -E "$PROTEGIDAS" "$ENVC" || true; } > "$ENVC.novo"
  cat "$ENVC.novo" > "$ENVC"; rm -f "$ENVC.novo" "$ENV_NOVO"; ok "Chaves atualizadas a partir do segredo CLINIGRAPH_ENV"
fi
if [ -z "$(lerenv PORT)" ]; then
  if [ -n "$PORTA_PEDIDA" ]; then
    [ "$PORTA_PEDIDA" -gt 1000 ] 2>/dev/null || { erro "--porta deve ser maior que 1000"; exit 2; }
    ocupada "$PORTA_PEDIDA" && { erro "A porta $PORTA_PEDIDA já está em uso."; exit 1; }
    gravar PORT "$PORTA_PEDIDA"
  else gravar PORT "$(livre_a_partir "$PORTA_BASE")"; fi
fi
PORTA="$(lerenv PORT)"
# características fixas do CliniGraph em produção
gravar PUBLIC_URL "$URL"; gravar HOST 127.0.0.1; gravar NODE_ENV production; gravar TRUST_PROXY 1
gravar AUTH_MODE local; gravar STORAGE_DIR "$APP_DIR/storage"
APPW="$(lerenv APP_DB_PASSWORD)"; [ -n "$APPW" ] || { APPW="$(openssl rand -hex 24)"; gravar APP_DB_PASSWORD "$APPW"; }
[ "$(lerenv JWT_SECRET | wc -c)" -gt 32 ] || gravar JWT_SECRET "$(openssl rand -hex 32)"
gravar DATABASE_URL "postgres://$DB_APP:$APPW@127.0.0.1:$PGPORT/$DB_NOME"
[ -n "$(lerenv AI_ORDER)" ] || padrao AI_PROVIDER_ORDER anthropic,gemini,openai,pollinations
padrao AI_TIMEOUT_MS 20000; padrao ALLOW_AI_FILE_TRANSCRIPTION false; padrao AI_POLLINATIONS_ANON false
# o superusuário do banco nunca vai para o processo do app: fica em .env.admin (só root)
for k in ADMIN_DATABASE_URL ADMIN_DB_PASSWORD POSTGRES_PASSWORD; do apagar "$k"; done
[ -f "$ENVADM" ] || : > "$ENVADM"; chmod 600 "$ENVADM"
ADMW="$(lerenv ADMIN_DB_PASSWORD "$ENVADM")"; [ -n "$ADMW" ] || ADMW="$(openssl rand -hex 24)"
printf 'ADMIN_DB_PASSWORD=%s\nADMIN_DATABASE_URL=postgres://%s:%s@127.0.0.1:%s/%s\nJWT_SECRET=%s\nAUTH_MODE=local\n' \
  "$ADMW" "$DB_ADMIN" "$ADMW" "$PGPORT" "$DB_NOME" "$(lerenv JWT_SECRET)" > "$ENVADM"
chown root:root "$ENVC" "$ENVADM"; chmod 600 "$ENVC" "$ENVADM"
ok "Porta interna: $PORTA (somente 127.0.0.1) · .env em $ENVC (só root)"
# credenciais comuns a todos os apps m3d.pro: /etc/m3d/comum.env, administradas com m3d-env
install -m 755 "$APP_DIR/deploy/m3d-env.sh" /usr/local/bin/m3d-env
if [ -n "$ENV_COMUM" ] && [ -f "$ENV_COMUM" ]; then /usr/local/bin/m3d-env carregar "$ENV_COMUM" >/dev/null && ok "Credenciais comuns atualizadas (segredo M3D_ENV_COMUM)"; rm -f "$ENV_COMUM"; fi
ok "Credenciais comuns: $(/usr/local/bin/m3d-env | grep -cE '^  [A-Z]' || true) chaves em /etc/m3d/comum.env (prevalecem sobre o .env do app)"

# ---------- 4) banco, papéis e migrações ----------
titulo "Banco de dados"
[ "$(psql_q postgres "select 1 from pg_database where datname='$DB_NOME'")" = 1 ] || (cd / && runuser -u postgres -- createdb "$DB_NOME")
psql_su -d postgres <<SQL
do \$\$ begin
  if not exists (select from pg_roles where rolname='$DB_ADMIN') then create role $DB_ADMIN login superuser password '$ADMW';
  else alter role $DB_ADMIN login superuser password '$ADMW'; end if;
end \$\$;
SQL
psql_su -d "$DB_NOME" -c "create table if not exists _migrations(name text primary key, applied_at timestamptz default now())"
for f in "$APP_DIR"/db/*; do
  n="$(basename "$f")"; case "$n" in *.sql|*.sh) ;; *) continue ;; esac
  [ "$(psql_q "$DB_NOME" "select 1 from _migrations where name='$n'")" = 1 ] && continue
  echo "   > aplicando $n"
  if [ "${n##*.}" = sql ]; then psql_su -1 -d "$DB_NOME" < "$f" || { erro "Falha ao aplicar $n"; exit 1; }
  else (cd / && runuser -u postgres -- env POSTGRES_USER=postgres POSTGRES_DB="$DB_NOME" APP_DB_PASSWORD="$APPW" bash "$f") || { erro "Falha ao aplicar $n"; exit 1; }; fi
  psql_su -d "$DB_NOME" -c "insert into _migrations(name) values('$n')"
done
# a senha do app_user segue o .env (o 02_local_roles.sh só a define na 1ª vez)
psql_su -d postgres -c "alter role $DB_APP password '$APPW'"
ok "Banco $DB_NOME: $(psql_q "$DB_NOME" "select count(*) from _migrations") migrações aplicadas"

# ---------- 5) dependências e serviço ----------
titulo "Serviço"
install -d -m 0700 -o "$APP_USER" -g "$APP_USER" "$APP_DIR/storage"
install -d -m 0700 -o root -g root "$APP_DIR/backups"
(cd "$APP_DIR" && PATH="$NODE_DIR:$PATH" npm ci --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error >/dev/null)
# primeiro acesso: garante o login "root" (administrador) com a senha padrão e troca obrigatória no 1º login
INI="$(lerenv ROOT_SENHA_INICIAL)"; INI="${INI:-arcano}"
ROOTH="$(psql_q "$DB_NOME" "select pw_hash from local_users where email='root'")"
if [ -z "$ROOTH" ]; then
  (cd "$APP_DIR" && ADMIN_DATABASE_URL="postgres://$DB_ADMIN:$ADMW@127.0.0.1:$PGPORT/$DB_NOME" MUST_CHANGE=1 NEW_USER_PASSWORD="$INI" "$NODE" scripts/set-password.js root "" admin "Administração" "Grupo CliniGraph" >/dev/null) \
    && ok "Login de primeiro acesso: usuário root, senha padrão (o sistema exige uma senha nova no primeiro login)" || av "Não consegui criar o login root de primeiro acesso"
elif (cd "$APP_DIR" && PW_HASH="$ROOTH" PW="$INI" "$NODE" -e 'require("./server/pw").verify(process.env.PW,process.env.PW_HASH).then(v=>process.exit(v?0:1))'); then
  psql_su -d "$DB_NOME" -c "update local_users set must_change=true where email='root'"
  av "O login root ainda usa a senha padrão: a troca fica obrigatória no próximo login"
fi
find "$APP_DIR" -maxdepth 1 -mindepth 1 ! -name storage ! -name backups ! -name '.env' ! -name '.env.admin' -exec chown -R root:"$APP_USER" {} + -exec chmod -R go-w,g+rX {} +
chmod 0750 "$APP_DIR"; chown root:"$APP_USER" "$APP_DIR"
# A porta gravada precisa estar livre. Processo antigo do próprio CliniGraph: encerra. Outro programa: muda de porta.
systemctl stop clinigraph >/dev/null 2>&1 || true
pid_porta(){ ss -ltnpH "( sport = :$1 )" 2>/dev/null | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2; }
if ocupada "$PORTA"; then
  PID="$(pid_porta "$PORTA")"
  if [ -n "$PID" ] && [ "$(readlink -f "/proc/$PID/cwd" 2>/dev/null)" = "$APP_DIR" ]; then
    kill "$PID" 2>/dev/null || true; sleep 2; ocupada "$PORTA" && { kill -9 "$PID" 2>/dev/null || true; sleep 1; }
    ok "Processo antigo do CliniGraph (pid $PID) encerrado; porta $PORTA liberada"
  fi
fi
if ocupada "$PORTA"; then
  PID="$(pid_porta "$PORTA")"; DONO="$( [ -n "$PID" ] && tr '\0' ' ' < "/proc/$PID/cmdline" 2>/dev/null | cut -c1-80 )"
  NOVA="$(livre_a_partir $((PORTA + 1)))"
  av "A porta $PORTA está em uso por outro programa (pid ${PID:-?}: ${DONO:-desconhecido}). O CliniGraph passa para a porta $NOVA."
  gravar PORT "$NOVA"; PORTA="$NOVA"
fi
sed -e "s#__DIR__#$APP_DIR#g" -e "s#__USER__#$APP_USER#g" -e "s#__NODE__#$NODE#g" "$APP_DIR/deploy/clinigraph.service" > /etc/systemd/system/clinigraph.service
systemctl daemon-reload
systemctl enable clinigraph >/dev/null 2>&1
systemctl restart clinigraph
sleep 3
systemctl is-active --quiet clinigraph && ok "Serviço clinigraph ativo" || { erro "O serviço não subiu: journalctl -u clinigraph -n 50"; journalctl -u clinigraph -n 30 --no-pager || true; exit 1; }
install -m 750 "$APP_DIR/deploy/clinigraph-admin.sh" /usr/local/bin/clinigraph-admin

# ---------- 6) proxy reverso + HTTPS ----------
titulo "Proxy reverso $DOMINIO -> 127.0.0.1:$PORTA"
ativo(){ systemctl is-active --quiet "$1" 2>/dev/null; }
dono_porta(){ ss -ltnpH "( sport = :$1 )" 2>/dev/null | grep -o 'users:(("[^"]*' | head -1 | cut -d'"' -f2; }
MODO=""
if ativo nginx; then MODO=nginx
elif ativo caddy; then MODO=caddy
else
  D80="$(dono_porta 80)"; D443="$(dono_porta 443)"
  if [ -n "$D80$D443" ]; then
    erro "As portas 80/443 estão com outro programa (${D80:-?}/${D443:-?}), que não é nginx nem Caddy."
    echo "   Configure nele: $DOMINIO -> http://127.0.0.1:$PORTA"; exit 1
  fi
  av "Nenhum proxy encontrado: instalando o nginx…"; apt_instalar nginx; systemctl enable --now nginx >/dev/null 2>&1; MODO=nginx
fi
if [ "$MODO" = nginx ]; then
  if [ -d /etc/nginx/sites-available ]; then CONF="/etc/nginx/sites-available/$DOMINIO.conf"; LINK="/etc/nginx/sites-enabled/$DOMINIO.conf"
  else CONF="/etc/nginx/conf.d/$DOMINIO.conf"; LINK=""; fi
  CERT="/etc/letsencrypt/live/$DOMINIO"
  # nginx >= 1.25.1 usa "http2 on;"; os anteriores (Ubuntu 22.04/24.04) usam "listen 443 ssl http2"
  NGV="$(nginx -v 2>&1 | sed -nE 's#.*/([0-9]+)\.([0-9]+)\.([0-9]+).*#\1 \2 \3#p')"
  if [ -n "$NGV" ] && [ "$(printf '%03d%03d%03d' $NGV)" -ge 001025001 ]; then L443="listen 443 ssl; listen [::]:443 ssl; http2 on;"
  else L443="listen 443 ssl http2; listen [::]:443 ssl http2;"; fi
  # uploads de até 11 MB (arquivos do caso) + folga
  bloco_proxy="    client_max_body_size 12m;
    server_tokens off;
    location / {
        proxy_pass http://127.0.0.1:$PORTA;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$clinigraph_conexao;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 120s;
    }"
  escrever_conf(){
    local antigo=""; [ -f "$CONF" ] && antigo="$(cat "$CONF")"
    {
      echo "# CliniGraph 3D — gerado por deploy/vps-preparar.sh (é regravado a cada atualização)"
      echo "map \$http_upgrade \$clinigraph_conexao { default upgrade; '' close; }"
      if [ -f "$CERT/fullchain.pem" ]; then
        echo "server { listen 80; listen [::]:80; server_name $DOMINIO;"
        echo "    location /.well-known/acme-challenge/ { root /var/www/html; }"
        echo "    location / { return 301 https://\$host\$request_uri; } }"
        echo "server { $L443 server_name $DOMINIO;"
        echo "    ssl_certificate $CERT/fullchain.pem; ssl_certificate_key $CERT/privkey.pem;"
        echo "    access_log /var/log/nginx/clinigraph.access.log;"
        [ -f /etc/letsencrypt/options-ssl-nginx.conf ] && echo "    include /etc/letsencrypt/options-ssl-nginx.conf;"
        echo "$bloco_proxy"; echo "}"
      else
        echo "server { listen 80; listen [::]:80; server_name $DOMINIO;"
        echo "    location /.well-known/acme-challenge/ { root /var/www/html; }"
        echo "    access_log /var/log/nginx/clinigraph.access.log;"
        echo "$bloco_proxy"; echo "}"
      fi
    } > "$CONF"
    [ -n "$LINK" ] && ln -sf "$CONF" "$LINK"
    if ! nginx -t >/dev/null 2>&1; then   # nunca deixa o nginx dos outros sites quebrado
      nginx -t 2>&1 | tail -3 || true
      if [ -n "$antigo" ]; then printf '%s\n' "$antigo" > "$CONF"; else rm -f "$CONF" ${LINK:+"$LINK"}; fi
      erro "Configuração do nginx inválida; a anterior foi mantida e os outros sites não foram afetados."; exit 1
    fi
    systemctl reload nginx
  }
  mkdir -p /var/www/html
  escrever_conf
  ok "nginx: $CONF"
  if [ ! -f "$CERT/fullchain.pem" ]; then
    if [ "$DNS_OK" -eq 1 ]; then
      command -v certbot >/dev/null 2>&1 || apt_instalar certbot
      if [ -n "$EMAIL" ]; then CB_MAIL=(-m "$EMAIL"); else CB_MAIL=(--register-unsafely-without-email); fi
      if certbot certonly --webroot -w /var/www/html -d "$DOMINIO" --non-interactive --agree-tos "${CB_MAIL[@]}" > /tmp/clinigraph-certbot.log 2>&1; then
        escrever_conf; ok "HTTPS ativo (Let's Encrypt; renovação automática pelo certbot)"
      else
        av "Não consegui o certificado. Motivo informado pelo certbot:"; grep -iE "error|detail|problem|timeout|unauthorized|refused" /tmp/clinigraph-certbot.log | tail -5 | sed 's/^/     /'
        echo "     Teste: curl -I http://$DOMINIO/.well-known/acme-challenge/x  (deve responder 404 do nginx, não 301 nem erro de conexão)"
      fi
    else av "Sem HTTPS por enquanto: o DNS de $DOMINIO ainda não aponta para esta VPS."; fi
  else ok "Certificado HTTPS já existente"; fi
  mkdir -p /etc/letsencrypt/renewal-hooks/deploy 2>/dev/null && printf '#!/bin/sh\nsystemctl reload nginx\n' > /etc/letsencrypt/renewal-hooks/deploy/recarregar-nginx.sh && chmod +x /etc/letsencrypt/renewal-hooks/deploy/recarregar-nginx.sh || true
else
  CF=/etc/caddy/Caddyfile; touch "$CF"
  sed -i '/# clinigraph-inicio/,/# clinigraph-fim/d' "$CF"
  printf '# clinigraph-inicio (gerado por deploy/vps-preparar.sh)\n%s {\n    request_body {\n        max_size 12MB\n    }\n    reverse_proxy 127.0.0.1:%s\n}\n# clinigraph-fim\n' "$DOMINIO" "$PORTA" >> "$CF"
  caddy validate --config "$CF" --adapter caddyfile >/dev/null 2>&1 && systemctl reload caddy
  ok "Caddy: $DOMINIO -> 127.0.0.1:$PORTA (o Caddy cuida do HTTPS sozinho)"
fi
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null; ok "Firewall (ufw): 80 e 443 liberadas"; fi

# ---------- 7) registros e backup ----------
titulo "Registros de acesso (6 meses) e backup diário"
# Marco Civil (art. 15): guardar registros de acesso por 6 meses
cat > /etc/logrotate.d/clinigraph <<'LR'
/var/log/nginx/clinigraph.access.log {
    daily
    rotate 190
    missingok
    notifempty
    compress
    delaycompress
    dateext
    sharedscripts
    postrotate
        [ -s /run/nginx.pid ] && kill -USR1 "$(cat /run/nginx.pid)" || true
    endscript
}
LR
ok "Registros de acesso guardados por 190 dias (/var/log/nginx/clinigraph.access.log)"
# backup diário do banco, dos arquivos dos casos e da configuração: 14 dias + 1 por mês (6 meses)
install -m 755 "$APP_DIR/deploy/clinigraph-backup.sh" /usr/local/bin/clinigraph-backup
install -m 755 "$APP_DIR/deploy/clinigraph-restaurar.sh" /usr/local/bin/clinigraph-restaurar
echo "40 3 * * * root /usr/local/bin/clinigraph-backup >> /var/log/clinigraph-backup.log 2>&1" > /etc/cron.d/clinigraph-backup
chmod 644 /etc/cron.d/clinigraph-backup
/usr/local/bin/clinigraph-backup >> /var/log/clinigraph-backup.log 2>&1 && ok "Backup feito agora e agendado para todo dia às 03:40 ($(find "$APP_DIR/backups" -name 'clinigraph-*.tar.gz' | wc -l) cópias em $APP_DIR/backups)" || av "Backup falhou: veja /var/log/clinigraph-backup.log"

# ---------- 8) conferência ----------
titulo "Conferência"
falhou=0
for _ in $(seq 1 30); do curl -fsS --max-time 3 "http://127.0.0.1:$PORTA/api/health" >/dev/null 2>&1 && break; sleep 2; done
curl -fsS --max-time 10 "http://127.0.0.1:$PORTA/" >/dev/null && ok "app responde em 127.0.0.1:$PORTA" || { erro "app não responde em 127.0.0.1:$PORTA"; falhou=1; }
curl -fsS --max-time 10 "http://127.0.0.1:$PORTA/api/health" && echo || { erro "API não responde (journalctl -u clinigraph)"; falhou=1; }
curl -fsS --max-time 10 "http://127.0.0.1:$PORTA/api/ready" >/dev/null && ok "API alcança o banco" || { erro "API não alcança o banco (journalctl -u clinigraph)"; falhou=1; }
ss -ltnH | awk '{print $4}' | grep -qE "^(0\.0\.0\.0|\[::\]|\*):$PORTA$" && { erro "porta $PORTA exposta fora do servidor"; falhou=1; } || ok "porta $PORTA escuta só em 127.0.0.1"
[ "$(psql_q "$DB_NOME" "select count(*) from pg_class where relname in ('cases','case_files','notifications') and relrowsecurity")" = 3 ] && ok "RLS ativo nas tabelas de casos" || { erro "RLS não está ativo nas tabelas de casos"; falhou=1; }
[ "$(psql_q postgres "select 1 from pg_roles where rolname='$DB_APP' and not rolsuper and not rolbypassrls")" = 1 ] && ok "$DB_APP sem superusuário e sem bypass de RLS" || { erro "$DB_APP com privilégios demais"; falhou=1; }
if curl -fsS --max-time 15 "$URL/api/health" >/dev/null 2>&1; then ok "$URL no ar"
elif curl -fsS --max-time 15 -H "Host: $DOMINIO" "http://127.0.0.1/api/health" >/dev/null 2>&1; then av "O proxy funciona, mas $URL ainda não abre de fora (DNS/HTTPS)."
else av "$URL ainda não responde."; fi
[ "$falhou" -eq 0 ] || exit 1
ok "Pronto: $URL"
[ -n "$(psql_q "$DB_NOME" "select 1 from local_users limit 1")" ] || echo "   Crie o primeiro usuário:  clinigraph-admin user:create voce@exemplo.com pesquisador \"Pesq. A1\""
