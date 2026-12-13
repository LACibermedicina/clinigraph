#!/bin/bash
# Cria o papel da aplicacao SEM superuser, para o RLS valer de fato. Idempotente.
set -e
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<SQL
do \$\$ begin
  if not exists (select from pg_roles where rolname = 'app_user') then
    create role app_user login password '${APP_DB_PASSWORD}' nosuperuser nobypassrls;
  else
    alter role app_user with login password '${APP_DB_PASSWORD}' nosuperuser nobypassrls;
  end if;
end \$\$;
grant usage on schema public, auth to app_user;
grant select on profiles, research_groups, group_members, protocols to app_user;
grant select, insert, update, delete on cases, timeline_events, documents, graph_nodes, graph_edges, refs, manuscripts, meeting_transcripts to app_user;
grant select, insert, update on consent_records to app_user;
grant select, insert on audit_log to app_user;
grant usage on all sequences in schema public to app_user;
grant execute on function auth.uid(), is_group_member(uuid), is_case_member(uuid) to app_user;
SQL
