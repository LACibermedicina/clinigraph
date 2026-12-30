const path = require("path");
const express = require("express");
const helmet = require("helmet");
const rateLimit = require("express-rate-limit");
const { jwtVerify, SignJWT } = require("jose");
const pw = require("./pw");
const fs = require("fs");
const crypto = require("crypto");
const { sniff, cleanName } = require("./files");
const { cleanData, describeCase } = require("./casedata");
const { DOCX, PPTX, officeKind, extractOffice, legacyToOffice } = require("./office");
const { EXTRACT_PROMPT, parseOps } = require("./extract");
const { RtcTokenBuilder, RtcRole } = require("agora-token");
const { pool, withUser, audit } = require("./db");
const { deidentify, earliestDate } = require("./deid");
const ai = require("./ai-router");
const oauth = require("./oauth");

const app = express();
if (process.env.TRUST_PROXY) app.set("trust proxy", Number(process.env.TRUST_PROXY) || 1); // atras do nginx
app.use(helmet({ contentSecurityPolicy: { directives: {
  defaultSrc: ["'self'"], scriptSrc: ["'self'", "'unsafe-inline'", "https://cdnjs.cloudflare.com"],
  styleSrc: ["'self'", "'unsafe-inline'", "https://fonts.googleapis.com"], fontSrc: ["https://fonts.gstatic.com"],
  imgSrc: ["'self'", "data:"], connectSrc: ["'self'"] } } }));
app.use(express.json({ limit: "1mb" }));
app.use("/api", rateLimit({ windowMs: 60_000, limit: 120 }));
app.get("/", (_, res) => res.redirect("/macos.html"));
app.use(express.static(path.join(__dirname, "../web")));

const wrap = (fn) => (req, res) => fn(req, res).catch((e) => {
  console.error(e.message);
  res.status(e.status || 500).json({ error: e.status ? e.message : "Erro interno", attempts: e.attempts });
});
const key = new TextEncoder().encode(process.env.JWT_SECRET || "");
async function auth(req, res, next) {
  try {
    const t = (req.headers.authorization || "").replace(/^Bearer /, "");
    const { payload } = await jwtVerify(t, key);
    // primeiro acesso: com a senha padrão, só a troca de senha fica liberada
    if (payload.pwc && req.path !== "/api/auth/password") return res.status(403).json({ error: "Defina uma nova senha antes de continuar", must_change: true });
    req.uid = payload.sub; next();
  } catch { res.status(401).json({ error: "Nao autenticado" }); }
}
const SENHA_INICIAL = process.env.ROOT_SENHA_INICIAL || "arcano";
const emitir = (uid, pwc) => new SignJWT({ role: "authenticated", ...(pwc ? { pwc: true } : {}) }).setProtectedHeader({ alg: "HS256" }).setSubject(uid).setIssuedAt().setExpirationTime(pwc ? "30m" : "8h").sign(key);
const bad = (m) => Object.assign(new Error(m), { status: 400 });

// Sem segredos: so diz se ha IA e video configurados (mesmo formato de diagnostico do appet).
app.get("/api/health", (_, res) => res.json({ ok: true, ai: ai.configured().length > 0, video: !!(process.env.AGORA_APP_ID && process.env.AGORA_APP_CERTIFICATE) }));
app.get("/api/ready", wrap(async (_, res) => { await pool.query("select 1"); res.json({ ok: true }); }));

// Cria caso: codigo automatico (CASO-000123), resumo desidentificado, base legal obrigatoria.
app.post("/api/cases", auth, wrap(async (req, res) => {
  const { group_id, legal_basis, ethics_approval, summary = "" } = req.body;
  if (!group_id || !legal_basis) throw bad("group_id e legal_basis sao obrigatorios");
  const r = await withUser(req.uid, async (c) => {
    const q = await c.query(
      "insert into cases(group_id,legal_basis,ethics_approval,summary_anon,created_by) values($1,$2,$3,$4,$5) returning id,code",
      [group_id, legal_basis, ethics_approval || null, deidentify(summary).text, req.uid]);
    await audit(c, req.uid, "create", "cases", q.rows[0].id);
    return q.rows[0];
  });
  res.status(201).json(r);
}));

