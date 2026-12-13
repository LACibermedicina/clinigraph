# Publicação em clinigraph.m3d.pro

O CliniGraph usa o mesmo modelo de publicação do **appet**: cada push na `main` do repositório
[`LACibermedicina/clinigraph`](https://github.com/LACibermedicina/clinigraph) roda os testes e publica na VPS
dos apps m3d.pro (padrão `159.223.22.82`) pelo GitHub Actions. Nada é instalado à mão.

## 1. Uma vez só

### DNS
Crie um registro **A**: `clinigraph.m3d.pro → 159.223.22.82` (o mesmo IP do `appet.m3d.pro`).
Se usar Cloudflare, deixe a nuvem **cinza** (sem proxy) até o certificado ser emitido.

### Segredos do repositório (Settings > Secrets and variables > Actions)
| Segredo | Obrigatório | Conteúdo |
|---|---|---|
| `VPS_SSH_KEY` | sim | a mesma chave privada SSH usada no appet (`VPS_SSH_KEY` de lá) |
| `CLINIGRAPH_ENV` | não | chaves no formato `.env`: IA, Agora, e-mail, NCBI. **Pode ser o mesmo conteúdo do `APPET_ENV`**: os nomes do appet são aceitos |
| `BACKUP_PASSWORD` | não | liga o backup externo cifrado (veja a seção 4) |

Variáveis opcionais (aba *Variables*): `VPS_HOST`, `VPS_USER`, `VPS_PORT`, `DOMINIO` (padrão `clinigraph.m3d.pro`), `EMAIL_CERT`.

Para reaproveitar as chaves do appet a partir da sua máquina (`gh auth login` antes):
```bash
bash deploy/set-keys.sh ../appet/server/.env    # envia para CLINIGRAPH_ENV e dispara a publicação
```
O script não envia senhas de banco, JWT, porta nem `PUBLIC_URL` (são da VPS) e ignora linhas vazias.
Chaves de Stripe e outras que o CliniGraph não usa são guardadas, mas não fazem nada.

### Compatibilidade com o `.env` do appet
| appet | CliniGraph |
|---|---|
| `AI_ORDER=claude,gemini,openai,pollinations` | aceito; tem prioridade sobre `AI_PROVIDER_ORDER` quando vem pelo segredo |
| `claude` na ordem | igual a `anthropic` |
| `CLAUDE_MODEL` | aceito no lugar de `ANTHROPIC_MODEL` |
| `GEMINI_FALLBACK_MODELS`, `OPENAI_ALT_*` | aceitos (modelos reserva do Gemini e 2º provedor compatível com OpenAI) |
| `pollinations_free` (anônimo, ligado por padrão no appet) | **desligado** aqui: só com `AI_POLLINATIONS_ANON=true`, por serem dados clínicos |
| `SMTP_*`, `MAIL_FROM`, `ADMIN_EMAILS`, `AGORA_*` | mesmos nomes |

## 2. A cada push na `main`
O workflow **Publicar na VPS** (`.github/workflows/deploy.yml`):
1. roda `npm test` e confere a sintaxe dos scripts;
2. copia o código para `/opt/clinigraph` (rsync; não toca em chaves, banco nem arquivos dos casos);
3. envia `CLINIGRAPH_ENV` (se existir) e roda `scripts/vps-install.sh`, que confere cada etapa (✔ ok, ! aviso, ✘ falha) e falha o workflow se algo der errado.

Pode rodar à mão: *Actions > Publicar na VPS > Run workflow*.

### O que o instalador faz na VPS compartilhada
| Etapa | O que faz | Cuidado com os outros apps |
|---|---|---|
| Node.js | usa o Node do sistema se for ≥ 22; senão instala o Node 24 em `/opt/clinigraph-node` (checagem SHA-256) | o Node do sistema (usado pelo appet) não é trocado |
| PostgreSQL + pgvector | instala se faltar e usa o cluster ativo (detecta a porta) | não reinicia o PostgreSQL |
| Porta | a primeira livre a partir de **3200**, só na 1ª vez; fica gravada | nunca pega porta em uso |
| Banco | banco `clinigraph`, papel `app_user` sem superusuário e sem bypass de RLS, migrações `db/*` com controle | banco separado |
| Serviço | `clinigraph.service` com isolamento (ProtectSystem=strict etc.), só em 127.0.0.1 | — |
| Proxy e HTTPS | usa o nginx (ou Caddy) que já estiver rodando; grava só `clinigraph.conf`; certificado por `certbot --webroot` | não mexe no site padrão nem nos outros sites; se a configuração ficar inválida, restaura a anterior |
| Firewall | se o ufw já estiver ativo, libera SSH, 80 e 443; se estiver desligado, **não liga** (use `--firewall`) | não fecha portas de outros apps |
| Registros de acesso | `/var/log/nginx/clinigraph.access.log`, 190 dias (Marco Civil, art. 15) | — |
| Backup | diário às 03:40: banco, arquivos dos casos e configuração em `/var/backups/clinigraph` (14 diários + 1 por mês por 6 meses) | horário diferente do appet (03:30) |

## 3. Depois da primeira publicação (na VPS, como root)
```bash
clinigraph-admin user:create voce@exemplo.com pesquisador "Pesq. A1"   # pede a senha sem mostrar
bash /opt/clinigraph/deploy/configurar.sh       # assistente de chaves (alternativa ao segredo CLINIGRAPH_ENV)
bash /opt/clinigraph/deploy/diagnostico.sh      # testa cada provedor de IA de verdade
bash /opt/clinigraph/scripts/vps-install.sh --check   # reverifica tudo, sem alterar nada
journalctl -u clinigraph -f                     # logs
```
Se usar o `configurar.sh` e também o segredo `CLINIGRAPH_ENV`, o assistente copia as chaves para o segredo
(com o `gh` logado); senão, o próximo deploy volta aos valores do segredo.

Domínio e HTTPS também podem ser conferidos em *Actions > Verificar domínios*.

## 4. Backups
- Na VPS: `/var/backups/clinigraph/clinigraph-AAAAMMDD-HHMM.tar.gz` (só root), com `db.dump`, `storage.tar` e `etc/`.
- Fora da VPS: o workflow **Backup externo** copia o mais recente todo dia às 04:25, cifra com AES-256 (`BACKUP_PASSWORD`)
  e guarda por 30 dias. Como são dados de saúde, **ele não roda enquanto o repositório for público**, a menos que a variável
  `PERMITIR_BACKUP_EM_REPO_PUBLICO=true` exista. O recomendado é tornar o repositório privado.
- Restaurar (na VPS):
  ```bash
  mkdir /root/rest && tar -xzf /var/backups/clinigraph/clinigraph-AAAAMMDD-HHMM.tar.gz -C /root/rest
  systemctl stop clinigraph
  runuser -u postgres -- pg_restore --clean --if-exists -d clinigraph /root/rest/db.dump
  tar -xf /root/rest/storage.tar -C /var/lib/clinigraph
  systemctl start clinigraph
  ```
  Cópia externa: `openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in ARQUIVO.enc -out backup.tar.gz`.

## 5. Instalação manual (outra VPS, sem GitHub Actions)
```bash
git clone https://github.com/LACibermedicina/clinigraph /root/clinigraph
bash /root/clinigraph/scripts/vps-install.sh --dry-run --domain clinigraph.m3d.pro     # mostra o que faria
bash /root/clinigraph/scripts/vps-install.sh --from /root/clinigraph --domain clinigraph.m3d.pro --email voce@exemplo.com [--env chaves.env]
```
Opções: `--env ARQ`, `--port N` (só na 1ª vez), `--firewall`, `--no-firewall`, `--no-nginx`, `--no-backup`, `--ask-keys`, `--repo URL --branch B`.
`--update` atualiza código, dependências e banco e reinicia; `--check` só verifica.

## 6. Segurança e LGPD
- Sem HTTPS, **não use com dados reais**. O PostgreSQL escuta só em localhost; o papel `clinigraph_admin` (superusuário) fica só em `/etc/clinigraph/admin.env` (root).
- Os arquivos dos casos ficam no disco da VPS sem cifra própria: use disco cifrado ou armazenamento com criptografia em repouso.
- A VPS é compartilhada com outros apps: um problema de segurança em qualquer um deles pode expor os dados do CliniGraph. Para uso com dados reais de pacientes, considere uma VPS dedicada.
- Revogue e substitua qualquer chave que já tenha sido colada em chat, e-mail ou repositório. Antes de usar dados reais: parecer do CEP, base legal por caso, contratos com os provedores de IA e RIPD (ver `docs/LGPD-CHECKLIST.md`).

## 7. Problemas comuns
- **DNS não aponta para a VPS** (ou Cloudflare com proxy laranja): o HTTPS fica para o próximo deploy; o workflow mostra o aviso.
- **Portas 80/443 com outro programa** (nem nginx nem Caddy): configure nele `clinigraph.m3d.pro → http://127.0.0.1:PORTA` (a porta está em `/etc/clinigraph/clinigraph.env`).
- **pgvector indisponível**: o script usa o repositório oficial do PostgreSQL (PGDG); se falhar, instale `postgresql-<versão>-pgvector` e rode de novo.
- **Falha em uma migração**: o script para e mostra qual; corrija e publique de novo (as já aplicadas são puladas).
