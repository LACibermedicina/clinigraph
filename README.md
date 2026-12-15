# CliniGraph 3D · m3d.pro

Plataforma de gestao de casos clinicos, estudos e pesquisa em saude, com linha do tempo do paciente, grafos 3D de decisao
(hipoteses, condutas e desfechos), busca bibliografica, grupo de pesquisa por video e conformidade com a LGPD.

> **Apoio a decisao, nao diagnostico.** Toda saida de IA exige revisao por profissional de saude.
> Dependendo do uso clinico, o software pode ser enquadrado como SaMD pela ANVISA (RDC 657/2022). Consulte o regulatorio.

## Conteudo do pacote
| Caminho | Funcao |
|---|---|
| `legacy/` | Prototipos antigos com dados ficticios (nao servidos; nao usar em producao) |
| `.github/workflows/` | CI (Node 22 e 24, varredura de credenciais), release com .zip, **publicação automática na VPS a cada push na `main`**, backup externo cifrado e verificação do domínio |
| `deploy/` | mesmo modelo do appet: `vps-preparar.sh` (instala/atualiza na VPS), `clinigraph.service`, `clinigraph-backup.sh` e `clinigraph-restaurar.sh`, `clinigraph-admin.sh`, `set-keys.sh` (segredo `CLINIGRAPH_ENV`), `configurar.sh` (assistente de chaves), `diagnostico.sh` (confere tudo e testa cada IA) |
| `web/macos.html` | Interface simplificada estilo macOS: janelas (fechar, minimizar, ampliar, arrastar), dock com icones low poly, prompt unico com IA e mapa em 4 formatos (fluxograma, mapa mental, grafico, 3D simples). Acesse em `/macos.html` |
| `server/` | API Node/Express: casos, eventos, analise por IA, literatura, Agora, consentimentos |
| `server/deid.js` | Remocao de identificadores (CPF, CNS, e-mail, telefone, nomes, datas -> D0, D1...) |
| `server/ai-router.js` | Failsafe de IA: Claude -> Gemini -> OpenAI -> Pollinations, com timeout e desidentificacao previa |
| `db/` | Schema Postgres com RLS, auditoria imutavel, consentimentos; shim e papeis para uso local |
| `scripts/` | `github-setup.sh` (publicar no GitHub), `install.sh` (desenvolvimento local com Docker), `create-user.js`, `seed-demo.js` (mensagens de teste) |
| `docs/` | Arquitetura, API e checklist LGPD |
| `Dockerfile`, `docker-compose.yml` | Banco local (pgvector) e app em container |

## Publicacao (clinigraph.m3d.pro)
Mesmo modelo do appet: push na `main` -> testes -> GitHub Actions copia o codigo para a VPS dos apps m3d.pro e roda `deploy/vps-preparar.sh`
(`/opt/clinigraph`, porta propria a partir de 3200, PostgreSQL com pgvector, nginx existente com `clinigraph.m3d.pro.conf` e HTTPS, backup diario), sem mexer nos outros apps.
Precisa do DNS `clinigraph.m3d.pro -> 159.223.22.82` e do segredo `VPS_SSH_KEY`; as chaves vao no segredo `CLINIGRAPH_ENV`, que aceita o mesmo
conteudo do `.env` do appet (`bash deploy/set-keys.sh ../appet/server/.env`). Passo a passo em [`docs/DEPLOY.md`](docs/DEPLOY.md).

## Instalacao rapida de desenvolvimento (Linux, macOS ou WSL)
Requisitos: Node.js 22+ e Docker (opcional, para o banco local).
```bash
unzip clinigraph3d-pacote.zip && cd clinigraph3d
./scripts/install.sh        # cria .env com segredos locais, instala dependencias, sobe o banco, roda testes
# edite .env e preencha as chaves NOVAS (IA, Agora) - somente la
npm run user:create -- voce@exemplo.com 'SenhaForte#1' pesquisador "Pesq. A1"   # cria usuario com login local
npm run seed:demo -- voce@exemplo.com            # colegas e notificacoes de exemplo (opcional)
npm run dev                 # http://localhost:3000
```
App em container: `docker compose --profile full up -d --build`.

## Usando Supabase em vez do Postgres local
1. Execute **apenas** `db/01_schema.sql` no SQL Editor (o schema `auth` ja existe; nao rode `00_auth_shim.sql` nem `02_local_roles.sh`).
2. Aponte `DATABASE_URL` para um papel sem `BYPASSRLS` (nao use a service role na API de pacientes).
3. Use `JWT_SECRET` com o segredo JWT do projeto. Projetos com chaves assimetricas exigem trocar `jwtVerify` por validacao via JWKS em `server/index.js`.

