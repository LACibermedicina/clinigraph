// Login social com um provedor OpenID falso (chaves geradas no teste): caminho certo e tentativas de fraude.
const test = require("node:test"), assert = require("node:assert/strict"), http = require("http");
const { generateKeyPair, exportJWK, SignJWT } = require("jose");
const oauth = require("../server/oauth");

const key = new TextEncoder().encode("segredo-de-teste-com-mais-de-32-caracteres!!");
let srv, base, priv, claims = {}, ultimo = {};
test.before(async () => {
  const kp = await generateKeyPair("RS256"); priv = kp.privateKey; const jwk = { ...(await exportJWK(kp.publicKey)), kid: "k1", alg: "RS256", use: "sig" };
  srv = http.createServer(async (req, res) => {
    if (req.url === "/jwks") return res.end(JSON.stringify({ keys: [jwk] }));
    if (req.url === "/token") { let b = ""; for await (const c of req) b += c; ultimo = Object.fromEntries(new URLSearchParams(b));
      const id = await new SignJWT({ nonce: claims.nonce, ...claims.extra }).setProtectedHeader({ alg: "RS256", kid: "k1" }).setIssuer(claims.iss).setAudience(claims.aud).setSubject("u1").setIssuedAt().setExpirationTime("5m").sign(priv);
      res.setHeader("content-type", "application/json"); return res.end(JSON.stringify({ id_token: id })); }
    res.statusCode = 404; res.end();
  }).listen(0); base = `http://127.0.0.1:${srv.address().port}`;
});
test.after(() => srv.close());
const env = () => ({ GOOGLE_CLIENT_ID: "cli-google", GOOGLE_CLIENT_SECRET: "s", GOOGLE_AUTH_URL: base + "/auth", GOOGLE_TOKEN_URL: base + "/token", GOOGLE_JWKS_URL: base + "/jwks", GOOGLE_ISSUER: "https://emissor.teste",
  MICROSOFT_CLIENT_ID: "cli-ms", MICROSOFT_CLIENT_SECRET: "s", MICROSOFT_AUTH_URL: base + "/auth", MICROSOFT_TOKEN_URL: base + "/token", MICROSOFT_JWKS_URL: base + "/jwks", MICROSOFT_ISSUER: "https://emissor.teste" });
const o = (e = env()) => ({ env: e, key, base: "https://clinigraph.teste" });
async function iniciar(p = "google") { const r = await oauth.inicio(p, o()); const u = new URL(r.url); return { u, cookie: r.cookie, state: u.searchParams.get("state"), nonce: u.searchParams.get("nonce") }; }

