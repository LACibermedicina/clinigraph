const test = require("node:test"), assert = require("node:assert"), fs = require("fs"), path = require("path");
const { sniff } = require("../server/files"), { DOCX, PPTX, officeKind, extractOffice } = require("../server/office"), { parseOps } = require("../server/extract");
const fx = (n) => fs.readFileSync(path.join(__dirname, "fixtures", n));
test("reconhece DOCX e PPTX pelo conteudo", () => {
  assert.equal(sniff(fx("amostra.docx")), DOCX); assert.equal(sniff(fx("amostra.pptx")), PPTX);
  assert.equal(officeKind(Buffer.from("PK\x03\x04 lixo")), null); assert.equal(sniff(Buffer.from([0xd0, 0xcf, 0x11, 0xe0, 1, 2])), "application/x-ole");
});
test("extrai texto de DOCX (paragrafos, tab, entidades) e de PPTX (slides em ordem)", () => {
  const d = extractOffice(fx("amostra.docx"), DOCX); assert.match(d, /início do tratamento A & avaliação/); assert.match(d, /CVF\t58%/);
  const p = extractOffice(fx("amostra.pptx"), PPTX); assert.ok(p.indexOf("Slide 1") < p.indexOf("Slide 2")); assert.match(p, /Progressão no ano 5/);
});
test("operacoes da IA: so as de dados, no maximo 12", () => {
  const r = parseOps('texto {"say":"ok","ops":[{"op":"window","name":"tl"},{"op":"event","o":1},{"op":"protocol","name":"x"},{"op":"step","year":1}]} fim');
  assert.deepEqual(r.ops.map((o) => o.op), ["event", "protocol"]); assert.deepEqual(parseOps("sem json").ops, []);
});
