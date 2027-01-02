-- Run ONLY in a fresh disposable Postgres database after bootstrap and install.
begin;
-- Metadata assertion: tables have RLS, no client grants, private implementation
-- is SECURITY DEFINER; invoker wrapper alone is exposed through public schema.
do $$
begin
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='viagens_collab' and c.relkind='r' and c.relrowsecurity)<>5
    or exists(select 1 from information_schema.role_table_grants
      where table_schema='viagens_collab' and grantee in ('PUBLIC','anon','authenticated'))
    or (select prosecdef from pg_proc where oid='public.viagens_collaboration_v1(text,jsonb)'::regprocedure)
    or not (select prosecdef from pg_proc where oid='viagens_collab.dispatch(text,jsonb)'::regprocedure)
    or has_function_privilege('anon','public.viagens_collaboration_v1(text,jsonb)','EXECUTE')
    or has_function_privilege('anon','viagens_collab.dispatch(text,jsonb)','EXECUTE') then
   raise exception 'unsafe privileges';
 end if;
end $$;
set local role anon;
do $$
begin
 begin
   perform public.viagens_collaboration_v1('list','{}');
   raise exception 'anonymous RPC';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role authenticated;
do $$
declare
 owner_id uuid:='10000000-0000-4000-8000-000000000001';
 editor_id uuid:='10000000-0000-4000-8000-000000000002';
 viewer_id uuid:='10000000-0000-4000-8000-000000000003';
 outsider uuid:='10000000-0000-4000-8000-000000000004';
 g uuid:='20000000-0000-4000-8000-000000000001';
 op uuid:='30000000-0000-4000-8000-000000000001';
 code text; viewer_code text; response jsonb; payload jsonb; second_claims jsonb;
 new_invite text; another uuid; idx integer; member_group uuid;