test("só aparecem os provedores com chaves no .env", () => {
  assert.deepEqual(oauth.ativos({}), []);
  assert.deepEqual(oauth.ativos(env()), ["google", "microsoft"]);
});
test("Google: e-mail verificado volta em minúsculas; PKCE e redirect corretos", async () => {
  const s = await iniciar(); assert.equal(s.u.searchParams.get("code_challenge_method"), "S256");
  assert.equal(s.u.searchParams.get("redirect_uri"), "https://clinigraph.teste/api/auth/oauth/google/callback");
  claims = { nonce: s.nonce, iss: "https://emissor.teste", aud: "cli-google", extra: { email: "Lucas@Exemplo.com", email_verified: true } };
  const r = await oauth.retorno("google", { code: "c1", state: s.state }, s.cookie, o());
  assert.equal(r.email, "lucas@exemplo.com"); assert.ok(ultimo.code_verifier, "envia o code_verifier");
});
test("recusa estado trocado, nonce trocado, outro app e e-mail não verificado", async () => {
  let s = await iniciar(); claims = { nonce: s.nonce, iss: "https://emissor.teste", aud: "cli-google", extra: { email: "a@b.c", email_verified: true } };
  await assert.rejects(oauth.retorno("google", { code: "c", state: "outro" }, s.cookie, o()), /estado_invalido/);
  await assert.rejects(oauth.retorno("google", { code: "c", state: s.state }, "lixo", o()), /sessao_expirada/);
  claims.nonce = "outro"; await assert.rejects(oauth.retorno("google", { code: "c", state: s.state }, s.cookie, o()), /nonce_invalido/);
  s = await iniciar(); claims = { nonce: s.nonce, iss: "https://emissor.teste", aud: "outro-app", extra: { email: "a@b.c", email_verified: true } };
  await assert.rejects(oauth.retorno("google", { code: "c", state: s.state }, s.cookie, o()), /aud/);
  s = await iniciar(); claims = { nonce: s.nonce, iss: "https://falso.teste", aud: "cli-google", extra: { email: "a@b.c", email_verified: true } };
  await assert.rejects(oauth.retorno("google", { code: "c", state: s.state }, s.cookie, o()), /emissor_invalido/);
  s = await iniciar(); claims = { nonce: s.nonce, iss: "https://emissor.teste", aud: "cli-google", extra: { email: "a@b.c", email_verified: false } };
  await assert.rejects(oauth.retorno("google", { code: "c", state: s.state }, s.cookie, o()), /email_nao_verificado/);
  s = await iniciar(); await assert.rejects(oauth.retorno("microsoft", { code: "c", state: s.state }, s.cookie, o()), /estado_invalido/, "cookie de um provedor não vale para outro");
});
test("Microsoft: usa o nome de login, nunca o claim email (que a organização pode forjar)", async () => {
  const s = await iniciar("microsoft");
  claims = { nonce: s.nonce, iss: "https://emissor.teste", aud: "cli-ms", extra: { email: "vitima@exemplo.com", preferred_username: "fulano@empresa.com" } };
  assert.equal((await oauth.retorno("microsoft", { code: "c", state: s.state }, s.cookie, o())).email, "fulano@empresa.com");
});
test("provedor sem chaves é recusado", async () => {
  await assert.rejects(oauth.inicio("apple", o()), /provedor_nao_configurado/);
});
test("Apple: responde por POST e assina o client_secret com a chave .p8 (ES256)", async () => {
  const { exportPKCS8, decodeJwt, decodeProtectedHeader } = require("jose");
  const ec = await generateKeyPair("ES256", { extractable: true }), p8 = (await exportPKCS8(ec.privateKey)).replace(/\n/g, "\\n");
  const e = { ...env(), APPLE_CLIENT_ID: "pro.m3d.clinigraph", APPLE_TEAM_ID: "TEAM123", APPLE_KEY_ID: "KEY456", APPLE_PRIVATE_KEY: p8,
    APPLE_AUTH_URL: base + "/auth", APPLE_TOKEN_URL: base + "/token", APPLE_JWKS_URL: base + "/jwks", APPLE_ISSUER: "https://emissor.teste" };
  const r = await oauth.inicio("apple", o(e)), u = new URL(r.url);
  assert.equal(u.searchParams.get("response_mode"), "form_post"); assert.equal(u.searchParams.get("code_challenge"), null);
  claims = { nonce: u.searchParams.get("nonce"), iss: "https://emissor.teste", aud: "pro.m3d.clinigraph", extra: { email: "x@privaterelay.appleid.com", email_verified: "true" } };
  const out = await oauth.retorno("apple", { code: "c", state: u.searchParams.get("state") }, r.cookie, o(e));
  assert.equal(out.email, "x@privaterelay.appleid.com");
  const cs = decodeJwt(ultimo.client_secret), hd = decodeProtectedHeader(ultimo.client_secret);
  assert.equal(hd.alg, "ES256"); assert.equal(hd.kid, "KEY456"); assert.equal(cs.iss, "TEAM123"); assert.equal(cs.sub, "pro.m3d.clinigraph"); assert.equal(cs.aud, "https://appleid.apple.com");
});

test("conta m3d: só fica ativa com URL, id e segredo; usa os caminhos do login central", () => {
  const { providers, ativos } = require("../server/oauth");
  assert.ok(!ativos({ M3D_CONTA_URL: "https://conta.m3d.pro" }).includes("m3d"));
  const env = { M3D_CONTA_URL: "https://conta.m3d.pro/", M3D_CLIENT_ID: "clinigraph", M3D_CLIENT_SECRET: "x" }, p = providers(env).m3d;
  assert.ok(ativos(env).includes("m3d")); assert.equal(p.auth, "https://conta.m3d.pro/auth"); assert.equal(p.token, "https://conta.m3d.pro/token");
  assert.ok(p.issuer("https://conta.m3d.pro")); assert.ok(!p.issuer("https://outro.exemplo"));
});
