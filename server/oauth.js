// Login com Google, Microsoft e Apple (OpenID Connect, fluxo "authorization code").
// Cada provedor só aparece ativo quando as chaves dele estão no .env. O provedor só confirma o e-mail:
// a pessoa entra apenas se esse e-mail já estiver cadastrado no CliniGraph (convite do administrador).
const crypto = require("crypto");
const { SignJWT, jwtVerify, createRemoteJWKSet, importPKCS8 } = require("jose");

const b64url = (b) => Buffer.from(b).toString("base64url");
const jwksCache = new Map();
const jwks = (url) => { if (!jwksCache.has(url)) jwksCache.set(url, createRemoteJWKSet(new URL(url))); return jwksCache.get(url); };

/** Configuração de cada provedor a partir do ambiente. As variáveis *_URL/*_ISSUER só existem para testes. */
function providers(env = process.env) {
  const ms = env.MICROSOFT_TENANT || "common", conta = String(env.M3D_CONTA_URL || "").replace(/\/$/, "");
  return {
    // login central do ecossistema (conta.m3d.pro): a conta e o acesso a este app são decididos lá
    m3d: {
      nome: "Conta m3d", ok: !!(conta && env.M3D_CLIENT_ID && env.M3D_CLIENT_SECRET), pkce: true,
      id: env.M3D_CLIENT_ID, secret: async () => env.M3D_CLIENT_SECRET,
      auth: `${conta}/auth`, token: `${conta}/token`, jwks: `${conta}/jwks`,
      issuer: (iss) => iss === conta, scope: "openid email profile", extra: {},
      email: (p) => p.preferred_username, verificado: (p) => !!p.preferred_username,
    },
    google: {
      nome: "Google", ok: !!(env.GOOGLE_CLIENT_ID && env.GOOGLE_CLIENT_SECRET), pkce: true,
      id: env.GOOGLE_CLIENT_ID, secret: async () => env.GOOGLE_CLIENT_SECRET,
      auth: env.GOOGLE_AUTH_URL || "https://accounts.google.com/o/oauth2/v2/auth",
      token: env.GOOGLE_TOKEN_URL || "https://oauth2.googleapis.com/token",
      jwks: env.GOOGLE_JWKS_URL || "https://www.googleapis.com/oauth2/v3/certs",
      issuer: (iss) => [env.GOOGLE_ISSUER || "https://accounts.google.com", "accounts.google.com"].includes(iss),
      scope: "openid email", extra: { prompt: "select_account" },
    },
    microsoft: {
      nome: "Microsoft", ok: !!(env.MICROSOFT_CLIENT_ID && env.MICROSOFT_CLIENT_SECRET), pkce: true,
      id: env.MICROSOFT_CLIENT_ID, secret: async () => env.MICROSOFT_CLIENT_SECRET,
      auth: env.MICROSOFT_AUTH_URL || `https://login.microsoftonline.com/${ms}/oauth2/v2.0/authorize`,
      token: env.MICROSOFT_TOKEN_URL || `https://login.microsoftonline.com/${ms}/oauth2/v2.0/token`,
      jwks: env.MICROSOFT_JWKS_URL || `https://login.microsoftonline.com/${ms}/discovery/v2.0/keys`,
      // com "common" o emissor traz o id do locatário da pessoa (claim tid)
      issuer: (iss, p) => env.MICROSOFT_ISSUER ? iss === env.MICROSOFT_ISSUER : iss === `https://login.microsoftonline.com/${p.tid}/v2.0`,
      scope: "openid email profile", extra: { prompt: "select_account" },
      // usa só preferred_username: o claim "email" de contas corporativas pode ser definido pelo administrador
      // da organização sem verificação (risco de se passar por outra pessoa); o nome de login exige domínio verificado
      email: (p) => p.preferred_username, verificado: (p) => /@/.test(String(p.preferred_username || "")),
    },
    apple: {
      nome: "Apple", ok: !!(env.APPLE_CLIENT_ID && env.APPLE_TEAM_ID && env.APPLE_KEY_ID && env.APPLE_PRIVATE_KEY), pkce: false,
      id: env.APPLE_CLIENT_ID,
      // a Apple não tem segredo fixo: o "client_secret" é um JWT assinado com a chave .p8 da conta de desenvolvedor
      secret: async () => new SignJWT({}).setProtectedHeader({ alg: "ES256", kid: env.APPLE_KEY_ID })
        .setIssuer(env.APPLE_TEAM_ID).setSubject(env.APPLE_CLIENT_ID).setAudience("https://appleid.apple.com")
        .setIssuedAt().setExpirationTime("5m").sign(await importPKCS8(String(env.APPLE_PRIVATE_KEY).replace(/\\n/g, "\n"), "ES256")),
      auth: env.APPLE_AUTH_URL || "https://appleid.apple.com/auth/authorize",
      token: env.APPLE_TOKEN_URL || "https://appleid.apple.com/auth/token",
      jwks: env.APPLE_JWKS_URL || "https://appleid.apple.com/auth/keys",
      issuer: (iss) => iss === (env.APPLE_ISSUER || "https://appleid.apple.com"),
      scope: "email", extra: { response_mode: "form_post" }, // com escopo de e-mail a Apple responde por POST
    },
  };
}

