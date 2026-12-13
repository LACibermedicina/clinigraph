-- Drive privado por usuario, em pasta fixa vinculada ao caso (a pasta e derivada do codigo do caso; nao ha rota para muda-la).
create table case_files(id uuid primary key default gen_random_uuid(), case_id uuid not null references cases on delete cascade,
  owner_id uuid not null references profiles on delete cascade, name text not null, mime text not null, size int not null,
  transcript text, status text not null default 'sem_transcricao' check(status in ('transcrito','sem_transcricao','falhou')),
  note text not null default '', created_at timestamptz default now());
create index on case_files(case_id, owner_id);
alter table case_files enable row level security;
create policy files_own on case_files for all using (owner_id = auth.uid() and is_case_member(case_id)) with check (owner_id = auth.uid() and is_case_member(case_id));
do $$ begin if exists(select 1 from pg_roles where rolname = 'app_user') then
  grant select, insert, update, delete on case_files to app_user; end if; end $$;
