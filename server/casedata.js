// Dados do caso: so o que vem de entradas do usuario (eventos com data e descricao) e de protocolo com fonte.
// Nada e inventado aqui: validamos formato, limitamos tamanhos e desidentificamos textos (datas em texto viram Dn).
const { deidentify } = require("./deid");
const KINDS = ["consulta", "exame", "conduta", "sintoma", "marco"];
const okIso = (s) => /^\d{4}-\d{2}-\d{2}$/.test(String(s)) && !Number.isNaN(Date.parse(s + "T00:00:00Z")) && new Date(s + "T00:00:00Z").toISOString().slice(0, 10) === s;
const id = (x) => String(x || "").replace(/\W/g, "").slice(0, 20) || Math.random().toString(36).slice(2, 9);
function cleanData(d) {
  d = d || {};
  const src = (Array.isArray(d.events) ? d.events : []).slice(0, 500).filter((e) => e && okIso(e.d) && String(e.t || "").trim());
  const ref = src.length ? src.map((e) => e.d).sort()[0] : null;
  const t = (x, n) => deidentify(String(x == null ? "" : x), ref ? { refDate: ref } : {}).text.slice(0, n);
  const events = src.map((e) => ({ id: id(e.id), d: e.d, k: KINDS.includes(e.k) ? e.k : "marco", t: t(e.t, 80), x: t(e.x, 400),
    m: e.m && e.m.name ? { name: t(e.m.name, 40), val: t(e.m.val, 30), unit: t(e.m.unit, 12) } : null, src: t(e.src, 60), ps: e.ps ? id(e.ps) : undefined }));
  let protocol = null; const p = d.protocol;
  if (p && Array.isArray(p.steps) && String(p.name || "").trim() && String(p.src || "").trim()) {
    const steps = p.steps.slice(0, 50).map((s) => ({ id: id(s.id), o: Math.max(0, Math.min(36500, Math.round(+s.o) || 0)), t: t(s.t, 80), c: t(s.c, 300), p: t(s.p, 300), src: t(s.src, 300),
      alts: (Array.isArray(s.alts) ? s.alts : []).slice(0, 6).map((a) => ({ n: t(a.n, 40), p: a.p == null || a.p === "" ? null : Math.max(0, Math.min(100, Math.round(+a.p) || 0)) })) })).filter((s) => s.t);
    if (steps.length) protocol = { name: t(p.name, 80), issuer: t(p.issuer, 80), version: t(p.version, 40), src: t(p.src, 200), t0: okIso(p.t0) ? p.t0 : null, steps };
  }
  return { events, protocol, draft: t(d.draft, 20000) };
}
// Texto do caso para a IA: tudo em dias relativos (D0 = primeiro evento), sem datas absolutas.
function describeCase(data) {
  if (!data || !Array.isArray(data.events)) return "Caso sem dados registrados.";
  const ev = [...data.events].sort((a, b) => (a.d < b.d ? -1 : a.d > b.d ? 1 : 0)), base = ev.length ? Date.parse(ev[0].d + "T00:00:00Z") : 0;
  const n = (e) => "D" + Math.round((Date.parse(e.d + "T00:00:00Z") - base) / 864e5);
  const lines = ev.map((e) => `${n(e)} [${e.k}] ${e.t}: ${e.x || ""}${e.m ? " (" + e.m.name + " " + e.m.val + " " + (e.m.unit || "") + ")" : ""}`);
  const p = data.protocol ? [`Protocolo: ${data.protocol.name} (fonte: ${data.protocol.src})`, ...data.protocol.steps.map((s) => `+${s.o}d ${s.t}: ${s.c || ""} ${s.p || ""}`)] : ["Sem protocolo associado."];
  return [...(lines.length ? lines : ["Sem eventos registrados."]), ...p].join("\n");
}
module.exports = { cleanData, describeCase };
