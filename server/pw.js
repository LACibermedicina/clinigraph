const crypto = require("crypto"), { promisify } = require("util"), scrypt = promisify(crypto.scrypt);
const hash = async (pw) => { const s = crypto.randomBytes(16); return s.toString("hex") + ":" + (await scrypt(pw, s, 64)).toString("hex"); };
const DUMMY = Buffer.alloc(16);
const verify = async (pw, stored) => {
  const [s, h] = String(stored || "").split(":");
  if (!s || !h) { await scrypt(pw, DUMMY, 64); return false; } // mesmo custo quando o usuario nao existe
  const k = await scrypt(pw, Buffer.from(s, "hex"), 64), b = Buffer.from(h, "hex");
  return b.length === k.length && crypto.timingSafeEqual(k, b);
};
module.exports = { hash, verify };
