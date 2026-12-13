// Uso: npm run user:create -- email senha [papel] [alias] [grupo]
const { Pool } = require("pg"), { SignJWT } = require("jose"), crypto = require("crypto"), pw = require("../server/pw");
(async () => {
  const [email, pw0, role = "pesquisador", alias = "Pesq. A1", groupName = "Grupo Demo"] = process.argv.slice(2);
  const password = pw0 || process.env.NEW_USER_PASSWORD;
  if (!email || !password) throw new Error("Uso: npm run user:create -- email senha [papel] [alias] [grupo]");
  const pool = new Pool({ connectionString: process.env.ADMIN_DATABASE_URL }), id = crypto.randomUUID();
  await pool.query("insert into auth.users(id) values($1)", [id]);
  await pool.query("insert into profiles(id,role,display_alias) values($1,$2,$3)", [id, role, alias]);
  await pool.query("insert into local_users(user_id,email,pw_hash) values($1,$2,$3)", [id, email.toLowerCase(), await pw.hash(password)]);
  let g = (await pool.query("select id from research_groups where name=$1", [groupName])).rows[0];
  if (!g) g = (await pool.query("insert into research_groups(name) values($1) returning id", [groupName])).rows[0];
  await pool.query("insert into group_members values($1,$2)", [g.id, id]);
  const token = await new SignJWT({ role: "authenticated" }).setProtectedHeader({ alg: "HS256" }).setSubject(id).setIssuedAt().setExpirationTime("8h").sign(new TextEncoder().encode(process.env.JWT_SECRET));
  console.log(JSON.stringify({ user_id: id, group_id: g.id, token }, null, 2));
  await pool.end();
})().catch((e) => { console.error(e.message); process.exit(1); });