begin
 -- Direct login, other-app token, forged/mismatched session, expired
 -- session and absent session must all fail, before any group is created.
 perform auth.test_as(owner_id,null);
 begin
   perform public.viagens_collaboration_v1('list','{}'); raise exception 'direct token';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id,'99999999-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001');
 begin
   perform public.viagens_collaboration_v1('list','{}'); raise exception 'other app token';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id,'3bee197a-a755-40b8-aee8-c755012e040e','60000000-0000-4000-8000-000000000001');
 begin
   perform public.viagens_collaboration_v1('list','{}'); raise exception 'mismatched oauth session';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id,'3bee197a-a755-40b8-aee8-c755012e040e','50000000-0000-4000-8000-000000000002');
 begin
   perform public.viagens_collaboration_v1('list','{}'); raise exception 'mismatched user session';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id,'3bee197a-a755-40b8-aee8-c755012e040e','70000000-0000-4000-8000-000000000001');
 begin
   perform public.viagens_collaboration_v1('list','{}'); raise exception 'expired session';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id,'3bee197a-a755-40b8-aee8-c755012e040e','80000000-0000-4000-8000-000000000001');
 begin
   perform public.viagens_collaboration_v1('list','{}'); raise exception 'missing session';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id);
 response:=public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Viagem teste'));
 if response->>'role'<>'owner' then raise exception 'owner'; end if;
 if public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Viagem teste'))->>'role'<>'owner' then
   raise exception 'create retry';
 end if;
 begin
   perform public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Different title'));
   raise exception 'create reused identity';
 exception when insufficient_privilege then null; end;
 code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'))->>'code';
 viewer_code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','viewer'))->>'code';
 perform auth.test_as(outsider);
 begin
   perform public.viagens_collaboration_v1('get',jsonb_build_object('group',g));
   raise exception 'outsider read';
 exception when insufficient_privilege then null; end;
 begin
   perform count(*) from viagens_collab.groups;
   raise exception 'direct table read';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(editor_id);
 response:=public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Editor'));
 if response->>'role'<>'editor' then raise exception 'editor role'; end if;
 begin
   perform public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Viagem teste'));
   raise exception 'member created existing group';
 exception when insufficient_privilege then null; end;
 payload:=jsonb_build_object('group',g,'operation',op,'base',0,'items',jsonb_build_array(
   jsonb_build_object('id','40000000-0000-4000-8000-000000000001','kind','task','title','Mala','detail','','day',null,'done',false)));
 response:=public.viagens_collaboration_v1('push',payload);
 if response->>'accepted'<>'true' or response->>'revision'<>'1' then raise exception 'push'; end if;
 response:=public.viagens_collaboration_v1('push',payload);
 if response->>'accepted'<>'true' or response->>'revision'<>'1' then raise exception 'idempotency'; end if;
 begin
   perform public.viagens_collaboration_v1('push',jsonb_set(payload,'{items,0,title}','"Another"'::jsonb));
   raise exception 'operation identity reused';
 exception when invalid_parameter_value then null; end;
 -- Peer changes never trigger notifications for the snapshot's author.
 response:=public.viagens_collaboration_v1('list','{}');
 if (response->'groups'->0->>'revision')::int<>1 or (response->'groups'->0->>'peerRevision')::int<>0 then
   raise exception 'own notification';
 end if;
 perform auth.test_as(owner_id);
 response:=public.viagens_collaboration_v1('list','{}');
 if (response->'groups'->0->>'peerRevision')::int<>1 then raise exception 'missing peer revision'; end if;
 perform auth.test_as(editor_id);
 response:=public.viagens_collaboration_v1('push',jsonb_set(payload,'{operation}',to_jsonb(gen_random_uuid())));
 if response->>'accepted'<>'false' then raise exception 'CAS'; end if;
 begin
   perform public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'));
   raise exception 'editor invited';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(viewer_id);
 response:=public.viagens_collaboration_v1('join',jsonb_build_object('code',viewer_code,'name','Leitor'));
 if response->>'role'<>'viewer' then raise exception 'viewer role'; end if;
 begin
   perform public.viagens_collaboration_v1('push',payload);
   raise exception 'viewer wrote';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(outsider);
 begin
   perform public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Intruso'));
   raise exception 'invite reused';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id);
 -- Distinct actors: after owner writes twice, owner's peer watermark
 -- stays at editor's revision; editor sees both newer owner edits.
 response:=public.viagens_collaboration_v1('push',jsonb_set(jsonb_set(jsonb_set(payload,'{base}','1'),'{operation}',to_jsonb(gen_random_uuid())),'{items,0,title}','"Mapa"'));
 if response->>'revision'<>'2' then raise exception 'owner push'; end if;
 response:=public.viagens_collaboration_v1('push',jsonb_set(jsonb_set(jsonb_set(payload,'{base}','2'),'{operation}',to_jsonb(gen_random_uuid())),'{items,0,title}','"Mapa 2"'));
 if response->>'revision'<>'3' then raise exception 'second owner push'; end if;
 if public.viagens_collaboration_v1('list','{}')->'groups'->0->>'peerRevision'<>'1' then raise exception 'own changes advanced peer'; end if;
 perform auth.test_as(editor_id);
 if public.viagens_collaboration_v1('list','{}')->'groups'->0->>'peerRevision'<>'3' then raise exception 'peer changes lost'; end if;
 -- Invalid item shape must not increment revision.
 begin
   perform public.viagens_collaboration_v1('push',jsonb_set(jsonb_set(jsonb_set(payload,'{base}','3'),'{operation}',to_jsonb(gen_random_uuid())),'{items,0,day}','123'));
   raise exception 'invalid date type accepted';
 exception when invalid_parameter_value then null; end;
 perform auth.test_as(owner_id);
 -- A revoked editor's old draft has base=3. Re-inviting that account must
 -- not reauthorize the old snapshot with the pre-revocation revision.
 new_invite:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'))->>'code';
 perform public.viagens_collaboration_v1('revoke',jsonb_build_object('group',g,'user',editor_id));
 perform auth.test_as(editor_id);
 begin
   perform public.viagens_collaboration_v1('push',payload);
   raise exception 'revoked editor wrote';
 exception when insufficient_privilege then null; end;
 -- Pending invites canceled by revocation cannot restore access.
 begin
   perform public.viagens_collaboration_v1('join',jsonb_build_object('code',new_invite,'name','Editor'));
   raise exception 'revoked invitation still active';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(owner_id);
 new_invite:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'))->>'code';
 perform public.viagens_collaboration_v1('revoke',jsonb_build_object('group',g,'user',editor_id));
 perform auth.test_as(editor_id);
 perform public.viagens_collaboration_v1('join',jsonb_build_object('code',new_invite,'name','Editor'));
 response:=public.viagens_collaboration_v1('push',jsonb_set(jsonb_set(payload,'{base}','3'),'{operation}',to_jsonb(gen_random_uuid())));
 if response->>'accepted'<>'false' or response->>'revision'<>'4' then raise exception 'revoked draft replay'; end if;
 perform auth.test_as(owner_id);
 if public.viagens_collaboration_v1('list','{}')->'groups'->0->>'peerRevision'<>'1' then raise exception 'peer history lost after revoke'; end if;
 -- Quotas: invite limit, owner group cap, and total membership cap under
 -- the same account advisory lock. 30 owned + 20 memberships max.
 for idx in 1..20 loop
   perform public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','viewer'));
 end loop;
 begin
   perform public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','viewer'));
   raise exception 'invite quota';
 exception when invalid_parameter_value then null; end;
 perform public.viagens_collaboration_v1('cancel_invites',jsonb_build_object('group',g));
 for idx in 1..29 loop
   perform public.viagens_collaboration_v1('create',jsonb_build_object('id',gen_random_uuid(),'title','Quota test'));
 end loop;
 begin
   perform public.viagens_collaboration_v1('create',jsonb_build_object('id',gen_random_uuid(),'title','Quota overflow'));
   raise exception 'owner quota';
 exception when invalid_parameter_value then null; end;
 for idx in 1..20 loop
   perform auth.test_as(outsider);
   member_group:=gen_random_uuid();
   perform public.viagens_collaboration_v1('create',jsonb_build_object('id',member_group,'title','Shared quota'));
   new_invite:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',member_group,'role','viewer'))->>'code';
   perform auth.test_as(owner_id);
   perform public.viagens_collaboration_v1('join',jsonb_build_object('code',new_invite,'name','Member'));
 end loop;
 if jsonb_array_length(public.viagens_collaboration_v1('list','{}')->'groups')<>50 then raise exception 'combined quota result'; end if;
 perform auth.test_as(outsider);
 member_group:=gen_random_uuid();
 perform public.viagens_collaboration_v1('create',jsonb_build_object('id',member_group,'title','Shared quota overflow'));
 new_invite:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',member_group,'role','viewer'))->>'code';
 perform auth.test_as(owner_id);
 begin
   perform public.viagens_collaboration_v1('join',jsonb_build_object('code',new_invite,'name','Member'));
   raise exception 'combined quota overflow';
 exception when invalid_parameter_value then null; end;
 perform public.viagens_collaboration_v1('delete',jsonb_build_object('group',g));
 begin
   perform public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Viagem teste'));
   raise exception 'deleted group recreated';
 exception when insufficient_privilege then null; end;
