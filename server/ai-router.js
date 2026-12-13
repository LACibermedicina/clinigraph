// Roteador de IA com failsafe. Chaves lidas apenas do ambiente do servidor.
const { deidentify } = require("./deid");
const SYSTEM = "Voce e um assistente de apoio a decisao clinica para pesquisa. Nao faz diagnostico. " +
  "Toda hipotese deve trazer nivel de evidencia, fontes verificaveis e aviso de revisao por profissional de saude. " +
  "Nunca tente reidentificar pessoas. Responda em portugues.";

// Le o ambiente aceitando tambem os nomes usados nos outros apps m3d.pro (appet):
// AI_ORDER (no lugar de AI_PROVIDER_ORDER), "claude" (no lugar de "anthropic"), CLAUDE_MODEL e GOOGLE_API_KEY.
const ALIAS = { claude: "anthropic", google: "gemini" };
const DEFAULT_ORDER = "anthropic,gemini,openai,pollinations";
function normEnv(raw) {
  const env = { ...raw };
  if (!env.GEMINI_API_KEY && env.GOOGLE_API_KEY) env.GEMINI_API_KEY = env.GOOGLE_API_KEY;
  if (!env.ANTHROPIC_MODEL && env.CLAUDE_MODEL) env.ANTHROPIC_MODEL = env.CLAUDE_MODEL;
  return env;
}
function orderOf(env, table, fallback = DEFAULT_ORDER) {
  const list = (env.AI_PROVIDER_ORDER || env.AI_ORDER || fallback).split(",").map((s) => ALIAS[s.trim()] || s.trim());
  return [...new Set(list)].filter((n) => table[n]);
}
async function chatCompat(f, url, key, model, prompt, signal) {
  const headers = { "content-type": "application/json" };
  if (key) headers.authorization = "Bearer " + key;
  const r = await f(url, { method: "POST", signal, headers,
    body: JSON.stringify({ model, messages: [{ role: "system", content: SYSTEM }, { role: "user", content: prompt }] }) });
  if (!r.ok) throw new Error("HTTP " + r.status);
  const d = await r.json();
  return d.choices[0].message.content;
}
// Pollinations usa a URL completa (…/openai); os demais recebem /chat/completions no fim da base.
const compatUrl = (base, full = false) => (/\/chat\/completions$/.test(base) || (full && /\/openai$/.test(base)) ? base : base.replace(/\/$/, "") + "/chat/completions");

const providers = {
  anthropic: {
    ready: (env) => !!env.ANTHROPIC_API_KEY,
    async call(env, f, prompt, signal) {
      const r = await f("https://api.anthropic.com/v1/messages", {
        method: "POST", signal,
        headers: { "x-api-key": env.ANTHROPIC_API_KEY, "anthropic-version": "2023-06-01", "content-type": "application/json" },
        body: JSON.stringify({ model: env.ANTHROPIC_MODEL || "claude-sonnet-5-5", max_tokens: 1500, system: SYSTEM, messages: [{ role: "user", content: prompt }] }),
      });
      if (!r.ok) throw new Error("HTTP " + r.status);
      const d = await r.json();
      return d.content.filter((b) => b.type === "text").map((b) => b.text).join("\n");
    },
  },
  gemini: {
    ready: (env) => !!env.GEMINI_API_KEY,
    // Tenta GEMINI_MODEL e depois os modelos reserva de GEMINI_FALLBACK_MODELS (separados por virgula).
    async call(env, f, prompt, signal) {
      const models = [env.GEMINI_MODEL || "gemini-flash-latest", ...String(env.GEMINI_FALLBACK_MODELS || "").split(",").map((x) => x.trim()).filter(Boolean)];
      let last;
      for (const m of models) {
        try {
          const r = await f(`https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent`, {
            method: "POST", signal,
            headers: { "x-goog-api-key": env.GEMINI_API_KEY, "content-type": "application/json" },
            body: JSON.stringify({ systemInstruction: { parts: [{ text: SYSTEM }] }, contents: [{ parts: [{ text: prompt }] }] }),
          });
          if (!r.ok) throw new Error("HTTP " + r.status);
          const d = await r.json();
          return d.candidates[0].content.parts.map((p) => p.text).join("\n");
        } catch (e) { last = e; if (signal.aborted) break; }
      }
      throw last;
    },
  },
  openai: {
    ready: (env) => !!env.OPENAI_API_KEY,
    call: (env, f, prompt, signal) => chatCompat(f, compatUrl(env.OPENAI_BASE_URL || "https://api.openai.com/v1"), env.OPENAI_API_KEY, env.OPENAI_MODEL || "gpt-4o-mini", prompt, signal),
  },
  openai_alt: { // segundo provedor compativel com OpenAI (opcional, mesmo formato do appet)
    ready: (env) => !!(env.OPENAI_ALT_API_KEY && env.OPENAI_ALT_BASE_URL),
    call: (env, f, prompt, signal) => chatCompat(f, compatUrl(env.OPENAI_ALT_BASE_URL), env.OPENAI_ALT_API_KEY, env.OPENAI_ALT_MODEL || "gpt-4o-mini", prompt, signal),
  },
  pollinations: {
    // Endpoint compativel com OpenAI; confirme a URL vigente na documentacao do Pollinations.
    ready: (env) => !!env.POLLINATIONS_API_KEY,
    call: (env, f, prompt, signal) => chatCompat(f, compatUrl(env.POLLINATIONS_BASE_URL || "https://text.pollinations.ai/openai", true), env.POLLINATIONS_API_KEY, env.POLLINATIONS_MODEL || "openai", prompt, signal),
  },
  pollinations_free: {
    // Anonimo, sem contrato: so com AI_POLLINATIONS_ANON=true (no appet e ligado por padrao; aqui, por serem dados clinicos, nao).
    ready: (env) => env.AI_POLLINATIONS_ANON === "true",
    call: (env, f, prompt, signal) => chatCompat(f, compatUrl(env.POLLINATIONS_BASE_URL || "https://text.pollinations.ai/openai", true), null, env.POLLINATIONS_MODEL || "openai", prompt, signal),
  },
};

