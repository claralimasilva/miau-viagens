-- Run ONLY in a fresh disposable Postgres database after bootstrap and install.
begin;
set local role authenticated;
do $$
declare
 owner_id uuid:='10000000-0000-4000-8000-000000000001';
 editor_id uuid:='10000000-0000-4000-8000-000000000002';
 viewer_id uuid:='10000000-0000-4000-8000-000000000003';
 outsider uuid:='10000000-0000-4000-8000-000000000004';
 g uuid:='20000000-0000-4000-8000-000000000001';
 op uuid:='30000000-0000-4000-8000-000000000001';
 code text; viewer_code text; response jsonb; payload jsonb;
begin
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 response:=public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Viagem teste'));
 if response->>'role'<>'owner' then raise exception 'owner'; end if;
 code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'))->>'code';
 viewer_code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','viewer'))->>'code';
 perform set_config('request.jwt.claim.sub',outsider::text,true);
 begin
   perform public.viagens_collaboration_v1('get',jsonb_build_object('group',g));
   raise exception 'outsider read';
 exception when insufficient_privilege then null; end;
 begin
   perform count(*) from viagens_collab.groups;
   raise exception 'direct table read';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',editor_id::text,true);
 response:=public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Editor'));
 if response->>'role'<>'editor' then raise exception 'editor role'; end if;
 payload:=jsonb_build_object('group',g,'operation',op,'base',0,'items',jsonb_build_array(
   jsonb_build_object('id','40000000-0000-4000-8000-000000000001','kind','task','title','Mala','detail','','day',null,'done',false)));
 response:=public.viagens_collaboration_v1('push',payload);
 if response->>'accepted'<>'true' or response->>'revision'<>'1' then raise exception 'push'; end if;
 response:=public.viagens_collaboration_v1('push',payload);
 if response->>'accepted'<>'true' or response->>'revision'<>'1' then raise exception 'idempotency'; end if;
 response:=public.viagens_collaboration_v1('push',jsonb_set(payload,'{operation}',to_jsonb(gen_random_uuid())));
 if response->>'accepted'<>'false' then raise exception 'CAS'; end if;
 begin
   perform public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'));
   raise exception 'editor invited';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',viewer_id::text,true);
 response:=public.viagens_collaboration_v1('join',jsonb_build_object('code',viewer_code,'name','Leitor'));
 if response->>'role'<>'viewer' then raise exception 'viewer role'; end if;
 begin
   perform public.viagens_collaboration_v1('push',payload);
   raise exception 'viewer wrote';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',outsider::text,true);
 begin
   perform public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Intruso'));
   raise exception 'invite reused';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 perform public.viagens_collaboration_v1('revoke',jsonb_build_object('group',g,'user',editor_id));
 perform set_config('request.jwt.claim.sub',editor_id::text,true);
 begin
   perform public.viagens_collaboration_v1('push',payload);
   raise exception 'revoked editor wrote';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 perform public.viagens_collaboration_v1('delete',jsonb_build_object('group',g));
end $$;
rollback;