end $$;
rollback;

-- Durable peer watermark beyond receipt retention, including no-op pushes.
begin;
set local role authenticated;
do $$
declare
 owner_id uuid:='10000000-0000-4000-8000-000000000001';
 editor_id uuid:='10000000-0000-4000-8000-000000000002';
 g uuid:='20000000-0000-4000-8000-000000000099';
 code text;
 first_payload jsonb;
 last_items jsonb;
 payload jsonb;
 response jsonb;
 idx integer;
begin
 perform auth.test_as(owner_id);
 perform public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Retention'));
 code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'))->>'code';
 perform auth.test_as(editor_id);
 perform public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Editor'));
 first_payload:=jsonb_build_object('group',g,'operation',gen_random_uuid(),'base',0,'items',jsonb_build_array(
  jsonb_build_object('id','40000000-0000-4000-8000-000000000001','kind','task','title','Peer','detail','','day',null,'done',false)));
 perform public.viagens_collaboration_v1('push',first_payload);
 perform auth.test_as(owner_id);
 last_items:=jsonb_set(first_payload->'items','{0,title}','"Owner"');
 for idx in 1..1002 loop
   payload:=jsonb_build_object('group',g,'operation',gen_random_uuid(),'base',idx,'items',last_items);
   response:=public.viagens_collaboration_v1('push',payload);
   if response->>'accepted'<>'true' then raise exception 'retention push'; end if;
 end loop;
 if public.viagens_collaboration_v1('list','{}')->'groups'->0->>'peerRevision'<>'1' then
   raise exception 'old peer watermark pruned';
 end if;
 perform auth.test_as(editor_id);
 if public.viagens_collaboration_v1('list','{}')->'groups'->0->>'peerRevision'<>'2' then
   raise exception 'no-op changed peer watermark';
 end if;
 response:=public.viagens_collaboration_v1('push',first_payload);
 if response->>'accepted'<>'false' or response->>'revision'<>'1003' then raise exception 'ancient operation replay'; end if;
end $$;
reset role;
do $$
begin
 if (select count(*) from viagens_collab.receipts)<>1000 then raise exception 'receipt quota'; end if;
end $$;
rollback;

-- Pool protects a small project against unbounded allocation across accounts;
-- fixture directly fills the pool without production users or app traffic.
begin;
insert into viagens_collab.groups(id,owner_id,title)
select gen_random_uuid(),'10000000-0000-4000-8000-000000000002'::uuid,'Pool fixture'
from generate_series(1,256);
set local role authenticated;
do $$
begin
 perform auth.test_as('10000000-0000-4000-8000-000000000001');
 begin
   perform public.viagens_collaboration_v1('create',jsonb_build_object('id',gen_random_uuid(),'title','Pool overflow'));
   raise exception 'global allocation unbounded';
 exception when invalid_parameter_value then null; end;
end $$;
rollback;
select 'collaboration-contract-ok' as validation;
