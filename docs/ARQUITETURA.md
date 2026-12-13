# Arquitetura
```
Navegador (web/index.html, Three.js)
   | HTTPS + JWT
Servidor Node (server/index.js)
   |-- deid.js: remove identificadores na entrada e antes de enviar a qualquer IA
   |-- ai-router.js: Claude -> Gemini -> OpenAI (timeout 20 s, sem chave = pula)
   |-- Agora: token RTC gerado aqui (App Certificate nunca vai ao navegador)
   |-- PubMed / ClinicalTrials.gov (APIs oficiais, preferidas a scraping)
   '-- Postgres (RLS por grupo, auditoria imutavel, pgvector para busca semantica)
```
Decisoes: (1) RLS no banco e a barreira principal; a API repassa o `sub` do JWT por transacao. (2) A API conecta com papel
sem superuser. (3) O codigo do caso e gerado pelo banco; nome do paciente nunca e armazenado. (4) Datas exatas viram
deslocamentos relativos a D0. (5) Mencoes a medicos exigem registro em `consent_records` concedido pelo proprio profissional.
Recomendado em producao: hospedar Three.js localmente (hoje vem do cdnjs), TLS, backups criptografados, retencao definida e
monitoramento dos logs de auditoria.
