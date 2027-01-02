-- Disposable CI database only; not a Supabase migration.
create role anon nologin;
create role authenticated nologin;
create schema auth;
create table auth.users(
  id uuid primary key, deleted_at timestamptz, is_anonymous boolean not null default false
);
create table auth.oauth_clients(
  id uuid primary key, deleted_at timestamptz, client_type text not null,
  token_endpoint_auth_method text not null, redirect_uris text not null
);
create table auth.sessions(
  id uuid primary key, user_id uuid not null references auth.users(id),
  oauth_client_id uuid references auth.oauth_clients(id), not_after timestamptz
);
insert into auth.oauth_clients(id,client_type,token_endpoint_auth_method,redirect_uris) values
 ('3bee197a-a755-40b8-aee8-c755012e040e','public','none','https://miau-conta.vercel.app/callback/miau-viagens'),
 ('99999999-0000-4000-8000-000000000001','public','none','https://example.invalid/other-app');
insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003'),
 ('10000000-0000-4000-8000-000000000004');
insert into auth.sessions(id,user_id,oauth_client_id)
select ('50000000-0000-4000-8000-'||right(id::text,12))::uuid,id,'3bee197a-a755-40b8-aee8-c755012e040e' from auth.users;
insert into auth.sessions(id,user_id,oauth_client_id) values
 ('60000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','99999999-0000-4000-8000-000000000001');
insert into auth.sessions(id,user_id,oauth_client_id,not_after) values
 ('70000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','3bee197a-a755-40b8-aee8-c755012e040e',now()-interval '1 hour');
create function auth.jwt() returns jsonb language sql stable as $$
 select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb;
$$;
create function auth.uid() returns uuid language sql stable as $$
 select (auth.jwt()->>'sub')::uuid;
$$;
-- Test claims simulate the already verified JWT claims that PostgREST sets.
-- No signing keys or production tokens involved.
create function auth.test_as(
  uid uuid,
  client uuid default '3bee197a-a755-40b8-aee8-c755012e040e',
  sid uuid default null
) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object(
   'role','authenticated','sub',uid::text,'client_id',client::text,
   'session_id',coalesce(sid,('50000000-0000-4000-8000-'||right(uid::text,12))::uuid)::text
 )::text,true);
$$;
grant usage on schema auth to authenticated,anon;
grant execute on function auth.uid(), auth.jwt(), auth.test_as(uuid,uuid,uuid) to authenticated,anon;
