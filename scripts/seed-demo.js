// Uso: npm run seed:demo -- email   (cria colegas e notificacoes de TESTE no grupo do usuario; sem conteudo clinico)
const { Pool } = require("pg"), crypto = require("crypto");
(async () => {
  const pool = new Pool({ connectionString: process.env.ADMIN_DATABASE_URL });
  const u = (await pool.query("select l.user_id, m.group_id from local_users l join group_members m on m.user_id=l.user_id where l.email=$1 limit 1", [(process.argv[2] || "").toLowerCase()])).rows[0];
  if (!u) throw new Error("Usuario nao encontrado");
  const mate = async (alias) => { const id = crypto.randomUUID();
    await pool.query("insert into auth.users(id) values($1)", [id]);
    await pool.query("insert into profiles(id,role,display_alias) values($1,'pesquisador',$2)", [id, alias]);
    await pool.query("insert into group_members values($1,$2)", [u.group_id, id]); return id; };
  const b7 = await mate("Pesq. B7"), c2 = await mate("Rev. C2");
  const ins = (from, alias, kind, body, action) => pool.query("insert into notifications(user_id,kind,from_user,from_alias,group_id,body,action) values($1,$2,$3,$4,$5,$6,$7)", [u.user_id, kind, from, alias, u.group_id, body, action]);
  await ins(b7, "Pesq. B7", "team", "Mensagem de teste da equipe: responda para conferir a resposta rapida.", null);
  await ins(c2, "Rev. C2", "team", "Segunda mensagem de teste.", null);
  await ins(null, "Sistema", "system", "Notificacao de teste do sistema.", null);
  console.log("Notificacoes de teste criadas."); await pool.end();
})().catch((e) => { console.error(e.message); process.exit(1); });
