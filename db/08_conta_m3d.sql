-- Login central m3d (conta.m3d.pro): quem chega de lá já foi autorizado para o CliniGraph.
-- Cria o usuário local na primeira entrada e mantém o papel igual ao definido no login central.
create or replace function m3d_entrar(e text, papel text, apelido text) returns uuid language plpgsql security definer set search_path=public as $$
declare u uuid; r app_role; g uuid;
begin
  r := case when papel in ('admin','pesquisador','medico','revisor') then papel::app_role else null end;
  select user_id into u from local_users where email = lower(e);
  if u is not null then
    if r is not null then update profiles set role = r where id = u and role <> r; end if;
    return u;
  end if;
  u := gen_random_uuid();
  insert into auth.users(id) values (u);
  insert into profiles(id, role, display_alias) values (u, coalesce(r, 'pesquisador'), left(coalesce(nullif(apelido, ''), split_part(e, '@', 1)), 60));
  -- sem senha local utilizável: só entra pelo login central (o "!" nunca confere com um hash scrypt)
  insert into local_users(user_id, email, pw_hash, must_change) values (u, lower(e), '!', false);
  select id into g from research_groups where name = 'Grupo CliniGraph';
  if g is null then insert into research_groups(name) values ('Grupo CliniGraph') returning id into g; end if;
  insert into group_members values (g, u) on conflict do nothing;
  return u;
end $$;
revoke all on function m3d_entrar(text, text, text) from public;
do $$ begin if exists(select 1 from pg_roles where rolname = 'app_user') then
  grant execute on function m3d_entrar(text, text, text) to app_user;
end if; end $$;
