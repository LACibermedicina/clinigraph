# Publicação em clinigraph.m3d.pro

O CliniGraph segue o mesmo modelo do **appet**: cada push na `main` de
[`LACibermedicina/clinigraph`](https://github.com/LACibermedicina/clinigraph) roda os testes e o GitHub Actions
publica na VPS dos apps m3d.pro (`159.223.22.82`) com `deploy/vps-preparar.sh`.

## Como fica na VPS (lado a lado com o appet)
| | appet | CliniGraph |
|---|---|---|
| Pasta | `/opt/appet` | `/opt/clinigraph` |
| Script | `deploy/vps-preparar.sh` | `deploy/vps-preparar.sh` |
| Configuração | `/opt/appet/server/.env` | `/opt/clinigraph/.env` (só root, 600) + `/opt/clinigraph/.env.admin` (superusuário do banco, só root) |
| Porta interna (127.0.0.1) | primeira livre a partir de **3100** | primeira livre a partir de **3200** (fica gravada em `PORT=` no `.env`) |
| Serviço | `appet.service` | `clinigraph.service` (usuário `clinigraph`, isolado: só escreve em `storage/`) |
| Proxy reverso | `/etc/nginx/sites-available/appet.m3d.pro.conf` | `/etc/nginx/sites-available/clinigraph.m3d.pro.conf` |
| HTTPS | certbot `--webroot` | certbot `--webroot` |
| Registros de acesso (190 dias) | `/var/log/nginx/appet.access.log` | `/var/log/nginx/clinigraph.access.log` |
| Dados | `server/data.json`, `server/uploads/` | PostgreSQL (banco `clinigraph`, com pgvector) + `/opt/clinigraph/storage/` |
| Backup diário | 03:30 → `/opt/appet/backups` | 03:40 → `/opt/clinigraph/backups` |
| Segredo de chaves | `APPET_ENV` | `CLINIGRAPH_ENV` |
| Credenciais comuns (IA, e-mail, Agora, Stripe…) | `/etc/m3d/comum.env` (`m3d-env`, segredo `M3D_ENV_COMUM`) | o mesmo arquivo: veja [`ENV-COMUM.md`](ENV-COMUM.md) |
| Node.js | do sistema (≥ 20) | do sistema se for ≥ 22; senão um Node 24 só dele em `/opt/clinigraph/node` |

O arquivo do nginx tem só o `server_name clinigraph.m3d.pro`: os outros sites não são alterados. Se a
configuração ficar inválida, o script restaura a anterior e para.

## O `.env` do CliniGraph
Na 1ª vez o script copia `.env.example` e grava as características de produção, que ele mesmo mantém:

| Chave | Valor na VPS |
|---|---|
| `PORT` | 3200 (ou a próxima livre), só na 1ª vez |
| `HOST` | `127.0.0.1` |
| `PUBLIC_URL` | `https://clinigraph.m3d.pro` |
| `NODE_ENV` / `TRUST_PROXY` | `production` / `1` (atrás do nginx) |
| `AUTH_MODE` | `local` |
| `STORAGE_DIR` | `/opt/clinigraph/storage` |
| `DATABASE_URL` | `postgres://app_user:…@127.0.0.1:<porta do PostgreSQL>/clinigraph` (papel sem superusuário: o RLS vale) |
| `APP_DB_PASSWORD`, `JWT_SECRET` | gerados uma vez com `openssl rand` |
| `ALLOW_AI_FILE_TRANSCRIPTION`, `AI_POLLINATIONS_ANON` | `false` (dados clínicos) |

As credenciais comuns a todos os apps (IA, Agora, e-mail, NCBI, `ADMIN_EMAILS`, Stripe) ficam em `/etc/m3d/comum.env` e prevalecem sobre o `.env` (veja [`ENV-COMUM.md`](ENV-COMUM.md)). O que é só do CliniGraph vem do segredo `CLINIGRAPH_ENV`. Como no appet, o segredo
**substitui o `.env` inteiro**, menos as chaves da tabela acima, que nunca vêm dele.
O superusuário do banco (`ADMIN_DATABASE_URL`) nunca entra no `.env` do app: fica em `.env.admin`, usado só pelo `clinigraph-admin`.

Nomes do appet aceitos: `AI_ORDER` (com `claude`), `CLAUDE_MODEL`, `GEMINI_FALLBACK_MODELS`, `OPENAI_ALT_*`, `SMTP_*`, `MAIL_FROM`, `AGORA_*`.
O Pollinations anônimo (`pollinations_free`) só funciona com `AI_POLLINATIONS_ANON=true`.

## Configuração no GitHub (uma vez)
- DNS: registro **A** `clinigraph.m3d.pro → 159.223.22.82` (Cloudflare com nuvem cinza até o certificado sair).
- Segredos: `VPS_SSH_KEY` (o mesmo do appet), `CLINIGRAPH_ENV` (opcional), `BACKUP_PASSWORD` (opcional).
- Variáveis opcionais: `VPS_HOST`, `VPS_USER`, `VPS_PORT`, `VPS_DIR`, `DOMINIO`, `EMAIL_CERT`, `PORTA_APP`.

Reaproveitar as chaves do appet (na sua máquina, com `gh auth login`):
```bash
bash deploy/set-keys.sh ../appet/server/.env   # grava CLINIGRAPH_ENV e dispara a publicação
```

## Na VPS (como root)
```bash
clinigraph-admin user:create voce@exemplo.com pesquisador "Pesq. A1"   # primeiro usuário (pede a senha)
bash /opt/clinigraph/deploy/diagnostico.sh     # confere serviço, banco, RLS, proxy, HTTPS, backup e cada IA
bash /opt/clinigraph/deploy/configurar.sh      # assistente de chaves (copia para CLINIGRAPH_ENV se o gh estiver logado)
journalctl -u clinigraph -f                    # logs
clinigraph-restaurar [arquivo.tar.gz]          # restaura banco e arquivos dos casos (pede confirmação)
```
Instalação manual, sem GitHub Actions:
```bash
git clone https://github.com/LACibermedicina/clinigraph /opt/clinigraph
cd /opt/clinigraph && bash deploy/vps-preparar.sh --dominio clinigraph.m3d.pro [--email voce@exemplo.com] [--porta 3200] [--env chaves.env]
```

## Backups
- `/opt/clinigraph/backups/clinigraph-AAAAMMDD-HHMM.tar.gz` (só root): `db.dump`, `storage.tar`, `.env` e `.env.admin`. 14 diários + o primeiro de cada mês por 6 meses.
- `clinigraph-restaurar` faz um backup do estado atual antes e não sobrescreve o `.env` (as senhas atuais continuam valendo).
- Cópia externa (*Actions > Backup externo*): cifrada com `BACKUP_PASSWORD`, guardada 30 dias. Por serem dados de saúde, não roda enquanto o repositório for público, a menos que a variável `PERMITIR_BACKUP_EM_REPO_PUBLICO=true` exista.

## Segurança e LGPD
- Sem HTTPS, não use com dados reais. Os arquivos dos casos não têm cifra própria em disco.
- A VPS é compartilhada com outros apps: uma falha em qualquer um deles pode expor os dados do CliniGraph. Para pacientes reais, considere uma VPS dedicada.
- Revogue chaves que já tenham passado por chat, e-mail ou repositório. Antes de dados reais: parecer do CEP, base legal, contratos com os provedores de IA e RIPD (`docs/LGPD-CHECKLIST.md`).

## Problemas comuns
- **DNS não aponta para a VPS**: o app sobe e o proxy é configurado; o HTTPS sai no próximo push.
- **Portas 80/443 com outro programa** (nem nginx nem Caddy): configure nele `clinigraph.m3d.pro → http://127.0.0.1:<PORT do .env>`.
- **pgvector indisponível**: o script adiciona o repositório oficial do PostgreSQL (PGDG) e tenta de novo.
- **Falha numa migração**: o script para e mostra qual; as já aplicadas são puladas na próxima vez.
