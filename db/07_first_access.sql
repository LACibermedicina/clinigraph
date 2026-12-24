-- Primeiro acesso: login com a senha padrão só libera a troca de senha (must_change).
alter table local_users add column if not exists must_change boolean not null default false;

drop function if exists local_login_lookup(text);
create function local_login_lookup(e text) returns table(user_id uuid, pw_hash text, must_change boolean) language sql security definer set search_path=public as
$$ select user_id, pw_hash, must_change from local_users where email = lower(e) $$;
revoke all on function local_login_lookup(text) from public;

-- Troca de senha pelo próprio usuário: a API lê o hash atual e grava o novo, sem acesso direto à tabela.
create function local_pw_by_uid(uid uuid) returns table(pw_hash text, must_change boolean) language sql security definer set search_path=public as
$$ select pw_hash, must_change from local_users where user_id = uid $$;
create function local_set_password(uid uuid, h text) returns void language sql security definer set search_path=public as
$$ update local_users set pw_hash = h, must_change = false where user_id = uid $$;
revoke all on function local_pw_by_uid(uuid), local_set_password(uuid, text) from public;

do $$ begin if exists(select 1 from pg_roles where rolname = 'app_user') then
  grant execute on function local_login_lookup(text), local_pw_by_uid(uuid), local_set_password(uuid, text) to app_user;
end if; end $$;
