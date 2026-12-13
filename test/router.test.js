const test = require("node:test"), assert = require("node:assert");
const { complete } = require("../server/ai-router");
const ok = (body) => ({ ok: true, json: async () => body });
test("failsafe: anthropic falha, gemini responde", async () => {
  const f = async (url) => {
    if (url.includes("anthropic")) return { ok: false, status: 529 };
    return ok({ candidates: [{ content: { parts: [{ text: "ok" }] } }] }); };
  const env = { ANTHROPIC_API_KEY: "x", GEMINI_API_KEY: "y", AI_PROVIDER_ORDER: "anthropic,gemini,openai" };
  const r = await complete("teste", { env, fetchImpl: f });
  assert.equal(r.provider, "gemini"); assert.equal(r.attempts[0].ok, false);
});
test("prompt chega desidentificado ao provedor", async () => {
  let body;
  const f = async (_u, o) => { body = o.body; return ok({ content: [{ type: "text", text: "ok" }] }); };
  await complete("CPF 123.456.789-09", { env: { ANTHROPIC_API_KEY: "x" }, fetchImpl: f });
  assert.ok(!body.includes("123.456.789-09")); assert.ok(body.includes("[CPF]"));
});
test("failsafe chega ao Pollinations e aceita GOOGLE_API_KEY", async () => {
  const urls = [];
  const f = async (url) => { urls.push(url); return url.includes("pollinations") ? ok({ choices: [{ message: { content: "ok" } }] }) : { ok: false, status: 500 }; };
  const env = { ANTHROPIC_API_KEY: "a", GOOGLE_API_KEY: "g", OPENAI_API_KEY: "o", POLLINATIONS_API_KEY: "p" };
  const r = await complete("x", { env, fetchImpl: f });
  assert.equal(r.provider, "pollinations"); assert.equal(urls.length, 4);
});
test("sem chaves: erro com tentativas", async () => {
  await assert.rejects(() => complete("x", { env: {}, fetchImpl: async () => {} }), (e) => e.attempts.length === 4);
});
test("aceita o .env do appet: AI_ORDER, claude e CLAUDE_MODEL", async () => {
  let body;
  const f = async (url, o) => { if (url.includes("anthropic")) { body = JSON.parse(o.body); return ok({ content: [{ type: "text", text: "ok" }] }); } return { ok: false, status: 500 }; };
  const env = { AI_ORDER: "claude,gemini", ANTHROPIC_API_KEY: "a", CLAUDE_MODEL: "claude-haiku-5-5" };
  const r = await complete("x", { env, fetchImpl: f });
  assert.equal(r.provider, "anthropic"); assert.equal(body.model, "claude-haiku-5-5");
});
test("Gemini tenta os modelos reserva de GEMINI_FALLBACK_MODELS", async () => {
  const models = [];
  const f = async (url) => { const m = url.match(/models\/([^:]+):/)[1]; models.push(m);
    return m === "gemini-reserva" ? ok({ candidates: [{ content: { parts: [{ text: "ok" }] } }] }) : { ok: false, status: 503 }; };
  const r = await complete("x", { env: { AI_ORDER: "gemini", GEMINI_API_KEY: "g", GEMINI_FALLBACK_MODELS: "gemini-reserva" }, fetchImpl: f });
  assert.equal(r.provider, "gemini"); assert.deepEqual(models, ["gemini-flash-latest", "gemini-reserva"]);
});
test("Pollinations anonimo so com AI_POLLINATIONS_ANON=true", async () => {
  const f = async () => ok({ choices: [{ message: { content: "ok" } }] });
  await assert.rejects(() => complete("x", { env: { AI_ORDER: "pollinations_free" }, fetchImpl: f }));
  const r = await complete("x", { env: { AI_ORDER: "pollinations_free", AI_POLLINATIONS_ANON: "true" }, fetchImpl: f });
  assert.equal(r.provider, "pollinations_free");
});