app.get("/api/cases/:id", auth, wrap(async (req, res) => {
  const r = await withUser(req.uid, async (c) => {
    const k = (await c.query("select id,code,summary_anon,avatar from cases where id=$1", [req.params.id])).rows[0];
    if (!k) throw Object.assign(new Error("Caso nao encontrado"), { status: 404 });
    const q = (t, o) => c.query(`select * from ${t} where case_id=$1 order by ${o}`, [req.params.id]).then((x) => x.rows);
    await audit(c, req.uid, "read", "cases", k.id);
    return { ...k, events: await q("timeline_events", "day_offset"), nodes: await q("graph_nodes", "day_offset"), edges: await q("graph_edges", "id") };
  });
  res.json(r);
}));

// Evento da linha do tempo: datas viram dias relativos (D0 = ref_date) e identificadores sao removidos.
app.post("/api/cases/:id/events", auth, wrap(async (req, res) => {
  const { day_offset, kind, title = "", text = "", ref_date } = req.body;
  if (!Number.isInteger(day_offset) || !kind) throw bad("day_offset (inteiro) e kind sao obrigatorios");
  const d = deidentify(text, { refDate: ref_date });
  const r = await withUser(req.uid, async (c) => {
    const q = await c.query(
      "insert into timeline_events(case_id,day_offset,kind,title,payload) values($1,$2,$3,$4,$5) returning id",
      [req.params.id, day_offset, kind, deidentify(title, { refDate: ref_date }).text, { text: d.text }]);
    await audit(c, req.uid, "create", "timeline_events", q.rows[0].id);
    return q.rows[0];
  });
  res.status(201).json({ ...r, redactions: d.redactions });
}));

// Analise preditiva: contexto anonimizado do caso + pergunta -> roteador de IA com failsafe.
app.post("/api/cases/:id/analyze", auth, wrap(async (req, res) => {
  const { prompt } = req.body;
  if (!prompt) throw bad("prompt obrigatorio");
  const ctx = await withUser(req.uid, async (c) => {
    const k = (await c.query("select code, data from cases where id=$1", [req.params.id])).rows[0];
    if (!k) throw Object.assign(new Error("Caso nao encontrado"), { status: 404 });
    await audit(c, req.uid, "ai_analyze", "cases", req.params.id);
    return `Caso ${k.code}\n` + describeCase(k.data);
  });
  const out = await ai.complete(`${ctx}\n\nPergunta do pesquisador: ${prompt}`);
  res.json({ provider: out.provider, text: out.text, disclaimer: "Apoio a decisao, nao e diagnostico. Revisao profissional obrigatoria." });
}));

// Busca de literatura (APIs oficiais): PubMed e ClinicalTrials.gov.
app.get("/api/literature", auth, wrap(async (req, res) => {
  const q = String(req.query.q || "").trim();
  if (!q) throw bad("q obrigatorio");
  const nk = process.env.NCBI_API_KEY ? "&api_key=" + process.env.NCBI_API_KEY : "";
  const E = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/";
  const ids = (await (await fetch(`${E}esearch.fcgi?db=pubmed&retmode=json&retmax=15&term=${encodeURIComponent(q)}${nk}`)).json()).esearchresult.idlist;
  const sum = ids.length ? (await (await fetch(`${E}esummary.fcgi?db=pubmed&retmode=json&id=${ids.join(",")}${nk}`)).json()).result : {};
  const pubmed = ids.map((i) => ({ pmid: i, title: sum[i]?.title, journal: sum[i]?.source, year: sum[i]?.pubdate?.slice(0, 4) }));
  const ct = await (await fetch(`https://clinicaltrials.gov/api/v2/studies?query.term=${encodeURIComponent(q)}&pageSize=10`)).json();
  const trials = (ct.studies || []).map((s) => ({ nct: s.protocolSection.identificationModule.nctId, title: s.protocolSection.identificationModule.briefTitle, status: s.protocolSection.statusModule?.overallStatus }));
  res.json({ pubmed, trials });
}));

// Token do Agora (certificado fica no servidor). Exige ser membro do grupo do caso.
app.post("/api/agora/token", auth, wrap(async (req, res) => {
  const { case_id } = req.body;
  await withUser(req.uid, async (c) => {
    if (!(await c.query("select 1 from cases where id=$1", [case_id])).rows.length) throw Object.assign(new Error("Sem acesso ao caso"), { status: 403 });
  });
  const exp = Math.floor(Date.now() / 1000) + 3600, channel = "case-" + case_id;
  const token = RtcTokenBuilder.buildTokenWithUid(process.env.AGORA_APP_ID, process.env.AGORA_APP_CERTIFICATE, channel, 0, RtcRole.PUBLISHER, exp, exp);
  res.json({ appId: process.env.AGORA_APP_ID, channel, token, expiresAt: exp });
}));

