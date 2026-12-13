// Analise do texto de um documento para preencher o caso. So extrai o que esta escrito: nada e inventado.
const DATA_OPS = ["event", "protocol", "draft"];
const EXTRACT_PROMPT = (text) => `Você recebe a transcrição (já desidentificada) de um documento de caso clínico. As datas foram convertidas em Dn (n dias após a data de referência D0 do documento). Extraia SOMENTE o que está escrito e responda SOMENTE JSON {"say":"resumo curto do que encontrou","ops":[...]} com ops: {"op":"event","o":dias (n de Dn),"kind":"consulta|exame|conduta|sintoma|marco","title":"","desc":"","measure":{"name":"","val":"","unit":""}} {"op":"protocol","name":"","issuer":"","version":"","source":"título do documento ou citação","steps":[{"o":dias desde o marco 0,"title":"","criteria":"","procedure":"","source":"trecho do documento","alts":[{"n":"","p":número só se o documento informar}]}]} {"op":"draft","text":"relato do caso em um parágrafo, sem identificar o paciente"}. Regras: crie evento apenas quando houver data (Dn) e descrição no texto; crie protocolo apenas se o documento descrever um protocolo ou diretriz com etapas e prazos explícitos, e cite a fonte; nunca invente eventos, valores, probabilidades, protocolos, prazos, doses nem referências; omita o que não houver; não dê diagnóstico. Texto: ${text}`;
function parseOps(text) {
  try {
    const t = String(text), j = JSON.parse(t.slice(t.indexOf("{"), t.lastIndexOf("}") + 1));
    return { say: String(j.say || "").slice(0, 400), ops: (Array.isArray(j.ops) ? j.ops : []).filter((o) => o && DATA_OPS.includes(o.op)).slice(0, 12) };
  } catch (e) { return { say: "", ops: [] }; }
}
module.exports = { EXTRACT_PROMPT, parseOps };