/** Início: monta a URL do provedor e o "estado" assinado que volta num cookie (10 minutos). */
async function inicio(nome, { env = process.env, key, base }) {
  const p = providers(env)[nome];
  if (!p || !p.ok) throw Object.assign(new Error("provedor_nao_configurado"), { status: 404 });
  const state = b64url(crypto.randomBytes(24)), nonce = b64url(crypto.randomBytes(24)), verifier = b64url(crypto.randomBytes(32));
  const q = new URLSearchParams({ client_id: p.id, response_type: "code", scope: p.scope, redirect_uri: `${base}/api/auth/oauth/${nome}/callback`, state, nonce, ...p.extra });
  if (p.pkce) { q.set("code_challenge", b64url(crypto.createHash("sha256").update(verifier).digest())); q.set("code_challenge_method", "S256"); }
  const cookie = await new SignJWT({ p: nome, state, nonce, v: verifier }).setProtectedHeader({ alg: "HS256" }).setIssuedAt().setExpirationTime("10m").sign(key);
  return { url: `${p.auth}?${q}`, cookie };
}

/** Retorno: confere o estado, troca o código por tokens e valida o id_token. Devolve o e-mail confirmado. */
async function retorno(nome, { code, state, error, error_description }, cookie, { env = process.env, key, base, fetchImpl = fetch }) {
  const p = providers(env)[nome];
  if (!p || !p.ok) throw Object.assign(new Error("provedor_nao_configurado"), { status: 404 });
  if (error) throw new Error(nome === "m3d" && /sem acesso/.test(String(error_description || "")) ? "sem_acesso" : "cancelado");
  let st;
  try { st = (await jwtVerify(String(cookie || ""), key)).payload; } catch { throw new Error("sessao_expirada"); }
  if (st.p !== nome || !state || st.state !== state || !code) throw new Error("estado_invalido");
  const body = new URLSearchParams({ grant_type: "authorization_code", code, redirect_uri: `${base}/api/auth/oauth/${nome}/callback`, client_id: p.id, client_secret: await p.secret() });
  if (p.pkce) body.set("code_verifier", st.v);
  const r = await fetchImpl(p.token, { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded", accept: "application/json" }, body });
  const tok = await r.json().catch(() => ({}));
  if (!r.ok || !tok.id_token) throw new Error("troca_de_codigo_falhou");
  const { payload } = await jwtVerify(tok.id_token, jwks(p.jwks), { audience: p.id });
  if (!p.issuer(payload.iss, payload)) throw new Error("emissor_invalido");
  if (payload.nonce !== st.nonce) throw new Error("nonce_invalido");
  const email = String((p.email ? p.email(payload) : payload.email) || "").trim().toLowerCase();
  const verificado = p.verificado ? p.verificado(payload) : payload.email_verified === true || payload.email_verified === "true";
  if (!email || !verificado) throw new Error("email_nao_verificado");
  return { email, sub: payload.sub, papel: payload.m3d_papel, nome: payload.name };
}

const ativos = (env = process.env) => Object.entries(providers(env)).filter(([, p]) => p.ok).map(([k]) => k);
module.exports = { providers, inicio, retorno, ativos };
