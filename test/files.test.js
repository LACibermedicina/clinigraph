const test = require("node:test"), assert = require("node:assert");
const { sniff, cleanName } = require("../server/files"), { transcribe } = require("../server/ai-router");
test("tipo pelo conteudo e nome seguro", () => {
  assert.equal(sniff(Buffer.from("%PDF-1.7")), "application/pdf");
  assert.equal(sniff(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0, 0])), "image/png");
  assert.equal(sniff(Buffer.from("MZ\u0090 executavel")), null);
  assert.ok(!cleanName("../../etc/passwd").includes("/")); assert.ok(!cleanName('a"<b>.pdf').match(/[<>"]/));
});
test("transcricao: failsafe e bloco correto para PDF", async () => {
  let body; const f = async (u, o) => u.includes("anthropic") ? { ok: false, status: 500 } : (body = o.body, { ok: true, json: async () => ({ candidates: [{ content: { parts: [{ text: "texto" }] } }] }) });
  const r = await transcribe(Buffer.from("%PDF-1"), "application/pdf", { env: { ANTHROPIC_API_KEY: "a", GEMINI_API_KEY: "g" }, fetchImpl: f });
  assert.equal(r.provider, "gemini"); assert.ok(body.includes("inlineData"));
});
