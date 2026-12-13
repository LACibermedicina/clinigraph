-- Notificacoes da equipe, respostas rapidas, preferencias da interface e login local (AUTH_MODE=local).
create table notifications(id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles on delete cascade,
  kind text not null check(kind in ('team','system')), from_user uuid references profiles on delete set null, from_alias text not null,
  group_id uuid references research_groups on delete set null, case_id uuid references cases on delete set null,
  body text not null, action jsonb, reply_to uuid references notifications on delete set null, read_at timestamptz, created_at timestamptz default now());
create index on notifications(user_id, created_at desc);
create table notification_replies(id uuid primary key default gen_random_uuid(), notification_id uuid not null references notifications on delete cascade,
  user_id uuid not null references profiles, body text not null, created_at timestamptz default now());
create table user_prefs(user_id uuid primary key references profiles on delete cascade, prefs jsonb not null default '{}', updated_at timestamptz default now());
create table local_users(user_id uuid primary key references profiles on delete cascade, email text unique not null, pw_hash text not null);

create function shares_group(uid uuid) returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from group_members a join group_members b on a.group_id=b.group_id where a.user_id=auth.uid() and b.user_id=uid) $$;
-- Hash de senha so e lido por esta funcao; a tabela local_users nao e acessivel ao papel da API.
create function local_login_lookup(e text) returns table(user_id uuid, pw_hash text) language sql security definer set search_path=public as
$$ select user_id, pw_hash from local_users where email = lower(e) $$;
revoke all on function local_login_lookup(text) from public;

alter table notifications enable row level security; alter table notification_replies enable row level security; alter table user_prefs enable row level security;
create policy notif_read on notifications for select using (user_id = auth.uid());
create policy notif_mark on notifications for update using (user_id = auth.uid()) with check (user_id = auth.uid());
-- Mensagem de equipe so pode ser enviada a quem divide grupo com o remetente.
create policy notif_team_send on notifications for insert with check (kind = 'team' and from_user = auth.uid() and shares_group(user_id));
create policy reply_own on notification_replies for all using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy prefs_own on user_prefs for all using (user_id = auth.uid()) with check (user_id = auth.uid());

do $$ begin if exists(select 1 from pg_roles where rolname = 'app_user') then
  grant select, insert, update on notifications, user_prefs to app_user; grant select, insert on notification_replies to app_user;
  grant execute on function shares_group(uuid), local_login_lookup(text) to app_user;
end if; end $$;