// Transcricao da reuniao: texto ja mascarado antes de gravar.
app.post("/api/cases/:id/transcripts", auth, wrap(async (req, res) => {
  const t = deidentify(req.body.text || "").text;
  const r = await withUser(req.uid, async (c) => {
    const q = await c.query("insert into meeting_transcripts(case_id,text_masked) values($1,$2) returning id", [req.params.id, t]);
    await audit(c, req.uid, "create", "meeting_transcripts", q.rows[0].id);
    return q.rows[0];
  });
  res.status(201).json(r);
}));

// Consentimento para mencionar medico: solicitado por membro, concedido SOMENTE pelo proprio profissional.
app.post("/api/consents", auth, wrap(async (req, res) => {
  const { case_id, professional_id, scope = "mencao_em_estudo" } = req.body;
  const r = await withUser(req.uid, async (c) => (await c.query("insert into consent_records(case_id,professional_id,scope) values($1,$2,$3) returning id", [case_id, professional_id, scope])).rows[0]);
  res.status(201).json(r);
}));
app.post("/api/consents/:id/grant", auth, wrap(async (req, res) => {
  const r = await withUser(req.uid, (c) => c.query("update consent_records set granted_at=now(), revoked_at=null where id=$1 and professional_id=$2 returning id", [req.params.id, req.uid]));
  if (!r.rowCount) throw Object.assign(new Error("Somente o profissional pode autorizar"), { status: 403 });
  res.json({ ok: true });
}));
app.post("/api/consents/:id/revoke", auth, wrap(async (req, res) => {
  const r = await withUser(req.uid, (c) => c.query("update consent_records set revoked_at=now() where id=$1 and professional_id=$2 returning id", [req.params.id, req.uid]));
  if (!r.rowCount) throw Object.assign(new Error("Somente o profissional pode revogar"), { status: 403 });
  res.json({ ok: true });
}));

// ---- Login local (AUTH_MODE=local). Com Supabase, o cliente envia o JWT do Supabase Auth. ----
app.post("/api/auth/login", rateLimit({ windowMs: 15 * 60_000, limit: 10 }), wrap(async (req, res) => {
  if (process.env.AUTH_MODE !== "local") throw Object.assign(new Error("Login local desativado"), { status: 404 });
  const { email = "", password = "" } = req.body;
  const row = (await pool.query("select * from local_login_lookup($1)", [String(email)])).rows[0];
  const ok = await pw.verify(String(password), row && row.pw_hash);
  if (!row || !ok) throw Object.assign(new Error("Credenciais invalidas"), { status: 401 });
  res.json({ token: await emitir(row.user_id, row.must_change), must_change: !!row.must_change });
}));

// ---- Cadastro de pacientes: conta própria, com um histórico que só o próprio paciente vê ----
const cadastroAberto = () => process.env.AUTH_MODE === "local" && process.env.CADASTRO_PACIENTES !== "false";
app.get("/api/auth/cadastro", (_, res) => res.json({ aberto: cadastroAberto() }));
app.post("/api/auth/cadastro", rateLimit({ windowMs: 60 * 60_000, limit: 5 }), wrap(async (req, res) => {
  if (!cadastroAberto()) throw Object.assign(new Error("Cadastro de pacientes desativado"), { status: 404 });
  const { nome = "", email = "", senha = "", aceite = false } = req.body || {}, e = String(email).trim().toLowerCase(), s = String(senha);
  if (!/^[^\s@]{1,64}@[^\s@]{1,190}\.[a-z]{2,}$/i.test(e)) throw bad("Informe um e-mail válido");
  if (s.length < 8) throw bad("A senha precisa ter pelo menos 8 caracteres");
  if (s.toLowerCase() === SENHA_INICIAL.toLowerCase() || s.toLowerCase() === e) throw bad("Escolha uma senha diferente");
  if (aceite !== true) throw bad("É preciso aceitar os termos e o tratamento dos seus dados de saúde");
  const apelido = String(nome).replace(/[<>]/g, "").trim().slice(0, 60);
  const uid = (await pool.query("select paciente_cadastrar($1,$2,$3) as u", [e, await pw.hash(s), apelido])).rows[0].u;
  if (!uid) throw Object.assign(new Error("Este e-mail já tem cadastro. Use Entrar."), { status: 409 });
  console.log("cadastro de paciente");
  res.status(201).json({ token: await emitir(uid, false) });
}));

