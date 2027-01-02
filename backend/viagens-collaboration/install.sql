-- Review and run only in an authorized Supabase environment. Never expose this schema.
begin;
create schema if not exists viagens_collab;
revoke all on schema viagens_collab from public, anon, authenticated;
grant usage on schema viagens_collab to authenticated;
create table viagens_collab.groups (
 id uuid primary key, owner_id uuid not null references auth.users(id) on delete cascade,
 title text not null check (char_length(title) between 1 and 120),
 revision integer not null default 0 check(revision>=0),
 items jsonb not null default '[]'::jsonb
);
create table viagens_collab.members (
 group_id uuid references viagens_collab.groups(id) on delete cascade,
 user_id uuid references auth.users(id) on delete cascade,
 role text not null check(role in ('editor','viewer')),
 name text not null check(char_length(name) between 1 and 80),
 primary key(group_id,user_id)
);
create index collab_members_user on viagens_collab.members(user_id);
create table viagens_collab.invites (
 group_id uuid references viagens_collab.groups(id) on delete cascade,
 digest bytea primary key, role text not null check(role in ('editor','viewer')),
 expires timestamptz not null
);
create table viagens_collab.receipts (
 group_id uuid references viagens_collab.groups(id) on delete cascade,
 user_id uuid references auth.users(id) on delete cascade,
 operation uuid not null, revision integer not null, digest bytea not null,
 primary key(group_id,user_id,operation)
);
alter table viagens_collab.groups enable row level security;
alter table viagens_collab.members enable row level security;
alter table viagens_collab.invites enable row level security;
alter table viagens_collab.receipts enable row level security;
-- Deny direct access, even if the schema is accidentally exposed.
revoke all on all tables in schema viagens_collab from public, anon, authenticated;

create function viagens_collab.dispatch(action text, args jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
 u uuid := auth.uid();
 g uuid; target uuid; op uuid; code text; role_name text; display_name text;
 row_group viagens_collab.groups%rowtype;
 inv viagens_collab.invites%rowtype;
 receipt viagens_collab.receipts%rowtype;
 proposed jsonb; item jsonb; result jsonb;
begin
 if u is null then raise insufficient_privilege; end if;
 if args is null or jsonb_typeof(args) <> 'object' or octet_length(args::text)>160000 then
   raise exception 'invalid request' using errcode='22023';
 end if;
 if action='list' then
   return jsonb_build_object('groups',coalesce((
     select jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'role',
       case when a.owner_id=u then 'owner' else m.role end) order by a.title,a.id)
     from viagens_collab.groups a left join viagens_collab.members m
       on m.group_id=a.id and m.user_id=u
     where a.owner_id=u or m.user_id=u
   ),'[]'::jsonb));
 end if;
 if action='create' then
   g := (args->>'id')::uuid;
   if g is null or char_length(btrim(coalesce(args->>'title',''))) not between 1 and 120 then
     raise exception 'invalid group' using errcode='22023';
   end if;
   perform pg_advisory_xact_lock(hashtextextended(u::text,10));
   if (select count(*) from viagens_collab.groups where owner_id=u)>=30
      and not exists(select 1 from viagens_collab.groups where id=g and owner_id=u) then
     raise exception 'group limit' using errcode='22023';
   end if;
   insert into viagens_collab.groups(id,owner_id,title) values(g,u,btrim(args->>'title'))
     on conflict(id) do nothing;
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
   if (select count(*) from viagens_collab.members where user_id=u)>=50
      and not exists(select 1 from viagens_collab.members where user_id=u and group_id=g) then
     raise exception 'membership limit' using errcode='22023';
   end if;
   -- Lock group first in every mutation, including join and revocation.
   perform 1 from viagens_collab.groups where id=g for update;
   select * into inv from viagens_collab.invites where digest=sha256(convert_to(code,'UTF8')) and expires>now() for update;
   if not found then raise insufficient_privilege; end if;
   if (select count(*) from viagens_collab.members where group_id=g)>=50 then
     raise exception 'member limit' using errcode='22023';
   end if;
   if not exists(select 1 from viagens_collab.groups where id=g and owner_id=u) then
     insert into viagens_collab.members(group_id,user_id,role,name) values(g,u,inv.role,display_name)
       on conflict(group_id,user_id) do nothing;
   end if;
   delete from viagens_collab.invites where digest=inv.digest;
 else
   g := (args->>'group')::uuid;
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
   delete from viagens_collab.members where group_id=g and user_id=target;
   delete from viagens_collab.receipts where group_id=g and user_id=target;
   -- Prevent previously issued invitations from restoring access.
   delete from viagens_collab.invites where group_id=g;
 elsif action='leave' then
   if role_name='owner' then raise insufficient_privilege; end if;
   delete from viagens_collab.members where group_id=g and user_id=u;
   delete from viagens_collab.receipts where group_id=g and user_id=u;
   return jsonb_build_object('ok',true);
 elsif action='delete' then
   if role_name<>'owner' then raise insufficient_privilege; end if;
   delete from viagens_collab.groups where id=g;
   return jsonb_build_object('ok',true);
 elsif action='push' then
   if role_name not in ('owner','editor') then raise insufficient_privilege; end if;
   op:=(args->>'operation')::uuid;
   proposed:=args->'items';
   if op is null or jsonb_typeof(proposed) is distinct from 'array' or jsonb_array_length(proposed)>200
      or octet_length(proposed::text)>120000 or args->>'base' is null then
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
     if jsonb_typeof(item)<>'object' or item - array['id','kind','title','day','detail','done'] <> '{}'::jsonb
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
   delete from viagens_collab.receipts where group_id=g and revision < row_group.revision-1000;
   update viagens_collab.groups set items=proposed,revision=revision+1 where id=g returning revision into row_group.revision;
   insert into viagens_collab.receipts values(g,u,op,row_group.revision,sha256(convert_to(args::text,'UTF8')));
   return jsonb_build_object('accepted',true,'revision',row_group.revision);
 elsif action not in ('get','create','join') then
   raise exception 'unknown action' using errcode='22023';
 end if;
 select jsonb_build_object('id',row_group.id,'title',row_group.title,'revision',row_group.revision,
   'items',row_group.items,'role',role_name,'members',coalesce((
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
commit;
