-- Apply only after explicit approval. Does not change another app's route.
begin;
create table viagens_collab.push_devices(
  session_id uuid primary key references auth.sessions(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  token text not null unique check(octet_length(token) between 20 and 4096),
  expires timestamptz not null
);
create index viagens_push_device_owner on viagens_collab.push_devices(owner_id);
create table viagens_collab.push_hints(
  group_id uuid primary key references viagens_collab.groups(id) on delete cascade,
  sender uuid not null references auth.users(id) on delete cascade,
  sender_session uuid not null,
  revision integer not null,
  ticket uuid not null unique,
  issued timestamptz not null,
  claimed boolean not null default false
);
create table viagens_collab.push_limits(
  owner_id uuid primary key references auth.users(id) on delete cascade,
  window_start timestamptz not null,
  attempts integer not null check(attempts between 1 and 20)
);
alter table viagens_collab.push_limits enable row level security;
revoke all on viagens_collab.push_limits from public,anon,authenticated,service_role;
alter table viagens_collab.push_devices enable row level security;
alter table viagens_collab.push_hints enable row level security;
revoke all on viagens_collab.push_devices, viagens_collab.push_hints from public,anon,authenticated,service_role;

create function viagens_collab.push_session()
returns uuid language plpgsql security definer set search_path='' as $$
declare s uuid;
begin
 if auth.uid() is null or auth.jwt()->>'role' is distinct from 'authenticated'
   or auth.jwt()->>'client_id' is distinct from '3bee197a-a755-40b8-aee8-c755012e040e'
   or coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 then raise insufficient_privilege; end if;
 s:=(auth.jwt()->>'session_id')::uuid;
 if not exists(select 1 from auth.sessions a join auth.users u on u.id=a.user_id
  join auth.oauth_clients c on c.id=a.oauth_client_id where a.id=s and a.user_id=auth.uid()
  and c.id='3bee197a-a755-40b8-aee8-c755012e040e' and c.deleted_at is null
  and u.deleted_at is null and not u.is_anonymous and (a.not_after is null or a.not_after>now()))
 then raise insufficient_privilege; end if;
 if not miau_oauth_private.app_allowed('miau-viagens') then raise insufficient_privilege; end if;
 return s;
end $$;
revoke all on function viagens_collab.push_session() from public,anon,authenticated,service_role;

create function viagens_collab.bind_push(token text, enabled boolean)
returns boolean language plpgsql security definer set search_path='' as $$
declare s uuid:=viagens_collab.push_session(); u uuid:=auth.uid();
begin
 if enabled is null then raise invalid_parameter_value; end if;
 -- Serializes allocation and token ownership. Expires inactive registrations.
 perform pg_advisory_xact_lock(73490271931);
 delete from viagens_collab.push_devices d where d.expires<=now();
 if not enabled then
   delete from viagens_collab.push_devices d where d.session_id=s and d.owner_id=u;
   return true;
 end if;
 if token is null or octet_length(token) not between 20 and 4096
   or token !~ '^[A-Za-z0-9:_-]+$' then raise invalid_parameter_value; end if;
 -- Existing token cannot be assigned to a different account/session.
 if exists(select 1 from viagens_collab.push_devices d where d.token=bind_push.token and d.session_id<>s)
 then return false; end if;
 if not exists(select 1 from viagens_collab.push_devices d where d.session_id=s)
    and ((select count(*) from viagens_collab.push_devices where owner_id=u)>=4
       or (select count(*) from viagens_collab.push_devices)>=1024)
 then return false; end if;
 insert into viagens_collab.push_devices values(s,u,token,now()+interval '7 days')
 on conflict(session_id) do update set token=excluded.token,expires=excluded.expires;
 return true;
end $$;
revoke all on function viagens_collab.bind_push(text,boolean) from public,anon,authenticated,service_role;
grant execute on function viagens_collab.bind_push(text,boolean) to authenticated;
create function public.viagens_push_bind_v1(token text,enabled boolean)
returns boolean language sql security invoker set search_path='' as $$
 select viagens_collab.bind_push(token,enabled)
$$;
revoke all on function public.viagens_push_bind_v1(text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.viagens_push_bind_v1(text,boolean) to authenticated;

create function viagens_collab.issue_push(g uuid,op uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare s uuid:=viagens_collab.push_session(); u uuid:=auth.uid(); r integer; t uuid;
begin
 if g is null or op is null then raise invalid_parameter_value; end if;
 -- Only an accepted, actual latest change by the caller can wake peers.
 -- A no-op, stale operation, replay, viewer, revoked sender or guessed UUID
 -- cannot produce a ticket. Per-group lock also orders revocation.
 select a.latest_editor_revision into r from viagens_collab.groups a
 where a.id=g and a.latest_editor=u and
 (a.owner_id=u or exists(select 1 from viagens_collab.members m where m.group_id=g and m.user_id=u and m.role='editor'))
 and exists(select 1 from viagens_collab.receipts q where q.group_id=g and q.user_id=u
   and q.operation=op and q.revision=a.latest_editor_revision)
 for update;
 if not found then return null; end if;
 if exists(select 1 from viagens_collab.push_hints h where h.group_id=g
  and (h.revision>=r or h.issued>now()-interval '15 seconds')) then return null; end if;
 -- Lock shared budget only after group validation. Expired buckets are
 -- bounded by cleanup and the fixed number of groups/members.
 perform pg_advisory_xact_lock(73490271932);
 delete from viagens_collab.push_limits where window_start<=now()-interval '1 hour';
 if exists(select 1 from viagens_collab.push_limits where owner_id=u and attempts>=20)
  or ((select count(*) from viagens_collab.push_limits)>=1024
      and not exists(select 1 from viagens_collab.push_limits where owner_id=u))
 then return null; end if;
 insert into viagens_collab.push_limits values(u,now(),1)
 on conflict(owner_id) do update set attempts=viagens_collab.push_limits.attempts+1;
 t:=gen_random_uuid();
 insert into viagens_collab.push_hints values(g,u,s,r,t,now(),false)
 on conflict(group_id) do update set sender=excluded.sender,sender_session=excluded.sender_session,
 revision=excluded.revision,ticket=excluded.ticket,issued=excluded.issued,claimed=false;
 return t;
end $$;
revoke all on function viagens_collab.issue_push(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function viagens_collab.issue_push(uuid,uuid) to authenticated;
create function public.viagens_push_ticket_v1(g uuid,op uuid)
returns uuid language sql security invoker set search_path='' as $$ select viagens_collab.issue_push(g,op) $$;
revoke all on function public.viagens_push_ticket_v1(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.viagens_push_ticket_v1(uuid,uuid) to authenticated;

-- The public invoker is executable only by the Edge Function service role.
-- No member, token, identity or travel content is returned to a client.
create function viagens_collab.claim_push(t uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare h viagens_collab.push_hints%rowtype; a viagens_collab.groups%rowtype;
begin
 select * into h from viagens_collab.push_hints where ticket=t;
 if not found then return '[]'::jsonb; end if;
 select * into a from viagens_collab.groups where id=h.group_id for update;
 if not found then return '[]'::jsonb; end if;
 update viagens_collab.push_hints set claimed=true where ticket=t and not claimed and issued>now()-interval '45 seconds'
 returning * into h;
 if not found then return '[]'::jsonb; end if;
 if a.latest_editor is distinct from h.sender or a.latest_editor_revision<>h.revision
  or not (a.owner_id=h.sender or exists(select 1 from viagens_collab.members m where m.group_id=a.id and m.user_id=h.sender and m.role='editor'))
  or not exists(select 1 from auth.sessions s join auth.users u on u.id=s.user_id
    join auth.oauth_clients c on c.id=s.oauth_client_id where s.id=h.sender_session and s.user_id=h.sender
    and c.id='3bee197a-a755-40b8-aee8-c755012e040e' and c.deleted_at is null and u.deleted_at is null
    and not u.is_anonymous and (s.not_after is null or s.not_after>now())
    and exists(select 1 from auth.oauth_consents consent
       join miau_oauth_private.clients registration on registration.client_id=consent.client_id
       where consent.user_id=s.user_id and consent.client_id=c.id and consent.revoked_at is null
       and registration.enabled and registration.app_id='miau-viagens'))
 then return '[]'::jsonb; end if;
 return coalesce((select jsonb_agg(d.token) from viagens_collab.push_devices d
 join auth.sessions s on s.id=d.session_id and s.user_id=d.owner_id
 join auth.users u on u.id=d.owner_id join auth.oauth_clients c on c.id=s.oauth_client_id
 where d.expires>now() and d.owner_id<>h.sender and u.deleted_at is null and not u.is_anonymous
 and c.id='3bee197a-a755-40b8-aee8-c755012e040e' and c.deleted_at is null
 and (s.not_after is null or s.not_after>now())
 and exists(select 1 from auth.oauth_consents consent
    join miau_oauth_private.clients registration on registration.client_id=consent.client_id
    where consent.user_id=d.owner_id and consent.client_id=c.id and consent.revoked_at is null
     and registration.enabled and registration.app_id='miau-viagens')
 and (d.owner_id=a.owner_id or exists(select 1 from viagens_collab.members m where m.group_id=a.id and m.user_id=d.owner_id))), '[]'::jsonb);
end $$;
revoke all on function viagens_collab.claim_push(uuid) from public,anon,authenticated,service_role;
grant usage on schema viagens_collab to service_role;
grant execute on function viagens_collab.claim_push(uuid) to service_role;
create function public.viagens_push_claim_v1(t uuid)
returns jsonb language sql security invoker set search_path='' as $$ select viagens_collab.claim_push(t) $$;
revoke all on function public.viagens_push_claim_v1(uuid) from public,anon,authenticated,service_role;
grant execute on function public.viagens_push_claim_v1(uuid) to service_role;

-- The shared gateway currently only allows the cover proof for Viagens.
-- Strictly replace that one predicate in place, preserving every other app,
-- exact HTTP method and existing consent check. Abort if unexpected version.
do $$
declare original text; needle text:='if route=''/rpc/viagens_cover_authorized''';
 replacement text:='if route in (''/rpc/viagens_cover_authorized'', ''/rpc/viagens_collaboration_v1'', ''/rpc/viagens_push_bind_v1'', ''/rpc/viagens_push_ticket_v1'')';
begin
 original:=pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
 if (length(original)-length(replace(original,needle,'')))/length(needle)<>1
  or position('3bee197a-a755-40b8-aee8-c755012e040e' in original)=0
  or position('and miau_oauth_private.app_allowed(''miau-viagens'')' in original)=0
 then raise exception 'Unexpected gateway version; review exact diff'; end if;
 execute replace(original,needle,replacement);
end $$;
notify pgrst,'reload schema';
commit;
