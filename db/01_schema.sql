-- CliniGraph 3D · schema PostgreSQL 15+ (local ou Supabase). Dados de saude = sensiveis (LGPD art. 11).
create extension if not exists pgcrypto;
create extension if not exists vector;
create type app_role as enum ('admin','pesquisador','medico','revisor');
create sequence case_seq;

create table profiles(id uuid primary key references auth.users, role app_role not null default 'pesquisador', display_alias text not null);
create table research_groups(id uuid primary key default gen_random_uuid(), name text not null, ethics_protocol text);
create table group_members(group_id uuid references research_groups on delete cascade, user_id uuid references profiles on delete cascade, primary key(group_id,user_id));
create table cases(id uuid primary key default gen_random_uuid(),
  code text unique not null default ('CASO-' || lpad(nextval('case_seq')::text, 6, '0')),
  group_id uuid not null references research_groups, avatar jsonb, summary_anon text,
  legal_basis text not null, ethics_approval text, created_by uuid references profiles, created_at timestamptz default now());
create table timeline_events(id uuid primary key default gen_random_uuid(), case_id uuid not null references cases on delete cascade,
  day_offset int not null, kind text check(kind in ('evento','exame','laudo','conduta')), title text, payload jsonb);
create table documents(id uuid primary key default gen_random_uuid(), case_id uuid not null references cases on delete cascade,
  event_id uuid references timeline_events, day_offset int, storage_path text, extracted jsonb, deidentified boolean not null default false);
create table graph_nodes(id uuid primary key default gen_random_uuid(), case_id uuid not null references cases on delete cascade,
  type text check(type in ('evento','exame','hipotese','conduta','desfecho')), label text, day_offset int, probability numeric,
  is_hypothetical boolean default false, evidence jsonb);
create table graph_edges(id uuid primary key default gen_random_uuid(), case_id uuid not null references cases on delete cascade,
  src uuid references graph_nodes on delete cascade, dst uuid references graph_nodes on delete cascade, relation text, weight numeric);
create table protocols(id uuid primary key default gen_random_uuid(), name text, issuer text, version text, validated boolean default true, body jsonb);
create table refs(id uuid primary key default gen_random_uuid(), group_id uuid references research_groups, doi text, pmid text, title text, bibtex text, embedding vector(768));
create table manuscripts(id uuid primary key default gen_random_uuid(), group_id uuid references research_groups, title text, kind text, content jsonb);
create table meeting_transcripts(id uuid primary key default gen_random_uuid(), case_id uuid not null references cases on delete cascade,
  text_masked text, summary text, created_at timestamptz default now());
create table consent_records(id uuid primary key default gen_random_uuid(), case_id uuid not null references cases on delete cascade,
  professional_id uuid not null references profiles, scope text, requested_at timestamptz default now(), granted_at timestamptz, revoked_at timestamptz);
create table audit_log(id bigserial primary key, user_id uuid, action text, table_name text, row_id uuid, at timestamptz default now());

-- Auditoria imutavel: o trigger bloqueia UPDATE/DELETE para qualquer papel.
create function audit_immutable() returns trigger language plpgsql as $$ begin raise exception 'audit_log e imutavel'; end $$;
create trigger audit_no_change before update or delete on audit_log for each row execute function audit_immutable();

-- Funcoes de pertencimento (security definer evita recursao de RLS).
create function is_group_member(gid uuid) returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from group_members where group_id=gid and user_id=auth.uid()) $$;
create function is_case_member(cid uuid) returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from cases c join group_members m on m.group_id=c.group_id where c.id=cid and m.user_id=auth.uid()) $$;

-- RLS: tudo restrito a membros do grupo do caso.
alter table cases enable row level security;
create policy cases_rw on cases for all using (is_group_member(group_id)) with check (is_group_member(group_id));
do $$ declare t text; begin
  foreach t in array array['timeline_events','documents','graph_nodes','graph_edges','meeting_transcripts'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy %I on %I for all using (is_case_member(case_id)) with check (is_case_member(case_id))', t||'_rw', t);
  end loop;
  foreach t in array array['refs','manuscripts'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy %I on %I for all using (is_group_member(group_id)) with check (is_group_member(group_id))', t||'_rw', t);
  end loop;
end $$;
-- Consentimentos: membros do caso solicitam e leem; so o proprio profissional concede ou revoga.
alter table consent_records enable row level security;
create policy consent_read on consent_records for select using (is_case_member(case_id) or professional_id=auth.uid());
create policy consent_request on consent_records for insert with check (is_case_member(case_id) and granted_at is null);
create policy consent_own on consent_records for update using (professional_id=auth.uid()) with check (professional_id=auth.uid());
alter table audit_log enable row level security;
create policy audit_insert on audit_log for insert with check (user_id=auth.uid());
create policy audit_admin_read on audit_log for select using (exists(select 1 from profiles where id=auth.uid() and role='admin'));
