const { Pool } = require("pg");
const pool = new Pool({ connectionString: process.env.DATABASE_URL, max: 10 });
// Executa em transacao com o usuario do JWT, para que o RLS do Postgres valha (auth.uid()).
async function withUser(uid, fn) {
  const c = await pool.connect();
  try {
    await c.query("begin");
    await c.query("select set_config('request.jwt.claim.sub', $1, true)", [uid]);
    const r = await fn(c);
    await c.query("commit");
    return r;
  } catch (e) { await c.query("rollback"); throw e; } finally { c.release(); }
}
const audit = (c, uid, action, table, rowId) =>
  c.query("insert into audit_log(user_id,action,table_name,row_id) values($1,$2,$3,$4)", [uid, action, table, rowId || null]);
module.exports = { pool, withUser, audit };
