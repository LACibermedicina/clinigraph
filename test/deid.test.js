const test = require("node:test"), assert = require("node:assert");
const { deidentify } = require("../server/deid");
test("remove CPF, e-mail, telefone, profissional e nome", () => {
  const r = deidentify("Paciente: Maria da Silva, CPF 123.456.789-09, tel (11) 91234-5678, maria@x.com, atendida por Dra. Ana Souza.");
  for (const s of ["Maria", "123.456.789-09", "91234", "maria@x.com", "Ana Souza"]) assert.ok(!r.text.includes(s), s);
  assert.match(r.text, /\[CPF\]/); assert.match(r.text, /\[PROFISSIONAL\]/);
});
test("datas viram dias relativos", () => {
  assert.equal(deidentify("Exame em 05/03/2025", { refDate: "2025-03-01" }).text, "Exame em D4");
  assert.equal(deidentify("Exame em 05/03/2025").text, "Exame em [DATA]");
});
test("nao apaga texto clinico comum", () => {
  assert.equal(deidentify("paciente com febre e tosse").text, "paciente com febre e tosse");
});
