-- Conteudo de trabalho de cada caso (etapas, rotas, exames, serie funcional, manuscrito), validado e desidentificado pela API.
alter table cases add column if not exists data jsonb;
