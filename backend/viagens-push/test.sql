begin;
set local role authenticated;
do $$
declare u uuid:='10000000-0000-4000-8000-000000000001';
 e uuid:='10000000-0000-4000-8000-000000000002';
 v uuid:='10000000-0000-4000-8000-000000000003';
 stranger uuid:='10000000-0000-4000-8000-000000000004';
 g uuid:='20000000-0000-4000-8000-000000000010';
 o uuid:='30000000-0000-4000-8000-000000000010';
 code text; payload jsonb; ticket uuid;
begin
 perform auth.test_as(u);
 perform set_config('request.path','/rpc/viagens_collaboration_v1',true);
 perform set_config('request.method','POST',true);
 perform miau_oauth_private.pre_request();
 perform set_config('request.path','/rpc/viagens_push_bind_v1',true);
 perform miau_oauth_private.pre_request();
 perform set_config('request.path','/rpc/viagens_push_ticket_v1',true);
 perform miau_oauth_private.pre_request();
 perform set_config('request.path','/miau_backups',true);
 begin perform miau_oauth_private.pre_request(); raise exception 'unrelated route allowed';
 exception when insufficient_privilege then null; end;
 perform set_config('request.path','/rpc/viagens_cover_authorized',true);
 perform miau_oauth_private.pre_request();
 perform set_config('request.method','GET',true);
 begin perform miau_oauth_private.pre_request(); raise exception 'GET allowed';
 exception when insufficient_privilege then null; end;
 if not public.viagens_push_bind_v1('synthetic_owner_token_000001',true) then raise exception 'owner bind'; end if;
 perform public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Test'));
 code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'))->>'code';
 perform auth.test_as(e);
 perform public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Editor'));
 if not public.viagens_push_bind_v1('synthetic_editor_token_000002',true) then raise exception 'editor bind'; end if;
 if public.viagens_push_bind_v1('synthetic_owner_token_000001',true) then raise exception 'token stolen'; end if;
 perform auth.test_as(u);
 code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','viewer'))->>'code';
 perform auth.test_as(v);
 perform public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Viewer'));
 if not public.viagens_push_bind_v1('synthetic_viewer_token_000003',true) then raise exception 'viewer bind'; end if;
 perform auth.test_as(stranger);
 if not public.viagens_push_bind_v1('synthetic_stranger_token_000004',true) then raise exception 'stranger bind'; end if;
 if public.viagens_push_ticket_v1(g,o) is not null then raise exception 'stranger ticket'; end if;
 perform auth.test_as(e,'99999999-0000-4000-8000-000000000001');
 begin perform public.viagens_push_bind_v1('synthetic_wrong_app_token_000005',true); raise exception 'wrong app bind';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(e);
 payload:=jsonb_build_object('group',g,'operation',o,'base',0,'items',jsonb_build_array(
  jsonb_build_object('id','40000000-0000-4000-8000-000000000001','kind','task','title','Changed','detail','','day',null,'done',false)));
 if public.viagens_collaboration_v1('push',payload)->>'accepted'<>'true' then raise exception 'push failed'; end if;
 ticket:=public.viagens_push_ticket_v1(g,o);
 if ticket is null then raise exception 'no true-change ticket'; end if;
 if public.viagens_push_ticket_v1(g,o) is not null then raise exception 'duplicate ticket'; end if;
 begin perform public.viagens_push_claim_v1(ticket); raise exception 'client obtained tokens';
 exception when insufficient_privilege then null; end;
 perform auth.test_as(v);
 if public.viagens_push_ticket_v1(g,o) is not null then raise exception 'viewer ticket'; end if;
 -- Turn off notifications before the service claim.
 if not public.viagens_push_bind_v1(null,false) then raise exception 'disable'; end if;
 perform set_config('fixture.ticket',ticket::text,true);
end $$;
reset role;
set local role service_role;
do $$
declare targets jsonb; t uuid:=current_setting('fixture.ticket')::uuid;
begin
 targets:=public.viagens_push_claim_v1(t);
 if targets<>'["synthetic_owner_token_000001"]'::jsonb then raise exception 'wrong peer targets'; end if;
 if public.viagens_push_claim_v1(t)<>'[]'::jsonb then raise exception 'replay'; end if;
end $$;
reset role;
set local role authenticated;
do $$
declare e uuid:='10000000-0000-4000-8000-000000000002';
 u uuid:='10000000-0000-4000-8000-000000000001';
 g uuid:='20000000-0000-4000-8000-000000000010';
 o uuid:=gen_random_uuid(); items jsonb; payload jsonb;
begin
 perform auth.test_as(e);
 items:=public.viagens_collaboration_v1('get',jsonb_build_object('group',g))->'items';
 payload:=jsonb_build_object('group',g,'operation',o,'base',1,'items',items);
 if public.viagens_collaboration_v1('push',payload)->>'accepted'<>'true' then raise exception 'no-op push'; end if;
 if public.viagens_push_ticket_v1(g,o) is not null then raise exception 'no-op hint'; end if;
 perform auth.test_as(u);
 perform public.viagens_collaboration_v1('revoke',jsonb_build_object('group',g,'user',e));
 perform auth.test_as(e);
 if public.viagens_push_ticket_v1(g,o) is not null then raise exception 'revoked sender'; end if;
end $$;
reset role;
rollback;
select 'viagens-push-contract-ok' as validation;

begin;
set local role authenticated;
do $$
declare u uuid:='10000000-0000-4000-8000-000000000001';
 e uuid:='10000000-0000-4000-8000-000000000002';
 g uuid:='20000000-0000-4000-8000-000000000011';
 o uuid:=gen_random_uuid(); code text; t uuid;
begin
 perform auth.test_as(u);
 perform public.viagens_collaboration_v1('create',jsonb_build_object('id',g,'title','Consent'));
 code:=public.viagens_collaboration_v1('invite',jsonb_build_object('group',g,'role','editor'))->>'code';
 perform public.viagens_push_bind_v1('synthetic_owner_token_000001',true);
 perform auth.test_as(e);
 perform public.viagens_collaboration_v1('join',jsonb_build_object('code',code,'name','Editor'));
 perform public.viagens_collaboration_v1('push',jsonb_build_object('group',g,'operation',o,'base',0,'items',jsonb_build_array(
  jsonb_build_object('id','40000000-0000-4000-8000-000000000001','kind','task','title','Updated','detail','','day',null,'done',false))));
 t:=public.viagens_push_ticket_v1(g,o);
 if t is null then raise exception 'missing ticket for consent test'; end if;
 perform set_config('fixture.ticket',t::text,true);
end $$;
reset role;
update auth.oauth_consents set revoked_at=now() where user_id='10000000-0000-4000-8000-000000000001';
set local role service_role;
do $$begin
 if public.viagens_push_claim_v1(current_setting('fixture.ticket')::uuid)<>'[]'::jsonb
 then raise exception 'revoked consent received push'; end if;
end $$;
reset role;
set local role authenticated;
do $$begin
 perform auth.test_as('10000000-0000-4000-8000-000000000001');
 begin perform public.viagens_push_bind_v1('synthetic_invalid_token_1234',true);
 raise exception 'revoked consent bound'; exception when insufficient_privilege then null; end;
end $$;
reset role;
rollback;
select 'viagens-push-consent-revocation-ok' as validation;
