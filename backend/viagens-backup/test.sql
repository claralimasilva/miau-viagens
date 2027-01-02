-- Run after install in a clean isolated PostgreSQL fixture database.
begin;
do $$
declare
  a uuid:='11111111-1111-4111-8111-111111111111';
  b uuid:='22222222-2222-4222-8222-222222222222';
  g uuid; other uuid; fresh uuid; r jsonb;
begin
  if has_schema_privilege('authenticated','viagens_backup','USAGE') or
     has_schema_privilege('anon','viagens_backup','USAGE') or
     has_function_privilege('authenticated','public.viagens_backup_reserve(uuid,text,int)','EXECUTE') or
     has_function_privilege('anon','public.viagens_backup_list(uuid)','EXECUTE') or
     has_function_privilege('authenticated','public.viagens_backup_expired()','EXECUTE') or
     not has_function_privilege('service_role','public.viagens_backup_expired()','EXECUTE') or
     (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='viagens_backup' and c.relkind='r' and c.relrowsecurity)<>2
  then raise exception 'ACL'; end if;
  if public.viagens_backup_reserve(a,repeat('a',64),16777217)->>'status'<>'conflict' then raise exception 'size'; end if;
  if public.viagens_backup_reserve(a,repeat('a',64),48)->>'status'<>'conflict' then raise exception 'minimum'; end if;
  r:=public.viagens_backup_reserve(a,repeat('a',64),16777216);
  g:=(r->>'generation')::uuid;
  if r->>'status'<>'pending' or g is null then raise exception 'reserve'; end if;
  if (public.viagens_backup_reserve(a,repeat('a',64),16777216)->>'generation')::uuid<>g then raise exception 'retry'; end if;
  if public.viagens_backup_complete(a,repeat('a',64),g,16777216) is not true then raise exception 'complete'; end if;
  for i in 1..2 loop
    r:=public.viagens_backup_reserve(a,repeat(i::text,64),16777216);
    if r->>'status'<>'pending' then raise exception 'quota before 3'; end if;
  end loop;
  if public.viagens_backup_reserve(a,repeat('f',64),50)->>'status'<>'quota' then raise exception '3 versions'; end if;
  if (select count(*) from public.viagens_backup_list(a))<>3 or (select count(*) from public.viagens_backup_list(b))<>0 or
    exists(select from public.viagens_backup_read(b,g)) or exists(select from public.viagens_backup_begin_remove(b,g)) then raise exception 'isolation'; end if;
  other:=(public.viagens_backup_reserve(b,repeat('a',64),16777216)->>'generation')::uuid;
  if other=g or other is null then raise exception 'separate generations'; end if;
  if not exists(select from public.viagens_backup_begin_remove(a,g)) then raise exception 'begin remove'; end if;
  if exists(select from public.viagens_backup_read(a,g)) or public.viagens_backup_complete(a,repeat('a',64),g,16777216) is true
  then raise exception 'stale complete'; end if;
  if public.viagens_backup_reserve(a,repeat('f',64),50)->>'status'<>'quota' then raise exception 'pending cleanup must keep quota'; end if;
  if not public.viagens_backup_finish_remove(a,repeat('a',64),g,'fixture-seal') or
     not public.viagens_backup_finish_remove(a,repeat('a',64),g,'fixture-seal') then raise exception 'remove retry'; end if;
  fresh:=(public.viagens_backup_reserve(a,repeat('a',64),16777216)->>'generation')::uuid;
  if fresh=g or fresh is null or exists(select from public.viagens_backup_begin_remove(a,g)) then raise exception 'old deletion'; end if;
  if public.viagens_backup_complete(a,repeat('a',64),fresh,16777216) is not true then raise exception 'fresh completion'; end if;
  update viagens_backup.archives set created_at=now()-interval '168 hours' where generation=fresh;
  update viagens_backup.archives set created_at=now()-interval '30 minutes' where generation=other;
  if exists(select from public.viagens_backup_read(a,fresh)) or
    exists(select from public.viagens_backup_list(b)) or
    public.viagens_backup_complete(b,repeat('a',64),other,16777216) is true then raise exception 'expired'; end if;
  if (select count(*) from public.viagens_backup_expired())<>2 then raise exception 'cleanup selection'; end if;
  if public.viagens_backup_finish_remove(a,repeat('a',64),fresh,'expiry-seal') is not true then raise exception 'expiry finish'; end if;
  for i in 1..6 loop
    if not public.viagens_backup_limit(a,'write') then raise exception 'rate early'; end if;
  end loop;
  if public.viagens_backup_limit(a,'write') or not public.viagens_backup_limit(b,'write') then raise exception 'rate isolation'; end if;
  -- Exercise global byte cap independently from account cap.
  truncate viagens_backup.archives;
  insert into viagens_backup.archives(owner,digest,bytes,state)
  select gen_random_uuid(),repeat('a',64),16777216,'ready' from generate_series(1,16);
  if public.viagens_backup_reserve(a,repeat('c',64),49)->>'status'<>'quota' then raise exception 'global bytes'; end if;
end $$;
-- Prove service role can use the invoker RPC with RLS enabled.
set local role service_role;
select public.viagens_backup_limit('33333333-3333-4333-8333-333333333333','read');
reset role;
rollback;
select 'backup-contract-ok';