// ---- Login com Google, Microsoft e Apple: o provedor confirma o e-mail; só entra quem já está cadastrado. ----
const BASE = () => String(process.env.PUBLIC_URL || "").replace(/\/$/, "");
const OAUTH_COOKIE = "cg_oauth";
const lerCookie = (req, n) => (String(req.headers.cookie || "").split(/;\s*/).find((c) => c.startsWith(n + "=")) || "").slice(n.length + 1);
const cookieOauth = (v, idade) => `${OAUTH_COOKIE}=${v}; Path=/api/auth/oauth; HttpOnly; Secure; SameSite=None; Max-Age=${idade}`;
app.get("/api/auth/providers", (_, res) => res.json({ ativos: process.env.AUTH_MODE === "local" ? oauth.ativos() : [] }));
app.get("/api/auth/oauth/:p/start", rateLimit({ windowMs: 15 * 60_000, limit: 30 }), wrap(async (req, res) => {
  if (process.env.AUTH_MODE !== "local") throw Object.assign(new Error("Login local desativado"), { status: 404 });
  const { url, cookie } = await oauth.inicio(req.params.p, { key, base: BASE() }).catch((e) => { if (e.status === 404) { res.redirect("/macos.html#erro=provedor_nao_configurado&p=" + encodeURIComponent(req.params.p)); return {}; } throw e; });
  if (!url) return;
  res.setHeader("Set-Cookie", cookieOauth(cookie, 600)); res.redirect(url);
}));
const retornoOauth = wrap(async (req, res) => {
  res.setHeader("Set-Cookie", cookieOauth("", 0));
  const nome = req.params.p, params = req.method === "POST" ? req.body || {} : req.query;
  try {
    if (process.env.AUTH_MODE !== "local") throw new Error("login_local_desativado");
    const { email, papel, nome: apelido } = await oauth.retorno(nome, params, lerCookie(req, OAUTH_COOKIE), { key, base: BASE() });
    let uid;
    // conta m3d: o login central já conferiu a senha e o acesso a este app; cria o usuário local na primeira vez
    if (nome === "m3d") uid = (await pool.query("select m3d_entrar($1,$2,$3) as u", [email, papel || null, apelido || null])).rows[0].u;
    else {
      const row = (await pool.query("select * from local_login_lookup($1)", [email])).rows[0];
      if (!row) return res.redirect("/macos.html#erro=nao_cadastrado&email=" + encodeURIComponent(email));
      uid = row.user_id;
    }
    console.log(`login ${nome}: ${email}`);
    res.redirect("/macos.html#tk=" + (await emitir(uid, false)));
  } catch (e) { console.error(`login ${nome} falhou: ${e.message}`); res.redirect("/macos.html#erro=" + encodeURIComponent(e.message)); }
});
app.get("/api/auth/oauth/:p/callback", rateLimit({ windowMs: 15 * 60_000, limit: 30 }), retornoOauth);
app.post("/api/auth/oauth/:p/callback", rateLimit({ windowMs: 15 * 60_000, limit: 30 }), express.urlencoded({ extended: false, limit: "20kb" }), retornoOauth);

// Troca de senha (obrigatória no primeiro acesso; disponível a qualquer usuário local depois).
app.post("/api/auth/password", rateLimit({ windowMs: 15 * 60_000, limit: 10 }), auth, wrap(async (req, res) => {
  if (process.env.AUTH_MODE !== "local") throw Object.assign(new Error("Login local desativado"), { status: 404 });
  const { current = "", password = "" } = req.body, nova = String(password);
  const row = (await pool.query("select * from local_pw_by_uid($1)", [req.uid])).rows[0];
  if (!row || !(await pw.verify(String(current), row.pw_hash))) throw Object.assign(new Error("Senha atual incorreta"), { status: 401 });
  if (nova.length < 8) throw bad("A nova senha precisa ter pelo menos 8 caracteres");
  if (nova === String(current)) throw bad("A nova senha precisa ser diferente da atual");
  if (nova.toLowerCase() === SENHA_INICIAL.toLowerCase()) throw bad("A nova senha não pode ser a senha padrão de primeiro acesso");
  await pool.query("select local_set_password($1,$2)", [req.uid, await pw.hash(nova)]);
  res.json({ token: await emitir(req.uid, false) });
}));

