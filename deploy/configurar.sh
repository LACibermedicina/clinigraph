#!/usr/bin/env bash
# Assistente de chaves do CliniGraph (rodar NA VPS, como root):   bash /opt/clinigraph/deploy/configurar.sh
# Pergunta só o que você quiser configurar (Enter pula), grava em /opt/clinigraph/.env sem apagar o resto,
# reinicia, confere e, se o gh estiver logado, copia as chaves (sem as senhas do banco) para o segredo CLINIGRAPH_ENV.
set -euo pipefail
ENVF=/opt/clinigraph/.env
[ -f "$ENVF" ] || { echo "❌ Não achei $ENVF. Rode primeiro deploy/vps-preparar.sh (ou publique pelo GitHub)."; exit 1; }
install -d -m 700 /opt/clinigraph/backups; cp -p "$ENVF" "/opt/clinigraph/backups/env.bak.$(date +%s)"
setkey(){ local t; t=$(mktemp); grep -v "^$1=" "$ENVF" >"$t" || true; printf '%s=%s\n' "$1" "$2" >>"$t"; cat "$t" >"$ENVF"; rm -f "$t"; }
cur(){ { grep -E "^$1=" "$ENVF" || true; } | head -1 | cut -d= -f2-; }
ask(){ # ask VAR "pergunta" [prefixo-esperado] [s = secreto]
  local v dica=""; [ -n "$(cur "$1")" ] && dica=" [já configurado — Enter mantém]"
  if [ "${4:-}" = s ]; then read -r -s -p "  $2$dica: " v </dev/tty; echo; else read -r -p "  $2$dica: " v </dev/tty; fi
  [ -z "$v" ] && return 0
  if [ -n "${3:-}" ] && [[ "$v" != $3* ]]; then echo "    ⚠️  esperado começar com $3 — ignorado"; return 0; fi
  setkey "$1" "$v"; echo "    ✓ $1 gravado"
}
secao(){ echo; echo "── $1"; }

secao "INTELIGÊNCIA ARTIFICIAL (qualquer uma; a primeira que funcionar é usada). Use chaves NOVAS."
ask ANTHROPIC_API_KEY "Chave da Claude (sk-ant-…)" "sk-ant-" s
ask GEMINI_API_KEY "Chave do Google Gemini (AIza…)" "AIza" s
ask OPENAI_API_KEY "Chave da OpenAI (sk-…)" "sk-" s
ask POLLINATIONS_API_KEY "Chave do Pollinations" "" s

secao "VÍDEO — grupo de pesquisa (console.agora.io → projeto → App ID e Primary Certificate)"
ask AGORA_APP_ID "Agora App ID"
ask AGORA_APP_CERTIFICATE "Agora App Certificate" "" s

secao "E-MAIL (Hostinger: smtp.hostinger.com, porta 465)"
ask SMTP_HOST "Servidor SMTP"
ask SMTP_PORT "Porta (465)"
ask SMTP_USER "Usuário/e-mail (ex.: contato@m3d.pro)"
ask SMTP_PASS "Senha do e-mail" "" s
ask MAIL_FROM "Remetente (ex.: CliniGraph <contato@m3d.pro>)"

secao "EQUIPE E LITERATURA"
ask ADMIN_EMAILS "Administradores (e-mails separados por vírgula)"
ask NCBI_API_KEY "Chave do NCBI/PubMed (opcional)"

chown root:root "$ENVF"; chmod 600 "$ENVF"
echo; echo "── Reiniciando o CliniGraph…"
systemctl restart clinigraph
PORTA=$(cur PORT)
for _ in $(seq 1 30); do curl -fsS "http://127.0.0.1:$PORTA/api/health" >/dev/null 2>&1 && break; sleep 2; done
H=$(curl -s "http://127.0.0.1:$PORTA/api/health" || true); echo "   $H"
echo "$H" | grep -q '"ai":true'    && echo "   ✓ IA configurada"    || echo "   · IA sem chave"
echo "$H" | grep -q '"video":true' && echo "   ✓ vídeo configurado" || echo "   · vídeo desligado"

secao "GITHUB (o deploy aplica o segredo CLINIGRAPH_ENV; sem esta cópia, ele desfaria o que você acabou de gravar)"
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  grep -E '^[A-Za-z_][A-Za-z0-9_]*=' "$ENVF" \
    | grep -vE '^(PORT|HOST|PUBLIC_URL|NODE_ENV|TRUST_PROXY|AUTH_MODE|STORAGE_DIR|JWT_SECRET|APP_DB_PASSWORD|DATABASE_URL|ADMIN_DATABASE_URL|ADMIN_DB_PASSWORD|POSTGRES_PASSWORD)=' \
    | gh secret set CLINIGRAPH_ENV -R LACibermedicina/clinigraph && echo "  ✓ Chaves copiadas para o segredo CLINIGRAPH_ENV (sem as senhas do banco)"
  read -r -s -p "  Senha para o backup externo cifrado (Enter pula; GUARDE-A: sem ela não dá para abrir): " BP </dev/tty; echo
  [ -z "$BP" ] || { printf '%s' "$BP" | gh secret set BACKUP_PASSWORD -R LACibermedicina/clinigraph && echo "  ✓ BACKUP_PASSWORD gravado no GitHub"; }
else
  echo "  GitHub CLI não está logado aqui. Se usar o segredo CLINIGRAPH_ENV, atualize-o com deploy/set-keys.sh na sua máquina."
fi
echo; echo "Pronto. Teste cada provedor: bash /opt/clinigraph/deploy/diagnostico.sh"
