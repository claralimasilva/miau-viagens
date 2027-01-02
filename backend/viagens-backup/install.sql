-- Candidate only; not applied. Viagens backup uses a dedicated IAM prefix in the
-- approved, versioned Miau bucket. Service role is the sole RPC caller.
begin;
create schema viagens_backup;
revoke all on schema viagens_backup from public, anon, authenticated;
create table viagens_backup.archives (
 owner uuid not null, digest text not null check(digest ~ '^[0-9a-f]{64}$'),
 generation uuid not null default gen_random_uuid(),
 bytes integer not null check(bytes between 49 and 16777216),
 state text not null check(state in ('pending','ready','deleting','deleted')),
 created_at timestamptz not null default now(),
 seal_version text,
 primary key(owner,digest,generation),
 unique(generation),
 check ((state='deleted') = (seal_version is not null))
);
create unique index viagens_backup_one_live on viagens_backup.archives(owner,digest) where state<>'deleted';
alter table viagens_backup.archives enable row level security;
create table viagens_backup.request_limits (
 scope text primary key, hour_start timestamptz not null, n integer not null check(n>0)
);
alter table viagens_backup.request_limits enable row level security;
revoke all on all tables in schema viagens_backup from public,anon,authenticated;
grant usage on schema viagens_backup to service_role;
grant select,insert,update,delete on viagens_backup.request_limits to service_role;
grant select,insert,update on viagens_backup.archives to service_role;