const ROLE = { admin: "Administrador(a)", pesquisador: "Pesquisador(a)", medico: "Medico(a)", revisor: "Revisor(a)", paciente: "Paciente" };
app.get("/api/me", auth, wrap(async (req, res) => {
  res.json(await withUser(req.uid, async (c) => {
    const p = (await c.query("select role, display_alias from profiles where id=$1", [req.uid])).rows[0];
    if (!p) throw Object.assign(new Error("Perfil nao encontrado"), { status: 404 });
    const groups = (await c.query("select g.id, g.name from group_members m join research_groups g on g.id=m.group_id where m.user_id=$1", [req.uid])).rows;
    const pr = (await c.query("select prefs from user_prefs where user_id=$1", [req.uid])).rows[0];
    return { alias: p.display_alias, role: ROLE[p.role] || p.role, paciente: p.role === "paciente", groups, prefs: pr ? pr.prefs : {} };
  }));
}));

app.get("/api/notifications", auth, wrap(async (req, res) => {
  res.json(await withUser(req.uid, async (c) => (await c.query(
    `select n.id, n.kind, n.from_alias, n.body, n.action, n.read_at, n.created_at, g.name as group_name,
       coalesce((select json_agg(json_build_object('body', x.body, 'at', x.created_at) order by x.created_at)
                 from notification_replies x where x.notification_id=n.id and x.user_id=$1), '[]') as replies
     from notifications n left join research_groups g on g.id=n.group_id where n.user_id=$1 order by n.created_at desc limit 50`, [req.uid])).rows));
}));
app.post("/api/notifications/read-all", auth, wrap(async (req, res) => {
  await withUser(req.uid, (c) => c.query("update notifications set read_at=now() where user_id=$1 and read_at is null", [req.uid]));
  res.json({ ok: true });
}));
// Resposta rapida: so mensagens da equipe; texto desidentificado; vira notificacao para o remetente.
app.post("/api/notifications/:id/reply", auth, wrap(async (req, res) => {
  const body = deidentify(String(req.body.body || "")).text.slice(0, 1000);
  if (!body.trim()) throw bad("body obrigatorio");
  await withUser(req.uid, async (c) => {
    const n = (await c.query("select id, kind, from_user, group_id, case_id from notifications where id=$1 and user_id=$2", [req.params.id, req.uid])).rows[0];
    if (!n) throw Object.assign(new Error("Notificacao nao encontrada"), { status: 404 });
    if (n.kind !== "team") throw bad("Somente mensagens da equipe aceitam resposta");
    await c.query("insert into notification_replies(notification_id,user_id,body) values($1,$2,$3)", [n.id, req.uid, body]);
    if (n.from_user) {
      const me = (await c.query("select display_alias from profiles where id=$1", [req.uid])).rows[0];
      await c.query("insert into notifications(user_id,kind,from_user,from_alias,group_id,case_id,body,reply_to) values($1,'team',$2,$3,$4,$5,$6,$7)",
        [n.from_user, req.uid, me.display_alias, n.group_id, n.case_id, body, n.id]);
    }
    await audit(c, req.uid, "reply", "notifications", n.id);
  });
  res.status(201).json({ ok: true });
}));

