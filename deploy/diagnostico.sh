#!/usr/bin/env bash
# Confere a instalação do CliniGraph e testa de verdade cada provedor de IA (rodar NA VPS, como root):
#   bash /opt/clinigraph/deploy/diagnostico.sh
# Não altera nada. Lê /opt/clinigraph/.env sem executá-lo; para a IA envia só a frase de teste "Responda só: ok".
set -uo pipefail
APP=/opt/clinigraph ENVF=/opt/clinigraph/.env
[ -r "$ENVF" ] || { echo "Sem acesso a $ENVF (rode como root, depois de deploy/vps-preparar.sh)."; exit 1; }
NODE=$APP/node/bin/node; [ -x "$NODE" ] || NODE=$(sed -n "s/^ExecStart=\([^ ]*\).*/\1/p" /etc/systemd/system/clinigraph.service)
lerenv(){ local v; v=$({ grep -hE "^$1=.+" /etc/m3d/comum.env 2>/dev/null || true; } | tail -1 | cut -d= -f2-); [ -n "$v" ] || v=$({ grep -E "^$1=" "$ENVF" || true; } | tail -1 | cut -d= -f2-); echo "$v"; }
PORTA=$(lerenv PORT); DOM=$(lerenv PUBLIC_URL); DOM=${DOM#https://}
export PGPORT; PGPORT=$(lerenv DATABASE_URL | sed -E 's#.*@[^:/]+:([0-9]+)/.*#\1#')
ok(){ printf '  ✔ %s\n' "$*"; }; no(){ printf '  ✘ %s\n' "$*"; }; av(){ printf '  ! %s\n' "$*"; }
q(){ (cd / && runuser -u postgres -- psql -X -tA -d "$1" -c "$2" 2>/dev/null) || true; }

echo "── Serviço (porta $PORTA, Node $("$NODE" -v))"
systemctl is-active --quiet clinigraph && ok "serviço clinigraph ativo" || no "serviço parado: journalctl -u clinigraph -n 50"
curl -fsS -m 5 "http://127.0.0.1:$PORTA/api/health" 2>/dev/null | sed 's/^/  · /'; echo
curl -fsS -m 5 "http://127.0.0.1:$PORTA/api/ready" >/dev/null 2>&1 && ok "API alcança o banco" || no "API não alcança o banco"
ss -ltnH | awk '{print $4}' | grep -qE "^(0\.0\.0\.0|\[::\]|\*):$PORTA$" && no "porta $PORTA exposta fora do servidor" || ok "porta $PORTA só em 127.0.0.1"

echo "── Banco (PostgreSQL na porta $PGPORT)"
ok "migrações aplicadas: $(q clinigraph "select count(*) from _migrations") de $(find "$APP/db" -maxdepth 1 -type f \( -name '*.sql' -o -name '*.sh' \) | wc -l)"
[ "$(q clinigraph "select count(*) from pg_class where relname in ('cases','case_files','notifications') and relrowsecurity")" = 3 ] && ok "RLS ativo nas tabelas de casos" || no "RLS desligado em alguma tabela de casos"
[ "$(q postgres "select 1 from pg_roles where rolname='app_user' and not rolsuper and not rolbypassrls")" = 1 ] && ok "app_user sem superusuário e sem bypass de RLS" || no "app_user com privilégios demais"
ok "usuários cadastrados: $(q clinigraph "select count(*) from local_users")"

echo "── Proxy e HTTPS ($DOM)"
CONF=$(ls /etc/nginx/sites-enabled/"$DOM".conf /etc/nginx/conf.d/"$DOM".conf 2>/dev/null | head -1)
[ -n "$CONF" ] && ok "nginx: $CONF" || { grep -q '# clinigraph-inicio' /etc/caddy/Caddyfile 2>/dev/null && ok "Caddy: bloco clinigraph no Caddyfile" || av "nenhuma configuração de proxy encontrada"; }
PEM=/etc/letsencrypt/live/$DOM/fullchain.pem
if [ -f "$PEM" ]; then openssl x509 -checkend $((20*86400)) -noout -in "$PEM" >/dev/null && ok "certificado válido por mais de 20 dias" || no "certificado vence em menos de 20 dias"; fi
curl -fsS -m 10 "https://$DOM/api/health" >/dev/null 2>&1 && ok "https://$DOM no ar" || av "https://$DOM não abre daqui (DNS, Cloudflare ou certificado)"

echo "── Backup"
ULT=$(ls -1t "$APP"/backups/clinigraph-*.tar.gz 2>/dev/null | head -1)
[ -n "$ULT" ] && ok "último: $(basename "$ULT") ($(du -h "$ULT" | cut -f1)); $(ls "$APP"/backups/clinigraph-*.tar.gz | wc -l) cópias" || no "nenhum backup em $APP/backups"
[ -f /etc/cron.d/clinigraph-backup ] && ok "agendado todo dia às 03:40" || no "backup não agendado"

echo "── IA (cada provedor separadamente)"
cd "$APP" || exit 1
for p in anthropic gemini openai openai_alt pollinations pollinations_free; do
  r=$(ENVF="$ENVF" P="$p" timeout 60 "$NODE" -e '
    const fs = require("fs"), env = {};
    for (const f of [process.env.ENVF, "/etc/m3d/comum.env"]) { if (!fs.existsSync(f)) continue;
      for (const l of fs.readFileSync(f, "utf8").split("\n")) { const m = l.match(/^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/); if (m && (m[2] || !env[m[1]])) env[m[1]] = m[2]; } }
    delete env.AI_ORDER; env.AI_PROVIDER_ORDER = process.env.P; env.AI_TIMEOUT_MS = "25000";
    require("./server/ai-router").complete("Responda só: ok", { env })
      .then((x) => console.log("✓ responde: " + x.text.trim().slice(0, 40)))
      .catch((e) => console.log((e.attempts || []).map((a) => a.error).join(" | ") === "sem chave" ? "· não configurado" : "✗ " + (e.attempts || [e.message]).map((a) => a.error || a).join(" | ").slice(0, 200)));' 2>&1 | tail -1)
  printf '  %-18s %s\n' "$p" "$r"
done
echo "── Credenciais comuns (/etc/m3d/comum.env)"
m3d-env 2>/dev/null | sed -n '2,40p' | sed 's/^/  /' || av "m3d-env não instalado"
echo "── Vídeo (Agora)"
[ -n "$(lerenv AGORA_APP_ID)" ] && [ -n "$(lerenv AGORA_APP_CERTIFICATE)" ] && ok "chaves presentes" || av "não configurado"
