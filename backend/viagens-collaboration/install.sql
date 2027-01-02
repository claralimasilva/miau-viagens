-- Review and run only in an authorized Supabase environment. Never expose this schema.
begin;
-- Fail on collisions rather than attaching privileges to pre-existing objects.
-- This public OAuth client ID is scoped to Miau Viagens and is not a secret.
do $$
begin
 if not exists (
   select 1 from auth.oauth_clients
   where id='3bee197a-a755-40b8-aee8-c755012e040e'::uuid
     and deleted_at is null and client_type::text='public'
     and token_endpoint_auth_method::text='none'
     and redirect_uris::text='https://miau-conta.vercel.app/callback/miau-viagens'
 ) then
   raise exception 'configured Miau Viagens OAuth client not found';
 end if;
end;
$$;
create schema viagens_collab;
revoke all on schema viagens_collab from public, anon, authenticated;
grant usage on schema viagens_collab to authenticated;
create table viagens_collab.groups (
 id uuid primary key, owner_id uuid not null references auth.users(id) on delete cascade,
 title text not null check (char_length(title) between 1 and 120),
 revision integer not null default 0 check(revision>=0),
 items jsonb not null default '[]'::jsonb
   check(jsonb_typeof(items)='array' and jsonb_array_length(items)<=200 and octet_length(items::text)<=120000),
 -- Only two distinct latest editing actors are needed to compute a durable
 -- "changed by another participant" watermark for any member. Neither ID
 -- is exposed by the RPC. User deletion clears its ID but keeps the revision.
 latest_editor uuid references auth.users(id) on delete set null,
 latest_editor_revision integer not null default 0 check (latest_editor_revision between 0 and revision),
 previous_editor uuid references auth.users(id) on delete set null,
 previous_editor_revision integer not null default 0 check (previous_editor_revision between 0 and latest_editor_revision)
);
create index collab_groups_owner on viagens_collab.groups(owner_id);
-- Tombstones fence delayed create retries without retaining group/owner data.
-- A deleted UUID is not reusable for 30 days. Capacity accounting on creates
-- bounds tombstones to 1024 plus at most the 256 groups already allocated.
create table viagens_collab.deleted_groups (
 digest bytea primary key check(octet_length(digest)=32),
 expires timestamptz not null
);
create index collab_deleted_groups_expires on viagens_collab.deleted_groups(expires);
create table viagens_collab.members (
 group_id uuid not null references viagens_collab.groups(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 role text not null check(role in ('editor','viewer')),
 name text not null check(char_length(name) between 1 and 80),
 primary key(group_id,user_id)
);
create index collab_members_user on viagens_collab.members(user_id);
create table viagens_collab.invites (
 group_id uuid not null references viagens_collab.groups(id) on delete cascade,
 digest bytea primary key check(octet_length(digest)=32), role text not null check(role in ('editor','viewer')),
 expires timestamptz not null
);
create table viagens_collab.receipts (
 group_id uuid not null references viagens_collab.groups(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 operation uuid not null, revision integer not null check(revision>0), digest bytea not null check(octet_length(digest)=32),
 primary key(group_id,user_id,operation)
);
create index collab_invites_group on viagens_collab.invites(group_id);
create index collab_receipts_revision on viagens_collab.receipts(group_id,revision);
alter table viagens_collab.groups enable row level security;
alter table viagens_collab.deleted_groups enable row level security;
alter table viagens_collab.members enable row level security;
alter table viagens_collab.invites enable row level security;
alter table viagens_collab.receipts enable row level security;
-- Deny direct access, even if the schema is accidentally exposed.
revoke all on all tables in schema viagens_collab from public, anon, authenticated;

create function viagens_collab.dispatch(action text, args jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
 u uuid := auth.uid();
 claims jsonb := auth.jwt();
 app_client constant uuid := '3bee197a-a755-40b8-aee8-c755012e040e'::uuid;
 session_uuid uuid;
 changed boolean;
 g uuid; target uuid; op uuid; code text; role_name text; display_name text;
 row_group viagens_collab.groups%rowtype;
 inv viagens_collab.invites%rowtype;
 receipt viagens_collab.receipts%rowtype;
 proposed jsonb; item jsonb; result jsonb;
begin
 -- Authenticated means any account in the shared Supabase project. The
 -- signed token must also belong to the dedicated Viagens OAuth client and
 -- a still-existing session for the same user/client. No service key in app.
 if u is null or (claims->>'role') is distinct from 'authenticated'
    or (claims->>'client_id') is distinct from app_client::text
    or coalesce(claims->>'session_id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' then
   raise insufficient_privilege;
 end if;
 session_uuid := (claims->>'session_id')::uuid;
 if not exists (
   select 1 from auth.sessions s
   join auth.users usr on usr.id=s.user_id
   join auth.oauth_clients client on client.id=s.oauth_client_id
   where s.id=session_uuid and s.user_id=u and s.oauth_client_id=app_client
     and (s.not_after is null or s.not_after>statement_timestamp())
     and usr.deleted_at is null and usr.is_anonymous=false and client.deleted_at is null
 ) then
   raise insufficient_privilege;
 end if;
 if action is null or action not in ('list','create','join','get','invite','cancel_invites','revoke','leave','delete','push') then
   raise exception 'unknown action' using errcode='22023';
 end if;
 if args is null or jsonb_typeof(args) <> 'object' or octet_length(args::text)>160000 then
   raise exception 'invalid request' using errcode='22023';
 end if;
 if action='list' then
   return jsonb_build_object('groups',coalesce((
     select jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'role',
       case when a.owner_id=u then 'owner' else m.role end,
       'revision',a.revision,'peerRevision',
       case when a.latest_editor is distinct from u then a.latest_editor_revision
            else a.previous_editor_revision end) order by a.title,a.id)
     from viagens_collab.groups a left join viagens_collab.members m
       on m.group_id=a.id and m.user_id=u
     where a.owner_id=u or m.user_id=u
   ),'[]'::jsonb));
 end if;
 if action='create' then
   g := (args->>'id')::uuid;
   if g is null or jsonb_typeof(args->'title') is distinct from 'string' or char_length(btrim(coalesce(args->>'title',''))) not between 1 and 120 then
     raise exception 'invalid group' using errcode='22023';
   end if;
   perform pg_advisory_xact_lock(hashtextextended(u::text,10));
   -- Single account lock covers both create and join. A total of 50 group
   -- memberships, including owned groups, matches the local queue budget.
   if ((select count(*) from viagens_collab.groups where owner_id=u)>=30
       or ((select count(*) from viagens_collab.groups where owner_id=u)
          +(select count(*) from viagens_collab.members where user_id=u))>=50)
      and not exists(select 1 from viagens_collab.groups where id=g and owner_id=u) then
     raise exception 'group limit' using errcode='22023';
   end if;
   if not exists(select 1 from viagens_collab.groups where id=g) then
     -- Project-wide pool prevents many individually valid accounts from
     -- consuming unbounded shared database storage. Only new groups need it.
     perform pg_advisory_xact_lock(hashtextextended('miau-viagens-collab:group-pool-v1',10));
     delete from viagens_collab.deleted_groups where expires<=statement_timestamp();
     if exists(select 1 from viagens_collab.deleted_groups
               where digest=sha256(convert_to(g::text,'UTF8'))) then
       raise insufficient_privilege;
     end if;
     if (select count(*) from viagens_collab.deleted_groups)>=1024 then
       raise exception 'group pool limited during deletion retention' using errcode='22023';
     end if;
     if (select count(*) from viagens_collab.groups)>=256
        and not exists(select 1 from viagens_collab.groups where id=g) then
       raise exception 'group pool limit' using errcode='22023';
     end if;
     insert into viagens_collab.groups(id,owner_id,title) values(g,u,btrim(args->>'title'))
       on conflict(id) do nothing;
   end if;
   -- A caller who guesses an existing group ID cannot use create as get,
   -- even if they happen to be a member. Repeated create is idempotent
   -- only for the same owner and title.
   if not exists(select 1 from viagens_collab.groups where id=g and owner_id=u
                 and title=btrim(args->>'title')) then
     raise insufficient_privilege;
   end if;
 elsif action='join' then
   code := lower(btrim(coalesce(args->>'code','')));
   display_name := btrim(coalesce(args->>'name',''));
   if code !~ '^[a-f0-9]{64}$' or char_length(display_name) not between 1 and 80 then
     raise exception 'invalid invite' using errcode='22023';
   end if;
   select * into inv from viagens_collab.invites where digest=sha256(convert_to(code,'UTF8'));
   if not found then raise insufficient_privilege; end if;
   g := inv.group_id;
   perform pg_advisory_xact_lock(hashtextextended(u::text,10));
   if ((select count(*) from viagens_collab.groups where owner_id=u)
       +(select count(*) from viagens_collab.members where user_id=u))>=50
      and not exists(select 1 from viagens_collab.members where user_id=u and group_id=g)
      and not exists(select 1 from viagens_collab.groups where id=g and owner_id=u) then
     raise exception 'membership limit' using errcode='22023';
   end if;
   -- Lock group first in every mutation, including join and revocation.
   perform 1 from viagens_collab.groups where id=g for update;
   if not found then raise insufficient_privilege; end if;
   select * into inv from viagens_collab.invites where digest=sha256(convert_to(code,'UTF8')) and group_id=g and expires>statement_timestamp() for update;
   if not found then raise insufficient_privilege; end if;
   if (select count(*) from viagens_collab.members where group_id=g)>=50
      and not exists(select 1 from viagens_collab.members where group_id=g and user_id=u)
      and not exists(select 1 from viagens_collab.groups where id=g and owner_id=u) then
     raise exception 'member limit' using errcode='22023';
   end if;
   if not exists(select 1 from viagens_collab.groups where id=g and owner_id=u) then
     insert into viagens_collab.members(group_id,user_id,role,name) values(g,u,inv.role,display_name)
       on conflict(group_id,user_id) do nothing;
   end if;
   delete from viagens_collab.invites where digest=inv.digest;
 else
   g := (args->>'group')::uuid;
   -- Do not let unauthorized callers monopolize a group's row lock by
   -- guessing UUIDs. Authorization is checked again under the lock.
   if not exists(select 1 from viagens_collab.groups where id=g and owner_id=u)
      and not exists(select 1 from viagens_collab.members where group_id=g and user_id=u) then
     raise insufficient_privilege;
   end if;
 end if;
 select * into row_group from viagens_collab.groups where id=g for update;
 if not found then raise insufficient_privilege; end if;
 if row_group.owner_id=u then role_name:='owner';
 else select role into role_name from viagens_collab.members where group_id=g and user_id=u; end if;
 if role_name is null then raise insufficient_privilege; end if;

 if action='invite' then
   if role_name<>'owner' then raise insufficient_privilege; end if;
   if coalesce(args->>'role','') not in ('editor','viewer') then raise exception 'invalid role' using errcode='22023'; end if;
   delete from viagens_collab.invites where group_id=g and expires<=now();
   if (select count(*) from viagens_collab.invites where group_id=g)>=20 then raise exception 'invite limit' using errcode='22023'; end if;
   code:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
   insert into viagens_collab.invites values(g,sha256(convert_to(code,'UTF8')),args->>'role',now()+interval '24 hours');
   return jsonb_build_object('code',code);
 elsif action='cancel_invites' then
   if role_name<>'owner' then raise insufficient_privilege; end if;
   delete from viagens_collab.invites where group_id=g;
 elsif action='revoke' then
   if role_name<>'owner' then raise insufficient_privilege; end if;
   target:=(args->>'user')::uuid;
   if target is null or target=u then raise exception 'invalid member' using errcode='22023'; end if;
   delete from viagens_collab.members where group_id=g and user_id=target;
   changed := found;
   delete from viagens_collab.receipts where group_id=g and user_id=target;
   -- Fence snapshots prepared under the previous membership. Even if the
   -- same user is explicitly invited again, old receipt-less retries cannot
   -- mutate the same base revision.
   if changed then
     update viagens_collab.groups set revision=revision+1 where id=g returning * into row_group;
   end if;
   -- Only an actual revocation cancels invitations. Retrying an earlier
   -- revocation after a new invite was issued must not cancel the new one.
   if changed then delete from viagens_collab.invites where group_id=g; end if;
 elsif action='leave' then
   if role_name='owner' then raise insufficient_privilege; end if;
   delete from viagens_collab.members where group_id=g and user_id=u;
   delete from viagens_collab.receipts where group_id=g and user_id=u;
   update viagens_collab.groups set revision=revision+1 where id=g;
   return jsonb_build_object('ok',true);
 elsif action='delete' then
   if role_name<>'owner' then raise insufficient_privilege; end if;
   insert into viagens_collab.deleted_groups(digest,expires)
      values(sha256(convert_to(g::text,'UTF8')),statement_timestamp()+interval '30 days')
      on conflict(digest) do nothing;
   delete from viagens_collab.groups where id=g;
   return jsonb_build_object('ok',true);
 elsif action='push' then
   if role_name not in ('owner','editor') then raise insufficient_privilege; end if;
   op:=(args->>'operation')::uuid;
   proposed:=args->'items';
   if op is null or jsonb_typeof(proposed) is distinct from 'array' or jsonb_array_length(proposed)>200
      or octet_length(proposed::text)>120000
      or jsonb_typeof(args->'base') is distinct from 'number'
      or coalesce(args->>'base','') !~ '^[0-9]{1,10}$'
      or (args->>'base')::bigint > 2147483647 then
     raise exception 'invalid snapshot' using errcode='22023';
   end if;
   select * into receipt from viagens_collab.receipts where group_id=g and user_id=u and operation=op;
   if found then
     if receipt.digest<>sha256(convert_to(args::text,'UTF8')) then raise exception 'operation reused' using errcode='22023'; end if;
     return jsonb_build_object('accepted',true,'revision',receipt.revision);
   end if;
   if row_group.revision<>(args->>'base')::integer then
     return jsonb_build_object('accepted',false,'revision',row_group.revision);
   end if;
   for item in select value from jsonb_array_elements(proposed) loop
     if jsonb_typeof(item) is distinct from 'object'
        or not (item ?& array['id','kind','title','day','detail','done'])
        or item - array['id','kind','title','day','detail','done'] <> '{}'::jsonb
        or jsonb_typeof(item->'id') is distinct from 'string'
        or jsonb_typeof(item->'kind') is distinct from 'string'
        or jsonb_typeof(item->'day') not in ('string','null')
        or coalesce(item->>'id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
        or coalesce(item->>'kind','') not in ('activity','task','expense')
        or char_length(btrim(coalesce(item->>'title',''))) not between 1 and 120
        or jsonb_typeof(item->'title') is distinct from 'string'
        or jsonb_typeof(item->'detail') is distinct from 'string'
        or char_length(item->>'detail')>500
        or jsonb_typeof(item->'done') is distinct from 'boolean'
        or (item->>'day' is not null and (item->>'day' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
              or (item->>'day')::date not between date '1900-01-01' and date '2200-12-31'
              or (item->>'day')::date::text <> item->>'day')) then
       raise exception 'invalid item' using errcode='22023';
     end if;
   end loop;
   if (select count(distinct value->>'id') from jsonb_array_elements(proposed))<>jsonb_array_length(proposed) then
     raise exception 'duplicate items' using errcode='22023';
   end if;
   -- Keep the last 1000 accepted revisions, including the new one. No
   -- new edit notification when the canonical JSON snapshot is unchanged.
   delete from viagens_collab.receipts where group_id=g and revision <= row_group.revision-999;
   changed := proposed is distinct from row_group.items;
   update viagens_collab.groups
      set items=proposed,revision=revision+1,
          previous_editor=case when changed and latest_editor is distinct from u then latest_editor else previous_editor end,
          previous_editor_revision=case when changed and latest_editor is distinct from u then latest_editor_revision else previous_editor_revision end,
          latest_editor=case when changed then u else latest_editor end,
          latest_editor_revision=case when changed then revision+1 else latest_editor_revision end
      where id=g returning revision into row_group.revision;
   insert into viagens_collab.receipts values(g,u,op,row_group.revision,sha256(convert_to(args::text,'UTF8')));
   return jsonb_build_object('accepted',true,'revision',row_group.revision);
 elsif action not in ('get','create','join') then
   raise exception 'unknown action' using errcode='22023';
 end if;
 select jsonb_build_object('id',row_group.id,'title',row_group.title,'revision',row_group.revision,
   'items',row_group.items,'role',role_name,'peerRevision',
   case when row_group.latest_editor is distinct from u then row_group.latest_editor_revision
        else row_group.previous_editor_revision end,'members',coalesce((
     select jsonb_agg(jsonb_build_object('id',m.user_id,'name',m.name,'role',m.role) order by m.name,m.user_id)
     from viagens_collab.members m where m.group_id=g
   ),'[]'::jsonb)) into result;
 return result;
end;
$$;
revoke all on function viagens_collab.dispatch(text,jsonb) from public,anon,authenticated;
grant execute on function viagens_collab.dispatch(text,jsonb) to authenticated;
create function public.viagens_collaboration_v1(action text,args jsonb)
returns jsonb language sql security invoker set search_path='' as $$
 select viagens_collab.dispatch(action,args);
$$;
revoke all on function public.viagens_collaboration_v1(text,jsonb) from public,anon,authenticated;
grant execute on function public.viagens_collaboration_v1(text,jsonb) to authenticated;
notify pgrst, 'reload schema';
commit;
