// Troca a senha de um login (e-mail ou usuário). Se o login não existir, cria com o papel indicado.
// Uso: node scripts/set-password.js LOGIN SENHA [papel] [apelido] [grupo]   (ou a senha em NEW_USER_PASSWORD)
const { Pool } = require("pg"), crypto = require("crypto"), pw = require("../server/pw");
(async () => {
  const [login0, senha0, role = "pesquisador", alias = "Pesq. A1", groupName = "Grupo CliniGraph"] = process.argv.slice(2);
  const login = String(login0 || "").trim().toLowerCase(), senha = senha0 || process.env.NEW_USER_PASSWORD;
  if (!login || !senha) throw new Error("Uso: clinigraph-admin user:senha LOGIN SENHA [papel] [apelido] [grupo]");
  if (senha.length < 6) throw new Error("Senha curta demais (mínimo 6 caracteres).");
  if (!["admin", "pesquisador", "medico", "revisor"].includes(role)) throw new Error("Papel inválido: use admin, pesquisador, medico ou revisor.");
  const pool = new Pool({ connectionString: process.env.ADMIN_DATABASE_URL }), c = await pool.connect();
  try {
    await c.query("begin");
    if (process.env.SO_CRIAR === "1" && (await c.query("select 1 from local_users where email=$1", [login])).rowCount) { await c.query("rollback"); console.log("· " + login + " já está cadastrado; nada mudou."); return; }
    const troca = process.env.MUST_CHANGE === "1"; // primeiro acesso: obriga a trocar a senha no próximo login
    const hash = await pw.hash(senha), u = (await c.query("update local_users set pw_hash=$1, must_change=$3 where email=$2 returning user_id", [hash, login, troca])).rows[0];
    if (u) { await c.query("commit"); console.log("✔ Senha de " + login + (troca ? " redefinida para a senha de primeiro acesso (troca obrigatória no próximo login)." : " trocada.")); return; }
    const id = crypto.randomUUID();
    await c.query("insert into auth.users(id) values($1)", [id]);
    await c.query("insert into profiles(id,role,display_alias) values($1,$2,$3)", [id, role, alias]);
    await c.query("insert into local_users(user_id,email,pw_hash,must_change) values($1,$2,$3,$4)", [id, login, hash, troca]);
    let g = (await c.query("select id from research_groups where name=$1", [groupName])).rows[0];
    if (!g) g = (await c.query("insert into research_groups(name) values($1) returning id", [groupName])).rows[0];
    await c.query("insert into group_members values($1,$2)", [g.id, id]);
    await c.query("commit");
    console.log("✔ Login " + login + " criado (papel " + role + ", grupo " + groupName + ").");
  } catch (e) { await c.query("rollback").catch(() => {}); throw e; } finally { c.release(); await pool.end(); }
})().catch((e) => { console.error("✘ " + e.message); process.exit(1); });
