-- Candidate only; not applied. Viagens uses a dedicated IAM prefix in the
-- approved, versioned Miau bucket. Service role is the sole RPC caller.
create schema if not exists viagens_media;
revoke all on schema viagens_media from public, anon, authenticated;
create table viagens_media.covers (
 owner uuid not null, digest text not null check(digest ~ '^[0-9a-f]{64}$'),
 generation uuid not null default gen_random_uuid(),
 bytes integer not null check(bytes between 1 and 1048576),
 state text not null check(state in ('pending','ready','deleting','deleted')),
 created_at timestamptz not null default now(),
 seal_version text,
 primary key(owner,digest,generation),
 check ((state='deleted') = (seal_version is not null))
);
create unique index viagens_cover_one_live on viagens_media.covers(owner,digest) where state<>'deleted';
alter table viagens_media.covers enable row level security;
create table viagens_media.request_limits (
 scope text primary key, hour_start timestamptz not null, n integer not null check(n>0)
);
alter table viagens_media.request_limits enable row level security;
grant usage on schema viagens_media to service_role;
grant select,insert,update,delete on viagens_media.request_limits to service_role;
grant select,insert,update on viagens_media.covers to service_role;

create function public.viagens_cover_limit(p_owner uuid,p_kind text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare stamp timestamptz:=date_trunc('hour',now()); own int; total int; own_key text;
begin
 if p_owner is null or p_kind is null or p_kind not in ('read','write','delete') then return false; end if;
 perform pg_advisory_xact_lock(412781294);
 -- Keep only the active hour, avoiding a never-ending ledger of inactive accounts.
 delete from viagens_media.request_limits where hour_start<stamp;
 own_key:=p_owner::text||':'||p_kind;
 select n into own from viagens_media.request_limits where scope=own_key and hour_start=stamp;
 select n into total from viagens_media.request_limits where scope='global:'||p_kind and hour_start=stamp;
 if coalesce(own,0)>=(case when p_kind='read' then 120 else 20 end)
 or coalesce(total,0)>=(case when p_kind='read' then 2000 else 200 end) then return false; end if;
 insert into viagens_media.request_limits(scope,hour_start,n) values(own_key,stamp,1),('global:'||p_kind,stamp,1)
 on conflict(scope) do update set hour_start=excluded.hour_start,n=case when viagens_media.request_limits.hour_start=excluded.hour_start then viagens_media.request_limits.n+1 else 1 end;
 return true;
end $$;

-- A new generation creates a new immutable key. Deleted generations keep
-- their S3 seal and never share a key with a later upload of identical bytes.
-- Pending/deleting count towards quota; 32 MiB/account, 128 MiB total.
create function public.viagens_cover_reserve(p_owner uuid,p_digest text,p_bytes int)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare prior viagens_media.covers%rowtype; gen uuid;
begin
 if p_owner is null or p_digest is null or p_digest !~ '^[0-9a-f]{64}$' or p_bytes is null or p_bytes not between 1 and 1048576 then return jsonb_build_object('status','conflict'); end if;
 perform pg_advisory_xact_lock(412781293);
 select * into prior from viagens_media.covers where owner=p_owner and digest=p_digest and state<>'deleted';
 if found then
   if prior.bytes<>p_bytes or prior.state='deleting' then return jsonb_build_object('status','conflict'); end if;
   return jsonb_build_object('status',prior.state,'generation',prior.generation);
 end if;
 if (select count(*) from viagens_media.covers where owner=p_owner and state<>'deleted')>=50
 or (select coalesce(sum(bytes),0) from viagens_media.covers where owner=p_owner and state<>'deleted')+p_bytes>33554432
 or (select count(*) from viagens_media.covers where state<>'deleted')>=512
 or (select coalesce(sum(bytes),0) from viagens_media.covers where state<>'deleted')+p_bytes>134217728
 -- Also bound the number of tiny permanent seals. A later quota review can
 -- raise this operational cap without granting permission to overwrite seals.
 or (select count(*) from viagens_media.covers)>=2048
 then return jsonb_build_object('status','quota'); end if;
 insert into viagens_media.covers(owner,digest,bytes,state) values(p_owner,p_digest,p_bytes,'pending') returning generation into gen;
 return jsonb_build_object('status','pending','generation',gen);
end $$;

create function public.viagens_cover_complete(p_owner uuid,p_digest text,p_gen uuid,p_bytes int)
returns boolean language sql security invoker set search_path='' as $$
 update viagens_media.covers set state='ready' where owner=p_owner and digest=p_digest and generation=p_gen and bytes=p_bytes and state in('pending','ready') returning true;
$$;
create function public.viagens_cover_list(p_owner uuid)
returns table(digest text,bytes int,state text,created_at timestamptz)
language sql security invoker set search_path='' as $$
 select digest,bytes,state,created_at from viagens_media.covers where owner=p_owner and state<>'deleted' order by created_at desc,digest limit 50;
$$;
create function public.viagens_cover_read(p_owner uuid,p_digest text)
returns table(generation uuid,bytes int,state text) language sql security invoker set search_path='' as $$
 select generation,bytes,state from viagens_media.covers where owner=p_owner and digest=p_digest and state<>'deleted';
$$;
-- Begin removal of the exact generation. New uploads cannot obtain the old
-- key once deleting; any in-flight old PUT encounters the immutable seal.
create function public.viagens_cover_begin_remove(p_owner uuid,p_digest text)
returns table(generation uuid,bytes int,state text)
language plpgsql security invoker set search_path='' as $$
begin
 perform pg_advisory_xact_lock(412781293);
 return query update viagens_media.covers c set state='deleting'
 where c.owner=p_owner and c.digest=p_digest and c.state in ('pending','ready','deleting')
 returning c.generation,c.bytes,c.state;
end $$;
create function public.viagens_cover_finish_remove(p_owner uuid,p_digest text,p_gen uuid,p_seal text)
returns boolean language plpgsql security invoker set search_path='' as $$
begin
 if p_seal is null or length(p_seal)<1 or length(p_seal)>1024 or p_seal='null' then return false; end if;
 perform pg_advisory_xact_lock(412781293);
 update viagens_media.covers set state='deleted',seal_version=p_seal
 where owner=p_owner and digest=p_digest and generation=p_gen and state='deleting';
 if found then return true; end if;
 return exists(select 1 from viagens_media.covers where owner=p_owner and digest=p_digest and generation=p_gen and state='deleted' and seal_version=p_seal);
end $$;

revoke all on function public.viagens_cover_limit(uuid,text),public.viagens_cover_reserve(uuid,text,int),public.viagens_cover_complete(uuid,text,uuid,int),public.viagens_cover_list(uuid),public.viagens_cover_read(uuid,text),public.viagens_cover_begin_remove(uuid,text),public.viagens_cover_finish_remove(uuid,text,uuid,text) from public,anon,authenticated;
grant execute on function public.viagens_cover_limit(uuid,text),public.viagens_cover_reserve(uuid,text,int),public.viagens_cover_complete(uuid,text,uuid,int),public.viagens_cover_list(uuid),public.viagens_cover_read(uuid,text),public.viagens_cover_begin_remove(uuid,text),public.viagens_cover_finish_remove(uuid,text,uuid,text) to service_role;
