# Credenciais comuns dos apps m3d.pro (`/etc/m3d/comum.env`)

Todos os apps da VPS (appet, clinigraph e os próximos) usam **um único arquivo** para as credenciais que
são as mesmas em todos eles. Trocou uma chave lá, vale para todos no próximo reinício.

```
/etc/m3d/comum.env        credenciais comuns (só root, 600)  ← administrado com m3d-env
/opt/<app>/…/.env         o que é só do app: porta, domínio, banco, JWT, remetente, webhook…
```

Cada serviço systemd carrega o `.env` do app e **depois** o comum, que prevalece:

```ini
EnvironmentFile=/opt/<app>/.env
EnvironmentFile=-/etc/m3d/comum.env
```
O `-` faz o app subir mesmo se o arquivo comum ainda não existir.

## O que pode ser comum
Só credenciais compartilháveis (`m3d-env chaves` mostra a lista):

| Grupo | Chaves |
|---|---|
| IA | `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL`/`CLAUDE_MODEL`, `GEMINI_API_KEY`/`GOOGLE_API_KEY`, `GEMINI_MODEL`, `GEMINI_FALLBACK_MODELS`, `OPENAI_API_KEY`, `OPENAI_BASE_URL`, `OPENAI_MODEL`, `OPENAI_ALT_*`, `POLLINATIONS_API_KEY`, `POLLINATIONS_BASE_URL`, `POLLINATIONS_MODEL` |
| Vídeo | `AGORA_APP_ID`, `AGORA_APP_CERTIFICATE`, `AGORA_TOKEN_TTL` |
| E-mail | `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASS` |
| Pagamentos | `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY`, `STRIPE_PMC_TEST`, `STRIPE_PMC_LIVE`, `MERCADOPAGO_ACCESS_TOKEN`, `MERCADOPAGO_PUBLIC_KEY` |
| Outros | `NCBI_API_KEY`, `ADMIN_EMAILS` |

Ficam **sempre no `.env` do app** (o `m3d-env` recusa): `PORT`, `HOST`, `PUBLIC_URL`, banco e senhas, `JWT_SECRET`,
`MAIL_FROM` (o nome muda por app), `STRIPE_WEBHOOK_SECRET` (um por endereço), a ordem da IA (`AI_ORDER`/`AI_PROVIDER_ORDER`)
e as opções de cada app (ex.: `AI_POLLINATIONS_ANON` do CliniGraph).

Atenção: todo app que usa o arquivo comum recebe **todas** as credenciais dele (por exemplo, o CliniGraph recebe a chave
do Stripe mesmo sem usá-la). Se um app não deve ter acesso a alguma, deixe-a fora do comum e no `.env` de quem usa.

## Na VPS (como root)
```bash
m3d-env                                   # lista as chaves (mascaradas) e os apps que usam o arquivo
m3d-env importar /opt/appet/server/.env   # 1ª vez: traz as credenciais que já funcionam no appet
m3d-env definir ANTHROPIC_API_KEY         # troca uma chave (pede o valor sem mostrar)
m3d-env remover OPENAI_API_KEY
m3d-env aplicar                           # reinicia todos os apps que usam o arquivo comum
```
`bash /opt/<app>/deploy/configurar.sh` também grava as chaves comuns aqui.

## Pelo GitHub (opcional)
Crie **uma vez**, como segredo da **organização** LACibermedicina (Settings da organização > Secrets and variables >
Actions), o segredo `M3D_ENV_COMUM`, com as linhas `CHAVE=valor`. A cada publicação de qualquer app, ele substitui
`/etc/m3d/comum.env` (só as chaves permitidas; a versão anterior fica em `comum.env.anterior`).
Use um caminho só: ou o segredo da organização, ou o `m3d-env` na VPS. Com o segredo, uma troca feita só na VPS é
desfeita na próxima publicação. Não crie `M3D_ENV_COMUM` como segredo de um repositório só: versões diferentes em
repositórios diferentes se sobrescreveriam.

## Para um app novo
1. No serviço systemd, logo depois do `EnvironmentFile` do app: `EnvironmentFile=-/etc/m3d/comum.env`.
2. No script de instalação: `install -m 755 deploy/m3d-env.sh /usr/local/bin/m3d-env` (copie `deploy/m3d-env.sh`
   deste repositório, sem alterar; é igual em todos).
3. No workflow de publicação: envie `secrets.M3D_ENV_COMUM` para a VPS e rode `m3d-env carregar` com ele.
4. No código, use os nomes da tabela acima.
