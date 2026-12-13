const test = require("node:test"), assert = require("node:assert");
const { cleanData, describeCase } = require("../server/casedata"), { earliestDate, deidentify } = require("../server/deid");
const ev = (d, t, extra) => Object.assign({ id: "a" + t, d, k: "exame", t, x: "desc" }, extra);
test("caso em branco e valido; formato antigo (etapas ilustrativas) nao passa", () => {
  assert.deepEqual(cleanData({}), { events: [], protocol: null, draft: "" });
  assert.deepEqual(cleanData({ steps: [{ t: "x" }], routes: {}, exams: [] }).events, []);
});
test("eventos exigem data valida e titulo; tipos e tamanhos sao limitados", () => {
  const d = cleanData({ events: [ev("2024-03-10", "CVF", { m: { name: "CVF", val: "58", unit: "%" } }), ev("2024-02-30", "data invalida"), ev("2024-04-01", ""), ev("2024-05-01", "x", { k: "outro" })] });
  assert.equal(d.events.length, 2); assert.equal(d.events[1].k, "marco"); assert.equal(d.events[0].m.val, "58");
});
test("datas em texto viram Dn relativo ao primeiro evento e identificadores somem", () => {
  const d = cleanData({ events: [ev("2024-03-01", "Consulta", { x: "Paciente: Maria Souza, retorno em 11/03/2024" })] });
  assert.ok(!d.events[0].x.includes("Maria") && !d.events[0].x.includes("2024")); assert.match(d.events[0].x, /D10/);
});
test("protocolo so existe com nome, fonte e etapas; probabilidade so se informada", () => {
  const base = { events: [], draft: "" };
  assert.equal(cleanData({ ...base, protocol: { name: "P", src: "", steps: [{ t: "a", o: 0 }] } }).protocol, null);
  assert.equal(cleanData({ ...base, protocol: { name: "P", src: "Diretriz X 2024", steps: [] } }).protocol, null);
  const p = cleanData({ ...base, protocol: { name: "P", src: "Diretriz X 2024", steps: [{ t: "Reavaliação", o: 90, alts: [{ n: "A" }, { n: "B", p: 40 }] }] } }).protocol;
  assert.equal(p.steps[0].alts[0].p, null); assert.equal(p.steps[0].alts[1].p, 40); assert.equal(p.steps[0].o, 90);
});
test("descricao para a IA usa dias relativos, sem datas absolutas", () => {
  const t = describeCase(cleanData({ events: [ev("2024-03-01", "A"), ev("2024-03-11", "B")] }));
  assert.match(t, /D0 \[exame\] A/); assert.match(t, /D10 \[exame\] B/); assert.ok(!t.includes("2024"));
});
test("data mais antiga de um texto", () => {
  assert.equal(earliestDate("visita 15/03/2024 e depois 2024-01-20; 31/02/2024 invalida"), "2024-01-20"); assert.equal(earliestDate("sem datas"), null);
  assert.equal(deidentify("exame em 25/03/2024", { refDate: "2024-03-15" }).text, "exame em D10");
});