## Login, notificacoes e preferencias (interface `/macos.html`)
- Com o servidor no ar, a tela detecta a API e mostra o login (`POST /api/auth/login`, senha com scrypt, 10 tentativas por 15 min, token de 8 h na `sessionStorage`). Sem a API (por exemplo, a versao publicada como demonstracao), ela abre em modo demonstracao.
- `GET /api/me` (perfil e grupos), `GET /api/notifications`, `POST /api/notifications/read-all`, `POST /api/notifications/:id/reply` (resposta rapida, texto desidentificado, vira notificacao para o remetente) e preferencias usam `PUT /api/prefs` (posicao e estado da barra de icones).
- Mensagens de equipe so chegam a quem divide grupo com o remetente (RLS). Apenas alias aparece; nomes exigem consentimento.
- `AUTH_MODE=local` ativa o login proprio. Com Supabase Auth, deixe desativado e envie o JWT do Supabase.
- Os arquivos `db/*.sql` rodam em ordem; o `03_notifications.sql` cria as tabelas novas.

## Identidade visual
- A logomarca "M" facetado do m3d.pro foi vetorizada a partir da imagem enviada (`web/logo.svg`) e vira o icone-base: favicon, lado esquerdo da barra de menu, icone da barra recolhida e tela inicial. Nao e o arquivo oficial: se tiver o SVG original, substitua os poligonos de `LG` em `web/macos.html` e o `logo.svg`.
- O fundo e uma paisagem low poly gerada em codigo (ceu facetado, montanhas e uma rede de nos), com versao clara e escura; nao usa imagens externas.
- A barra de icones e o prompt sempre abrem centralizados; arrastar vale so durante a sessao e o item Janela > Centralizar icones e prompt os traz de volta. A barra recolhe com dois cliques no pegador (⠿) e volta com um clique no icone.
- A barra de menus segue o macOS: app e menus a esquerda, status a direita; um clique abre, passar o mouse troca de menu, setas navegam e Esc fecha.

## Drive do caso, notas e rotulos
- **Arquivos** (`POST /api/cases/:id/files?name=`, corpo = bytes): PDF, PNG, JPEG, WEBP, **DOCX e PPTX** (tipo verificado pelo conteudo), ate 10 MB. DOCX e PPTX tem o texto extraido no proprio servidor, sem enviar a terceiros, e ficam como `transcrito`. **DOC e PPT antigos** so sao aceitos se `SOFFICE_BIN` apontar para o LibreOffice (conversao para DOCX/PPTX; nao testada); sem ele, salve como DOCX/PPTX. Ficam no drive privado do usuario em `STORAGE_DIR/<usuario>/<codigo-do-caso>/`; a pasta e fixa e nao ha rota para move-la. Ha `GET /api/cases/:id/files`, `GET /api/files/:id/download`, `PUT /api/files/:id/note` (anotacao do arquivo) e `DELETE /api/files/:id`. Migracao: `db/04_files.sql`.
- **Transcricao**: desligada por padrao. Com `ALLOW_AI_FILE_TRANSCRIPTION=true`, o arquivo original e enviado a IA (Claude, Gemini ou OpenAI so imagem) e o texto retornado e desidentificado antes de gravar. Atencao LGPD: o original pode ter nome e documentos; exija DPA e base legal, e cifre o disco ou use armazenamento com criptografia em repouso.
- **Rotulo personalizado do caso, notas rapidas e posicao do prompt e da barra** vao em `PUT /api/prefs` (`labels`, `notes`, `prompt`, `dock`). O codigo do caso (CASO-000123) e fixo; o rotulo e opcional e passa pela desidentificacao.
- `GET /api/cases` lista os casos do usuario (a interface usa o mais recente).

## Casos como icones da mesa
- Cada caso criado aparece como um icone no desktop (codigo fixo CASO-xxxxxx e rotulo opcional). O sistema abre **sem nenhum caso e sem conteudo de exemplo**: dois cliques no icone abrem o caso e o tornam ativo. Com um caso ativo, prompt, janelas e arquivos operam so sobre ele; para trabalhar em outro, use **✕ Fechar caso**.
- Caso > Novo caso clinico cria o caso (com servidor, pede grupo e base legal: `POST /api/cases`). Casos novos nascem **vazios**.

