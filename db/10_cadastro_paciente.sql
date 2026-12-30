-- Cadastro de pacientes pela tela de login. Cada paciente ganha um grupo só dele ("Meu histórico"),
-- então a RLS já existente garante que ninguém mais vê os casos que ele registrar.
alter table local_users add column if not exists consentimento_em timestamptz;

create or replace function paciente_cadastrar(e text, h text, apelido text) returns uuid language plpgsql security definer set search_path=public as $$
declare u uuid; g uuid;
begin
  if exists(select 1 from local_users where email = lower(e)) then return null; end if;
  u := gen_random_uuid();
  insert into auth.users(id) values (u);
  insert into profiles(id, role, display_alias) values (u, 'paciente', left(coalesce(nullif(trim(apelido), ''), split_part(e, '@', 1)), 60));
  insert into local_users(user_id, email, pw_hash, must_change, consentimento_em) values (u, lower(e), h, false, now());
  insert into research_groups(name) values ('Meu histórico') returning id into g;
  insert into group_members values (g, u);
  insert into audit_log(user_id, action, table_name, row_id) values (u, 'cadastro_paciente', 'profiles', u);
  return u;
end $$;
revoke all on function paciente_cadastrar(text, text, text) from public;
do $$ begin if exists(select 1 from pg_roles where rolname = 'app_user') then
  grant execute on function paciente_cadastrar(text, text, text) to app_user;
end if; end $$;