function configured(rawEnv = process.env) {
  const env = normEnv(rawEnv);
  return orderOf(env, providers).filter((n) => providers[n].ready(env));
}

async function complete(prompt, { env: rawEnv = process.env, fetchImpl = fetch } = {}) {
  const env = normEnv(rawEnv);
  const safe = deidentify(prompt).text; // nada identificavel sai do servidor
  const attempts = [];
  for (const name of orderOf(env, providers)) {
    const p = providers[name];
    if (!p.ready(env)) { attempts.push({ provider: name, ok: false, error: "sem chave" }); continue; }
    const ac = new AbortController();
    const timer = setTimeout(() => ac.abort(), Number(env.AI_TIMEOUT_MS) || 20000);
    try {
      const text = await p.call(env, fetchImpl, safe, ac.signal);
      attempts.push({ provider: name, ok: true });
      return { provider: name, text, attempts };
    } catch (e) {
      attempts.push({ provider: name, ok: false, error: e.name === "AbortError" ? "timeout" : e.message });
    } finally { clearTimeout(timer); }
  }
  const err = new Error("Todos os provedores de IA falharam");
  err.attempts = attempts;
  throw err;
}

// ---- Transcricao (OCR) de PDF e imagem. Envia o ARQUIVO ORIGINAL ao provedor: so use com DPA e base legal (ALLOW_AI_FILE_TRANSCRIPTION). ----
const TR = "Transcreva fielmente todo o texto visivel do documento, em portugues quando houver. Nao resuma nem interprete. Em exames, preserve valores e unidades.";
const trProviders = {
  anthropic: { key: "ANTHROPIC_API_KEY", async call(env, f, b64, mime, signal) {
    const blk = mime === "application/pdf" ? { type: "document", source: { type: "base64", media_type: mime, data: b64 } } : { type: "image", source: { type: "base64", media_type: mime, data: b64 } };
    const r = await f("https://api.anthropic.com/v1/messages", { method: "POST", signal,
      headers: { "x-api-key": env.ANTHROPIC_API_KEY, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({ model: env.ANTHROPIC_MODEL || "claude-sonnet-5-5", max_tokens: 4000, messages: [{ role: "user", content: [blk, { type: "text", text: TR }] }] }) });
    if (!r.ok) throw new Error("HTTP " + r.status);
    return (await r.json()).content.filter((b) => b.type === "text").map((b) => b.text).join("\n"); } },
  gemini: { key: "GEMINI_API_KEY", async call(env, f, b64, mime, signal) {
    const r = await f(`https://generativelanguage.googleapis.com/v1beta/models/${env.GEMINI_MODEL || "gemini-flash-latest"}:generateContent`, { method: "POST", signal,
      headers: { "x-goog-api-key": env.GEMINI_API_KEY, "content-type": "application/json" },
      body: JSON.stringify({ contents: [{ parts: [{ inlineData: { mimeType: mime, data: b64 } }, { text: TR }] }] }) });
    if (!r.ok) throw new Error("HTTP " + r.status);
    return (await r.json()).candidates[0].content.parts.map((p) => p.text).join("\n"); } },
  openai: { key: "OPENAI_API_KEY", async call(env, f, b64, mime, signal) {
    if (mime === "application/pdf") throw new Error("PDF nao suportado neste provedor");
    const r = await f((env.OPENAI_BASE_URL || "https://api.openai.com/v1") + "/chat/completions", { method: "POST", signal,
      headers: { authorization: "Bearer " + env.OPENAI_API_KEY, "content-type": "application/json" },
      body: JSON.stringify({ model: env.OPENAI_MODEL || "gpt-4o-mini", messages: [{ role: "user", content: [{ type: "text", text: TR }, { type: "image_url", image_url: { url: `data:${mime};base64,${b64}` } }] }] }) });
    if (!r.ok) throw new Error("HTTP " + r.status);
    return (await r.json()).choices[0].message.content; } },
};
async function transcribe(buf, mime, { env: rawEnv = process.env, fetchImpl = fetch } = {}) {
  const env = normEnv(rawEnv);
  const b64 = Buffer.from(buf).toString("base64"), attempts = [];
  for (const name of orderOf(env, trProviders, "anthropic,gemini,openai")) {
    const p = trProviders[name]; if (!env[p.key]) { attempts.push({ provider: name, ok: false, error: "sem chave" }); continue; }
    const ac = new AbortController(), t = setTimeout(() => ac.abort(), Number(env.AI_TIMEOUT_MS) || 60000);
    try { const text = await p.call(env, fetchImpl, b64, mime, ac.signal); return { provider: name, text, attempts }; }
    catch (e) { attempts.push({ provider: name, ok: false, error: e.name === "AbortError" ? "timeout" : e.message }); } finally { clearTimeout(t); }
  }
  const err = new Error("Transcricao indisponivel"); err.attempts = attempts; throw err;
}
module.exports = { complete, transcribe, configured };
