// Validacao de arquivos do drive do caso: tipo pelo conteudo (nao pela extensao) e nome seguro.
const { officeKind } = require("./office");
const sniff = (b) => {
  const h = (i, j) => b.slice(i, j).toString("latin1");
  if (h(0, 4) === "%PDF") return "application/pdf";
  if (b[0] === 0x89 && h(1, 4) === "PNG") return "image/png";
  if (b[0] === 0xff && b[1] === 0xd8) return "image/jpeg";
  if (h(0, 4) === "RIFF" && h(8, 12) === "WEBP") return "image/webp";
  if (b[0] === 0xd0 && b[1] === 0xcf && b[2] === 0x11 && b[3] === 0xe0) return "application/x-ole";
  return officeKind(b);
};
const cleanName = (n) => String(n || "arquivo").replace(/[\\/\u0000-\u001f"<>|:*?]/g, "_").slice(0, 120) || "arquivo";
module.exports = { sniff, cleanName };
