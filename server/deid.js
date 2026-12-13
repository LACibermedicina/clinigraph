// Remocao de identificadores (defesa em profundidade). NAO substitui revisao humana nem NER clinico.
const NAME = "[A-ZÀ-Ú][\\p{L}'-]+(?:\\s+(?:d[aeo]s?\\s+)?[A-ZÀ-Ú][\\p{L}'-]+){0,3}";
const RULES = [
  ["cns", /\b\d{15}\b/g, "[CNS]"],
  ["cpf", /\b\d{3}\.?\d{3}\.?\d{3}-?\d{2}\b/g, "[CPF]"],
  ["cnpj", /\b\d{2}\.?\d{3}\.?\d{3}\/?\d{4}-?\d{2}\b/g, "[CNPJ]"],
  ["email", /[\w.+-]+@[\w-]+\.[\w.-]+/g, "[EMAIL]"],
  ["telefone", /(?:\+?55\s?)?\(?\b\d{2}\)?\s?9?\d{4}[-\s]?\d{4}\b/g, "[TELEFONE]"],
  ["cep", /\b\d{5}-\d{3}\b/g, "[CEP]"],
  ["profissional", new RegExp("\\b(?:Dr|Dra|Sr|Sra|Prof|Profa)\\.?\\s+" + NAME, "gu"), "[PROFISSIONAL]"],
  ["nome", new RegExp("\\b(?:[Pp]aciente|[Nn]ome)\\s*:\\s*" + NAME, "gu"), "[NOME]"],
];
const DATE = /\b(\d{4}-\d{2}-\d{2}|\d{2}[\/-]\d{2}[\/-]\d{4})\b/g;
function parseDate(s) {
  let m;
  if ((m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/))) return Date.UTC(+m[1], m[2] - 1, +m[3]);
  if ((m = s.match(/^(\d{2})[\/-](\d{2})[\/-](\d{4})$/))) return Date.UTC(+m[3], m[2] - 1, +m[1]);
  return NaN;
}
function deidentify(text, { refDate } = {}) {
  const redactions = {};
  const ref = refDate ? parseDate(refDate) : NaN;
  let out = String(text ?? "").replace(DATE, (d) => {
    redactions.data = (redactions.data || 0) + 1;
    const t = parseDate(d);
    return Number.isNaN(ref) || Number.isNaN(t) ? "[DATA]" : "D" + Math.round((t - ref) / 864e5);
  });
  for (const [k, re, rep] of RULES) {
    out = out.replace(re, () => { redactions[k] = (redactions[k] || 0) + 1; return rep; });
  }
  return { text: out, redactions };
}
function earliestDate(text) {
  let best = null;
  for (const m of String(text || "").matchAll(DATE)) {
    const t = parseDate(m[1]); if (Number.isNaN(t)) continue;
    const src = /^\d{4}/.test(m[1]) ? m[1] : m[1].replace(/^(\d{2})[\/-](\d{2})[\/-](\d{4})$/, "$3-$2-$1");
    if (new Date(t).toISOString().slice(0, 10) === src && (best === null || t < best)) best = t;
  }
  return best === null ? null : new Date(best).toISOString().slice(0, 10);
}
module.exports = { deidentify, earliestDate };