const POS = (d) => { const o = { x: Math.round(+d.x), y: Math.round(+d.y), c: !!d.c }; if (![o.x, o.y].every((n) => Number.isFinite(n) && Math.abs(n) < 10000)) throw bad("posicao invalida"); return o; };
const COLORS = new Set(["#fff2a8", "#ffc9d6", "#c8f0d2", "#c7e3ff", "#e1d3ff"]);
const stripHtml = (h) => String(h || "").replace(/<\/?(script|iframe|object|embed|style|link|meta|form|input)[^>]*>/gi, "").slice(0, 8000);
app.put("/api/prefs", auth, wrap(async (req, res) => {
  const b = req.body || {}, p = {};
  if (b.dock) p.dock = b.dock.reset ? {} : POS(b.dock);
  if (b.prompt) p.prompt = b.prompt.reset ? {} : POS(b.prompt);
  if (b.labels) { const l = {}; for (const [k, v] of Object.entries(b.labels).slice(0, 100)) if (/^[\w-]{1,40}$/.test(k)) l[k] = deidentify(String(v)).text.slice(0, 40); p.labels = l; }
  if (b.notes) { if (!Array.isArray(b.notes) || b.notes.length > 30) throw bad("notas invalidas");
    p.notes = b.notes.map((n) => ({ id: String(n.id).slice(0, 40), title: String(n.title || "").slice(0, 60), color: COLORS.has(n.color) ? n.color : "#fff2a8", x: Math.round(+n.x) || 0, y: Math.round(+n.y) || 0, min: !!n.min, html: stripHtml(n.html) })); }
  if (!Object.keys(p).length) throw bad("nada a salvar");
  await withUser(req.uid, (c) => c.query("insert into user_prefs(user_id,prefs) values($1,$2::jsonb) on conflict (user_id) do update set prefs = user_prefs.prefs || $2::jsonb, updated_at=now()", [req.uid, JSON.stringify(p)]));
  res.json({ ok: true });
}));

