-- Candidate only. NOT applied/registered in Supabase. Exact migration
-- generated after explicit approval of bucket, OAuth client and limits.
create schema if not exists viagens_media;
revoke all on schema viagens_media from public, anon, authenticated;
create table viagens_media.covers (
 owner uuid not null, digest text not null check(digest ~ '^[0-9a-f]{64}$'),
 bytes integer not null check(bytes between 1 and 1048576),
 state text not null check(state in ('pending','ready')),
 created_at timestamptz not null default now(),
 primary key(owner,digest)
);
alter table viagens_media.covers enable row level security;
create table viagens_media.attempts (
 owner uuid primary key, hour_start timestamptz not null, n integer not null check(n between 1 and 20)
);
alter table viagens_media.attempts enable row level security;
grant usage on schema viagens_media to service_role;
grant select,insert,update on viagens_media.covers,viagens_media.attempts to service_role;
-- Reserve globally under one transaction-scoped advisory lock. Pending counts
-- towards quotas too; failures never release quota before cleanup proof.
create function public.viagens_cover_reserve(p_owner uuid,p_digest text,p_bytes int)
returns text language plpgsql security invoker set search_path='' as $$
declare prior viagens_media.covers%rowtype; window_start timestamptz; attempts int;
begin
 if p_owner is null or p_digest is null or p_digest !~ '^[0-9a-f]{64}$' or p_bytes not between 1 and 1048576 then return 'conflict'; end if;
 perform pg_advisory_xact_lock(412781293);
 select * into prior from viagens_media.covers where owner=p_owner and digest=p_digest;
 if found and prior.bytes<>p_bytes then return 'conflict'; end if;
 if found and prior.state='ready' then return 'ready'; end if;
 window_start:=date_trunc('hour',now());
 select n into attempts from viagens_media.attempts where owner=p_owner and hour_start=window_start;
 if coalesce(attempts,0)>=20 then return 'rate_limit'; end if;
 insert into viagens_media.attempts(owner,hour_start,n) values(p_owner,window_start,1)
 on conflict(owner) do update set hour_start=excluded.hour_start,n=case when viagens_media.attempts.hour_start=excluded.hour_start then viagens_media.attempts.n+1 else 1 end;
 if prior.digest is not null then return 'pending'; end if;
 if (select count(*) from viagens_media.covers where owner=p_owner)>=50
 or (select coalesce(sum(bytes),0) from viagens_media.covers where owner=p_owner)+p_bytes>33554432
 or (select count(*) from viagens_media.covers)>=512
 or (select coalesce(sum(bytes),0) from viagens_media.covers)+p_bytes>134217728
 then return 'quota'; end if;
 insert into viagens_media.covers(owner,digest,bytes,state) values(p_owner,p_digest,p_bytes,'pending');
 return 'pending';
end $$;
create function public.viagens_cover_complete(p_owner uuid,p_digest text,p_bytes int)
returns boolean language sql security invoker set search_path='' as $$
 update viagens_media.covers set state='ready' where owner=p_owner and digest=p_digest and bytes=p_bytes returning true;
$$;
create function public.viagens_cover_list(p_owner uuid)
returns table(digest text, bytes int, created_at timestamptz)
language sql security invoker set search_path='' as $$
 select digest,bytes,created_at from viagens_media.covers where owner=p_owner and state='ready' order by created_at desc,digest limit 50;
$$;
create function public.viagens_cover_read(p_owner uuid,p_digest text)
returns table(bytes int,state text) language sql security invoker set search_path='' as $$
 select bytes,state from viagens_media.covers where owner=p_owner and digest=p_digest;
$$;
revoke all on function public.viagens_cover_reserve(uuid,text,int),public.viagens_cover_complete(uuid,text,int),public.viagens_cover_list(uuid),public.viagens_cover_read(uuid,text) from public,anon,authenticated;
grant execute on function public.viagens_cover_reserve(uuid,text,int),public.viagens_cover_complete(uuid,text,int),public.viagens_cover_list(uuid),public.viagens_cover_read(uuid,text) to service_role;

-- Bound all authenticated calls, not only successful new objects. Signed-in
-- clients cannot cause unrestricted S3 reads or repeated uploads.
create table viagens_media.request_limits (
 scope text primary key, hour_start timestamptz not null, n integer not null check(n>0)
);
alter table viagens_media.request_limits enable row level security;
grant select,insert,update on viagens_media.request_limits to service_role;
create function public.viagens_cover_limit(p_owner uuid,p_kind text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare stamp timestamptz:=date_trunc('hour',now()); own int; total int; own_key text;
begin
 if p_owner is null or p_kind is null or p_kind not in ('read','write') then return false; end if;
 perform pg_advisory_xact_lock(412781294);
 own_key:=p_owner::text||':'||p_kind;
 select n into own from viagens_media.request_limits where scope=own_key and hour_start=stamp;
 select n into total from viagens_media.request_limits where scope='global:'||p_kind and hour_start=stamp;
 if coalesce(own,0)>=(case when p_kind='read' then 120 else 20 end)
 or coalesce(total,0)>=(case when p_kind='read' then 2000 else 200 end) then return false; end if;
 insert into viagens_media.request_limits(scope,hour_start,n) values(own_key,stamp,1),('global:'||p_kind,stamp,1)
 on conflict(scope) do update set hour_start=excluded.hour_start,n=case when viagens_media.request_limits.hour_start=excluded.hour_start then viagens_media.request_limits.n+1 else 1 end;
 return true;
end $$;
revoke all on function public.viagens_cover_limit(uuid,text) from public,anon,authenticated;
grant execute on function public.viagens_cover_limit(uuid,text) to service_role;