## Dados do caso: so o que vem do usuario ou de fonte
Nada e criado so para ilustrar. Linha do tempo, mapa (fluxograma, mapa mental, 3D), grafico, detalhes e exames so passam a existir quando ha dados:
- **Eventos** (`+ Evento`, prompt ou arquivo): data valida + titulo, com descricao e medida opcionais. Cada evento guarda a origem (usuario, prompt ou arquivo).
- **Protocolo associado** (`Associar protocolo`, prompt ou arquivo): exige nome, **fonte** e etapas com prazo. E ele que define a linha esperada para o futuro; sem protocolo, nada e projetado. Cada etapa fica *cumprida* (ha evento vinculado), *sem registro* (prazo vencido) ou *prevista*. Probabilidades so aparecem se a fonte as informar; o sistema nao as calcula nem inventa.
- **Graficos** so para medidas numericas com 2 ou mais registros. O **mapa mental** so tem grupos que existem (Eventos, Protocolo, Medidas); clicar em um item mostra os dados dele, os itens relacionados e o trecho da fonte, e **Explicar com IA** gera uma explicacao educativa so sob demanda, marcada para revisao profissional.
- **Datas**: a data de cada evento fica no registro do caso (necessaria para ordenar a linha do tempo, protegida por RLS). Para a IA e em textos livres, datas viram **Dn** (dias apos D0, a primeira data do caso). O servidor valida e desidentifica tudo em `PUT /api/cases/:id/data`. Migracoes: `db/05_case_data.sql` e `db/06_files_refdate.sql` (descarta dados antigos de demonstracao).

## Converter o conteudo de um arquivo em dados do caso
- Ao soltar um arquivo no prompt (PDF, imagem, DOCX, PPTX), o texto e lido, as datas viram Dn relativas a **data de referencia do documento** (a primeira data citada nele) e a IA propoe eventos e protocolo (`POST /api/files/:id/extract`). Eventos so entram se o documento trouxer data; protocolo so se descrever etapas e prazos, com fonte. **Nada e aplicado sem confirmacao** (*Aplicar ao caso* ou *Descartar*), e depois ha *Desfazer*. Revise sempre: a extracao pode errar.
- LGPD: o texto e desidentificado antes de ser guardado e de ir a IA; o arquivo original continua como veio no drive privado, e imagens/PDF enviados para OCR vao inteiros ao provedor (`ALLOW_AI_FILE_TRANSCRIPTION`).

## Credenciais (regras)
- Chaves ficam **somente** no `.env` do servidor ou em cofre de segredos (Doppler, Vault, Supabase secrets). `.env` esta no `.gitignore`.
- Chaves que ja foram coladas em chat, e-mail ou repositorio devem ser **revogadas e substituidas** antes do uso.
- O navegador nunca recebe chaves: ele chama `/api/*` e o servidor roteia entre os provedores.
- Ordem do failsafe: `AI_PROVIDER_ORDER=anthropic,gemini,openai,pollinations` (ou `AI_ORDER=claude,...`, como no appet). Provedores sem chave sao pulados. Tambem ha `openai_alt` e `pollinations_free` (anonimo, so com `AI_POLLINATIONS_ANON=true`).
- `GET /api/health` informa so se ha IA e video configurados (`{"ok":true,"ai":true,"video":false}`), sem revelar chaves.

## Testes
`npm test` roda os testes unitarios (desidentificacao, arquivos, extracao e failsafe de IA com chamadas simuladas, inclusive os nomes do `.env` do appet). Nao ha testes de integracao com banco ou provedores reais.

## Estado atual e proximos passos
Implementado: interface macOS (`web/macos.html`) com casos como icones, eventos e protocolo com fonte, linha do tempo, mapa (fluxograma, mapa mental, grafico, 3D), arquivos (PDF, imagem, DOCX, PPTX) com conversao em dados do caso, notas rapidas, notificacoes e login; API com RLS no banco; failsafe de IA; instalacao automatica em VPS.
Os modulos de **cards com @mencoes** e a bancada de manuscrito completa (citacoes, BibTeX, checklist CARE) existem apenas nos prototipos de `legacy/index.html`, com dados ficticios; ainda nao foram portados para a interface atual.
Ainda nao implementado: videoconferencia (Agora) e transcricao de audio na interface, verificacao automatica de protocolos, importacao RIS, recuperacao de senha.
Antes de uso com dados reais: parecer de CEP/CONEP, base legal por caso, DPA com cada provedor de IA, RIPD, HTTPS, disco cifrado e revisao de seguranca. A desidentificacao por regex e uma camada de protecao, nao garantia de anonimizacao.
