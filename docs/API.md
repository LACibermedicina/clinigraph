# API (todas as rotas exceto /api/health exigem `Authorization: Bearer <JWT>`)
| Metodo e rota | Corpo | Resultado |
|---|---|---|
| GET `/api/health` | - | `{ok:true}` |
| POST `/api/cases` | `group_id, legal_basis, ethics_approval?, summary?` | `{id, code}` (ex.: CASO-000123); resumo desidentificado |
| GET `/api/cases/:id` | - | caso, eventos, nos e arestas do grafo (registra leitura na auditoria) |
| POST `/api/cases/:id/events` | `day_offset, kind, title?, text?, ref_date?` | evento + contagem de redacoes; datas viram D0, D1... |
| POST `/api/cases/:id/analyze` | `prompt` | resposta da IA, provedor usado e aviso |
| GET `/api/literature?q=` | - | `{pubmed:[...], trials:[...]}` |
| POST `/api/agora/token` | `case_id` | `{appId, channel, token, expiresAt}` (so membros do caso) |
| POST `/api/cases/:id/transcripts` | `text` | transcricao mascarada gravada |
| POST `/api/consents` | `case_id, professional_id, scope?` | solicitacao pendente de mencao |
| POST `/api/consents/:id/grant` / `/revoke` | - | somente o proprio profissional |

Exemplo:
```bash
curl -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"group_id":"<group_id>","legal_basis":"Art. 11, II, c (pesquisa) com CEP"}' http://localhost:3000/api/cases
```
Kinds validos: `evento`, `exame`, `laudo`, `conduta`. Limite: 120 requisicoes/min por IP.
