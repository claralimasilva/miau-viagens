create role service_role nologin;
create schema miau_oauth_private;
create table miau_oauth_private.clients(client_id uuid primary key,app_id text not null,enabled boolean not null);
insert into miau_oauth_private.clients values('3bee197a-a755-40b8-aee8-c755012e040e','miau-viagens',true);
create table auth.oauth_consents(client_id uuid not null,user_id uuid not null,revoked_at timestamptz,primary key(client_id,user_id));
insert into auth.oauth_consents select '3bee197a-a755-40b8-aee8-c755012e040e',id,null from auth.users;
create function miau_oauth_private.app_allowed(text) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from miau_oauth_private.clients c join auth.oauth_consents a on a.client_id=c.client_id
 where c.enabled and c.app_id=$1 and a.user_id=auth.uid() and a.revoked_at is null and c.client_id::text=auth.jwt()->>'client_id')
$$;
create function miau_oauth_private.pre_request() returns void language plpgsql set search_path='' as $$
declare route text:=current_setting('request.path',true);
begin
 if auth.jwt()->>'client_id' = '3bee197a-a755-40b8-aee8-c755012e040e' then
    if route='/rpc/viagens_cover_authorized'
       and current_setting('request.method',true)='POST'
       and auth.uid() is not null
       and auth.jwt()->>'role'='authenticated'
       and miau_oauth_private.app_allowed('miau-viagens') then return; end if;
    raise insufficient_privilege using message='OAuth app access not allowed';
 end if;
end $$;
grant usage on schema miau_oauth_private to authenticated;
grant execute on all functions in schema miau_oauth_private to authenticated;