// ---- Casos e drive privado (pasta fixa = codigo do caso; sem rota para mover arquivos) ----
const STORE = path.resolve(process.env.STORAGE_DIR || "storage");
const fpath = (uid, code, id) => path.join(STORE, path.basename(String(uid)), path.basename(code), path.basename(id));
app.get("/api/cases", auth, wrap(async (req, res) => { res.json(await withUser(req.uid, async (c) => (await c.query("select id, code, data from cases order by created_at desc limit 50")).rows)); }));
app.put("/api/cases/:id/data", auth, wrap(async (req, res) => {
  const data = cleanData(req.body);
  const r = await withUser(req.uid, async (c) => { const q = await c.query("update cases set data=$1 where id=$2 returning id", [JSON.stringify(data), req.params.id]); if (q.rowCount) await audit(c, req.uid, "update_data", "cases", req.params.id); return q; });
  if (!r.rowCount) throw Object.assign(new Error("Caso nao encontrado"), { status: 404 });
  res.json({ ok: true });
}));
app.get("/api/cases/:id/files", auth, wrap(async (req, res) => {
  res.json(await withUser(req.uid, async (c) => (await c.query("select id,name,mime,size,status,note,created_at,to_char(ref_date,'YYYY-MM-DD') as ref_date,left(transcript,6000) as transcript from case_files where case_id=$1 and owner_id=$2 order by created_at desc", [req.params.id, req.uid])).rows));
}));
app.post("/api/cases/:id/files", auth, express.raw({ type: () => true, limit: "11mb" }), wrap(async (req, res) => {
  const buf = req.body; if (!Buffer.isBuffer(buf) || !buf.length) throw bad("arquivo vazio");
  let mime = sniff(buf); if (!mime) throw bad("Aceito: PDF, imagem (PNG, JPEG, WEBP), Word (DOCX) e PowerPoint (PPTX)");
  const name = cleanName(req.query.name), id = crypto.randomUUID(); let office = null;
  if (mime === "application/x-ole") {
    const conv = await legacyToOffice(buf, name).catch(() => null); if (!conv) throw bad("DOC e PPT antigos exigem LibreOffice no servidor (SOFFICE_BIN); salve como DOCX ou PPTX");
    const k = officeKind(conv); if (!k) throw bad("Nao foi possivel converter o arquivo"); office = { buf: conv, mime: k }; mime = /\.ppt$/i.test(name) ? "application/vnd.ms-powerpoint" : "application/msword";
  } else if (mime === DOCX || mime === PPTX) office = { buf, mime };
  const code = await withUser(req.uid, async (c) => { const k = (await c.query("select code from cases where id=$1", [req.params.id])).rows[0]; if (!k) throw Object.assign(new Error("Caso nao encontrado"), { status: 404 }); return k.code; });
  const file = fpath(req.uid, code, id); await fs.promises.mkdir(path.dirname(file), { recursive: true, mode: 0o700 }); await fs.promises.writeFile(file, buf, { mode: 0o600 });
  let tx = null, st = "sem_transcricao", raw = null, ref = null;
  if (office) { try { raw = extractOffice(office.buf, office.mime); ref = earliestDate(raw); tx = deidentify(raw, { refDate: ref }).text.slice(0, 60000); st = tx.trim() ? "transcrito" : "sem_transcricao"; } catch (e) { st = "falhou"; } }
  else if (process.env.ALLOW_AI_FILE_TRANSCRIPTION === "true") {
    try { raw = (await ai.transcribe(buf, mime)).text; ref = earliestDate(raw); tx = deidentify(raw, { refDate: ref }).text.slice(0, 60000); st = "transcrito"; } catch (e) { st = "falhou"; }
  }
  try {
    const row = await withUser(req.uid, async (c) => {
      const q = await c.query("insert into case_files(id,case_id,owner_id,name,mime,size,transcript,status,ref_date) values($1,$2,$3,$4,$5,$6,$7,$8,$9) returning id,name,mime,size,status,note,created_at,to_char(ref_date,'YYYY-MM-DD') as ref_date", [id, req.params.id, req.uid, name, mime, buf.length, tx, st, ref]);
      await audit(c, req.uid, "upload", "case_files", id); return { ...q.rows[0], transcript: tx && tx.slice(0, 6000) };
    });
    res.status(201).json(row);
  } catch (e) { await fs.promises.unlink(file).catch(() => {}); throw e; }
}));
const fileRow = (c, id, uid) => c.query("select f.*, to_char(f.ref_date,'YYYY-MM-DD') as ref_iso, k.code from case_files f join cases k on k.id=f.case_id where f.id=$1 and f.owner_id=$2", [id, uid]).then((r) => r.rows[0]);
app.get("/api/files/:id/download", auth, wrap(async (req, res) => {
  const f = await withUser(req.uid, async (c) => { const r = await fileRow(c, req.params.id, req.uid); if (r) await audit(c, req.uid, "download", "case_files", r.id); return r; });
  if (!f) throw Object.assign(new Error("Arquivo nao encontrado"), { status: 404 });
  res.setHeader("content-type", f.mime); res.setHeader("content-disposition", "attachment; filename*=UTF-8''" + encodeURIComponent(f.name));
  fs.createReadStream(fpath(req.uid, f.code, f.id)).on("error", () => res.status(404).end()).pipe(res);
}));
app.post("/api/files/:id/extract", auth, wrap(async (req, res) => {
  const f = await withUser(req.uid, async (c) => { const r = await fileRow(c, req.params.id, req.uid); if (r) await audit(c, req.uid, "ai_extract", "case_files", r.id); return r; });
  if (!f) throw Object.assign(new Error("Arquivo nao encontrado"), { status: 404 });
  if (!f.transcript || !f.transcript.trim()) throw bad("Arquivo sem transcricao");
  const out = await ai.complete(EXTRACT_PROMPT(f.transcript.slice(0, 12000)));
  res.json({ ...parseOps(out.text), base: f.ref_iso || null, provider: out.provider });
}));
app.put("/api/files/:id/note", auth, wrap(async (req, res) => {
  const note = deidentify(String((req.body || {}).note || "")).text.slice(0, 2000);
  const r = await withUser(req.uid, (c) => c.query("update case_files set note=$1 where id=$2 and owner_id=$3 returning id", [note, req.params.id, req.uid]));
  if (!r.rowCount) throw Object.assign(new Error("Arquivo nao encontrado"), { status: 404 });
  res.json({ ok: true });
}));
app.delete("/api/files/:id", auth, wrap(async (req, res) => {
  const f = await withUser(req.uid, async (c) => { const r = await fileRow(c, req.params.id, req.uid); if (r) { await c.query("delete from case_files where id=$1", [r.id]); await audit(c, req.uid, "delete", "case_files", r.id); } return r; });
  if (!f) throw Object.assign(new Error("Arquivo nao encontrado"), { status: 404 });
  await fs.promises.unlink(fpath(req.uid, f.code, f.id)).catch(() => {});
  res.json({ ok: true });
}));

const port = process.env.PORT || 3000;
if (require.main === module) { const host = process.env.HOST || "127.0.0.1"; app.listen(port, host, () => console.log(`CliniGraph 3D em http://${host}:${port}`)); }
module.exports = app;
