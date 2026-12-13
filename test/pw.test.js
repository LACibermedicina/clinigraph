const test = require("node:test"), assert = require("node:assert");
const pw = require("../server/pw");
test("hash e verificacao de senha", async () => {
  const h = await pw.hash("SenhaForte#1");
  assert.ok(await pw.verify("SenhaForte#1", h)); assert.ok(!(await pw.verify("errada", h)));
  assert.ok(!(await pw.verify("x", null))); assert.ok(!(await pw.verify("x", "lixo")));
});