create function public.viagens_backup_limit(p_owner uuid,p_kind text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare stamp timestamptz:=date_trunc('hour',now()); own int; total int; own_key text;
begin
 if p_owner is null or p_kind is null or p_kind not in ('read','write','delete') then return false; end if;
 perform pg_advisory_xact_lock(412781394);
 -- Keep only the active hour, avoiding a never-ending ledger of inactive accounts.
 delete from viagens_backup.request_limits where hour_start<stamp;
 own_key:=p_owner::text||':'||p_kind;
 select n into own from viagens_backup.request_limits where scope=own_key and hour_start=stamp;
 select n into total from viagens_backup.request_limits where scope='global:'||p_kind and hour_start=stamp;
 if coalesce(own,0)>=(case when p_kind='read' then 30 else 6 end)
 or coalesce(total,0)>=(case when p_kind='read' then 180 else 32 end) then return false; end if;
 insert into viagens_backup.request_limits(scope,hour_start,n) values(own_key,stamp,1),('global:'||p_kind,stamp,1)
 on conflict(scope) do update set hour_start=excluded.hour_start,n=case when viagens_backup.request_limits.hour_start=excluded.hour_start then viagens_backup.request_limits.n+1 else 1 end;
 return true;
end $$;

-- A new generation creates a new immutable key. Deleted generations keep
-- their S3 seal and never share a key with a later upload of identical bytes.
-- Pending/deleting count towards quota; 3 archives/account, 256 MiB total.
create function public.viagens_backup_reserve(p_owner uuid,p_digest text,p_bytes int)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare prior viagens_backup.archives%rowtype; gen uuid;
begin
 if p_owner is null or p_digest is null or p_digest !~ '^[0-9a-f]{64}$' or p_bytes is null or p_bytes not between 49 and 16777216 then return jsonb_build_object('status','conflict'); end if;
 perform pg_advisory_xact_lock(412781393);
 select * into prior from viagens_backup.archives where owner=p_owner and digest=p_digest and state<>'deleted';
 if found then
   if prior.bytes<>p_bytes or prior.state='deleting' or prior.created_at<=now()-interval '168 hours' or (prior.state='pending' and prior.created_at<=now()-interval '30 minutes') then return jsonb_build_object('status','conflict'); end if;
   return jsonb_build_object('status',prior.state,'generation',prior.generation);
 end if;
 if (select count(*) from viagens_backup.archives where owner=p_owner and state<>'deleted')>=3
 or (select coalesce(sum(bytes),0) from viagens_backup.archives where owner=p_owner and state<>'deleted')+p_bytes>50331648
 or (select count(*) from viagens_backup.archives where state<>'deleted')>=256
 or (select coalesce(sum(bytes),0) from viagens_backup.archives where state<>'deleted')+p_bytes>268435456
 -- Also bound the number of tiny permanent seals. A later quota review can
 -- raise this operational cap without granting permission to overwrite seals.
 or (select count(*) from viagens_backup.archives)>=4096
 then return jsonb_build_object('status','quota'); end if;
 insert into viagens_backup.archives(owner,digest,bytes,state) values(p_owner,p_digest,p_bytes,'pending') returning generation into gen;
 return jsonb_build_object('status','pending','generation',gen);
end $$;

create function public.viagens_backup_complete(p_owner uuid,p_digest text,p_gen uuid,p_bytes int)
returns boolean language sql security invoker set search_path='' as $$
 update viagens_backup.archives set state='ready' where owner=p_owner and digest=p_digest and generation=p_gen and bytes=p_bytes and state in('pending','ready') and created_at>now()-interval '168 hours' and (state='ready' or created_at>now()-interval '30 minutes') returning true;
$$;
create function public.viagens_backup_list(p_owner uuid)
returns table(generation uuid,digest text,bytes int,state text,created_at timestamptz,expires_at timestamptz)
language sql security invoker set search_path='' as $$
 select generation,digest,bytes,state,created_at,created_at+interval '168 hours'
 from viagens_backup.archives where owner=p_owner and state<>'deleted'
 and created_at>now()-interval '168 hours'
 and (state<>'pending' or created_at>now()-interval '30 minutes')
 order by created_at desc,generation limit 3;
$$;
create function public.viagens_backup_read(p_owner uuid,p_gen uuid)
returns table(generation uuid,digest text,bytes int,state text)
language sql security invoker set search_path='' as $$
 select generation,digest,bytes,state from viagens_backup.archives
 where owner=p_owner and generation=p_gen and state='ready' and created_at>now()-interval '168 hours';
$$;
-- Explicit removal uses generation, never a digest alias which may now identify
-- a new upload. Pending and deleting continue counting until S3 seal verified.
create function public.viagens_backup_begin_remove(p_owner uuid,p_gen uuid)
returns table(generation uuid,digest text,bytes int,state text)
language plpgsql security invoker set search_path='' as $$
begin
 perform pg_advisory_xact_lock(412781393);
 return query update viagens_backup.archives c set state='deleting'
 where c.owner=p_owner and c.generation=p_gen and c.state in ('pending','ready','deleting')
 returning c.generation,c.digest,c.bytes,c.state;
end $$;
-- Maintenance receives no request-supplied account, key, digest or generation.
-- Repeated cleanup is safe: only exact generation and historical versions;
-- remain in deleting until all ciphertext versions are confirmed removed.
create function public.viagens_backup_expired()
returns table(owner uuid,generation uuid,digest text)
language plpgsql security invoker set search_path='' as $$
begin
 perform pg_advisory_xact_lock(412781393);
 return query with due as (
   select a.owner,a.generation,a.digest from viagens_backup.archives a
   where a.state='deleting' or (a.state='ready' and a.created_at<=now()-interval '168 hours')
    or (a.state='pending' and a.created_at<=now()-interval '30 minutes')
   order by a.created_at,a.generation limit 4
 )
 update viagens_backup.archives a set state='deleting' from due d
 where a.owner=d.owner and a.generation=d.generation and a.digest=d.digest
 returning a.owner,a.generation,a.digest;
end $$;
create function public.viagens_backup_finish_remove(p_owner uuid,p_digest text,p_gen uuid,p_seal text)
returns boolean language plpgsql security invoker set search_path='' as $$
begin
 if p_seal is null or length(p_seal)<1 or length(p_seal)>1024 or p_seal='null' then return false; end if;
 perform pg_advisory_xact_lock(412781393);
 update viagens_backup.archives set state='deleted',seal_version=p_seal
 where owner=p_owner and digest=p_digest and generation=p_gen and state='deleting';
 if found then return true; end if;
 return exists(select 1 from viagens_backup.archives where owner=p_owner and digest=p_digest and generation=p_gen and state='deleted' and seal_version=p_seal);
end $$;

revoke all on function public.viagens_backup_limit(uuid,text),public.viagens_backup_reserve(uuid,text,int),public.viagens_backup_complete(uuid,text,uuid,int),public.viagens_backup_list(uuid),public.viagens_backup_read(uuid,uuid),public.viagens_backup_begin_remove(uuid,uuid),public.viagens_backup_expired(),public.viagens_backup_finish_remove(uuid,text,uuid,text) from public,anon,authenticated;
grant execute on function public.viagens_backup_limit(uuid,text),public.viagens_backup_reserve(uuid,text,int),public.viagens_backup_complete(uuid,text,uuid,int),public.viagens_backup_list(uuid),public.viagens_backup_read(uuid,uuid),public.viagens_backup_begin_remove(uuid,uuid),public.viagens_backup_expired(),public.viagens_backup_finish_remove(uuid,text,uuid,text) to service_role;

notify pgrst, 'reload schema';
commit;
