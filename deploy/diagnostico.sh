#!/usr/bin/env bash
# Testa de verdade cada provedor de IA configurado (rodar NA VPS, como root):  bash /opt/clinigraph/deploy/diagnostico.sh
# Lê /etc/clinigraph/clinigraph.env sem executá-lo e envia só a frase de teste "Responda só: ok".
set -uo pipefail
ENVF=/etc/clinigraph/clinigraph.env APP=/opt/clinigraph
NODE=/opt/clinigraph-node/bin/node; [ -x "$NODE" ] || NODE=$(command -v node)
cd "$APP" || exit 1
echo "── IA (cada provedor separadamente)"
for p in anthropic gemini openai openai_alt pollinations pollinations_free; do
  r=$(ENVF="$ENVF" P="$p" timeout 60 "$NODE" -e '
    const fs = require("fs"), env = {};
    for (const l of fs.readFileSync(process.env.ENVF, "utf8").split("\n")) { const m = l.match(/^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/); if (m) env[m[1]] = m[2]; }
    delete env.AI_ORDER; env.AI_PROVIDER_ORDER = process.env.P; env.AI_TIMEOUT_MS = "25000";
    require("./server/ai-router").complete("Responda só: ok", { env })
      .then((x) => console.log("✓ responde: " + x.text.trim().slice(0, 40)))
      .catch((e) => console.log((e.attempts || []).map((a) => a.error).join(" | ") === "sem chave" ? "· não configurado" : "✗ " + (e.attempts || [e.message]).map((a) => a.error || a).join(" | ").slice(0, 200)));' 2>&1 | tail -1)
  printf '  %-18s %s\n' "$p" "$r"
done
echo "── Vídeo (Agora)"
grep -qE '^AGORA_APP_ID=.+' "$ENVF" && grep -qE '^AGORA_APP_CERTIFICATE=.+' "$ENVF" && echo "  ✓ chaves presentes" || echo "  · não configurado"
echo "── Serviço"
PORTA=$(grep -E '^PORT=' "$ENVF" | cut -d= -f2)
curl -fsS "http://127.0.0.1:$PORTA/api/ready" >/dev/null && echo "  ✓ API e banco respondem (porta $PORTA)" || echo "  ✗ API não responde: journalctl -u clinigraph -n 50"
