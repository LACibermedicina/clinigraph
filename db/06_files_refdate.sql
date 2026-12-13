-- Data de referencia do documento (primeira data citada), usada para converter datas do texto em Dn e depois reposiciona-las no caso.
alter table case_files add column if not exists ref_date date;
-- O modelo de dados do caso mudou (eventos com data e protocolo com fonte); dados antigos de demonstracao sao descartados.
update cases set data = null where data is not null and not (data ? 'events');
