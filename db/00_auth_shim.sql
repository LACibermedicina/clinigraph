-- SOMENTE para Postgres local (Docker). No Supabase o schema "auth" ja existe: NAO execute este arquivo la.
create schema if not exists auth;
create table if not exists auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as
$$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
