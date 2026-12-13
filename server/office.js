// Extracao local de texto de DOCX e PPTX (sem enviar nada a terceiros) e conversao opcional de DOC/PPT antigos via LibreOffice.
const zlib = require("zlib"), fs = require("fs"), os = require("os"), path = require("path"), { execFile } = require("child_process");
const DOCX = "application/vnd.openxmlformats-officedocument.wordprocessingml.document", PPTX = "application/vnd.openxmlformats-officedocument.presentationml.presentation";
function zipEntries(buf) {
  try {
    let e = buf.length - 22; while (e >= 0 && buf.readUInt32LE(e) !== 0x06054b50) e--; if (e < 0) return null;
    const n = buf.readUInt16LE(e + 10), out = []; let p = buf.readUInt32LE(e + 16);
    for (let i = 0; i < n && i < 5000 && p + 46 <= buf.length; i++) {
      if (buf.readUInt32LE(p) !== 0x02014b50) break;
      const nl = buf.readUInt16LE(p + 28), xl = buf.readUInt16LE(p + 30), cl = buf.readUInt16LE(p + 32);
      out.push({ name: buf.toString("utf8", p + 46, p + 46 + nl), meth: buf.readUInt16LE(p + 10), csz: buf.readUInt32LE(p + 20), off: buf.readUInt32LE(p + 42) }); p += 46 + nl + xl + cl;
    }
    return out;
  } catch (e) { return null; }
}
function readEntry(buf, en) { // limite de 8 MB descomprimidos contra zip bomb
  const st = en.off + 30 + buf.readUInt16LE(en.off + 26) + buf.readUInt16LE(en.off + 28), data = buf.subarray(st, st + en.csz);
  return en.meth === 0 ? data : zlib.inflateRawSync(data, { maxOutputLength: 8e6 });
}
function officeKind(buf) {
  if (!(buf[0] === 0x50 && buf[1] === 0x4b)) return null;
  const es = zipEntries(buf); if (!es) return null; const names = new Set(es.map((x) => x.name));
  return names.has("word/document.xml") ? DOCX : names.has("ppt/presentation.xml") ? PPTX : null;
}
const ent = (s) => s.replace(/&(amp|lt|gt|quot|apos|#\d+);/g, (m, k) => ({ amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" }[k] || String.fromCharCode(+k.slice(1))));
const tx = (x) => ent(x.replace(/<\/(w:p|a:p)>/g, "\n").replace(/<w:tab\/>/g, "\t").replace(/<w:br\/>/g, "\n").replace(/<[^>]+>/g, "")).replace(/\n{3,}/g, "\n\n").trim();
function extractOffice(buf, mime) {
  const es = zipEntries(buf) || [];
  if (mime === DOCX) { const e = es.find((x) => x.name === "word/document.xml"); return e ? tx(readEntry(buf, e).toString("utf8")) : ""; }
  const sl = es.filter((x) => /^ppt\/slides\/slide\d+\.xml$/.test(x.name)).sort((a, b) => +a.name.match(/\d+/) - +b.name.match(/\d+/)).slice(0, 200);
  return sl.map((x) => "— Slide " + x.name.match(/\d+/)[0] + " —\n" + tx(readEntry(buf, x).toString("utf8"))).join("\n\n");
}
async function legacyToOffice(buf, name, env = process.env) { // exige SOFFICE_BIN; nao testado sem LibreOffice instalado
  if (!env.SOFFICE_BIN) return null;
  const ext = (name.split(".").pop() || "").toLowerCase(), target = ext === "doc" ? "docx" : ext === "ppt" ? "pptx" : null; if (!target) return null;
  const dir = await fs.promises.mkdtemp(path.join(os.tmpdir(), "cg-"));
  try {
    const inp = path.join(dir, "in." + ext); await fs.promises.writeFile(inp, buf);
    await new Promise((ok, no) => execFile(env.SOFFICE_BIN, ["--headless", "--norestore", "--convert-to", target, "--outdir", dir, inp], { timeout: 60000 }, (e) => (e ? no(e) : ok())));
    return await fs.promises.readFile(path.join(dir, "in." + target));
  } finally { await fs.promises.rm(dir, { recursive: true, force: true }); }
}
module.exports = { DOCX, PPTX, officeKind, extractOffice, legacyToOffice };
