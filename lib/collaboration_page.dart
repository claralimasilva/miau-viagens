import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'collaboration.dart';
import 'cover_cloud.dart';
import 'itinerary.dart';
import 'trips.dart';

Future<bool> _confirm(BuildContext context,String title,String description) async =>
  await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
    scrollable:true,title:Text(title),content:Text(description),actions:[
      TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancelar')),
      FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Confirmar')),
    ],
  ))??false;

class CollaborationPage extends StatelessWidget {
  const CollaborationPage({super.key,required this.store,this.trip,this.itinerary});
  final CollaborationStore store;
  final Trip? trip;
  final ItineraryStore? itinerary;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar:AppBar(title:const Text('Viagens compartilhadas')),
    body:SafeArea(child:ListenableBuilder(listenable:CoverCloud.instance,builder:(context,_){
      final account=CoverCloud.instance.owner;
      if(!CoverCloud.configured)return const Padding(
        padding:EdgeInsets.all(20),
        child:Text('A colaboração ainda não está habilitada neste APK. Suas viagens pessoais continuam disponíveis.'),
      );
      if(account==null)return Padding(padding:const EdgeInsets.all(20),child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const Text('Entre na Conta Miau para participar de viagens compartilhadas. Suas viagens pessoais não são enviadas automaticamente.'),
          FilledButton(onPressed:CoverCloud.instance.busy?null:()async{
            try{await CoverCloud.instance.startLogin();}catch(_){}
          },child:const Text('Entrar na Conta Miau')),
          if(CoverCloud.instance.message!=null)Text(CoverCloud.instance.message!),
        ],
      ));
      return _Groups(key:ValueKey(account),account:account,store:store,trip:trip,itinerary:itinerary);
    })),
  );
}

class _Groups extends StatefulWidget{
  const _Groups({super.key,required this.account,required this.store,this.trip,this.itinerary});
  final String account;
  final CollaborationStore store;
  final Trip? trip;
  final ItineraryStore? itinerary;
  @override
  State<_Groups> createState()=>_GroupsState();
}

class _GroupsState extends State<_Groups>{
  List<SharedGroup>? _groups;
  int _pending=0;
  bool _busy=false;
  String? _error;
  late final _title=TextEditingController(text:widget.trip?.title);
  final _code=TextEditingController();
  final _name=TextEditingController();
  String _createId=collaborationId();

  @override
  void initState(){super.initState();_load();}
  @override
  void dispose(){_title.dispose();_code.dispose();_name.dispose();super.dispose();}
  Future<Map<String,dynamic>> _call(String action,Map<String,Object?> args)=>
      CoverCloud.instance.collaboration(widget.account,action,args);

  Future<void> _load()async{
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try{
      final pending=await widget.store.listSharedDraftGroups(widget.account);
      if(mounted)setState(()=>_pending=pending.length);
      final json=await _call('list',{});
      final groups=(json['groups'] as List).map((g)=>SharedGroup.fromJson(Map<String,dynamic>.from(g as Map))).toList();
      // Clear pending content for memberships that no longer exist, only after a successful authorized list.
      final available=groups.map((g)=>g.id).toSet();
      final revoked=pending.where((id)=>!available.contains(id)).toList();
      for(final id in revoked){await widget.store.clearSharedDraft(widget.account,id);}
      if(mounted)setState((){_groups=groups;_pending=pending.length-revoked.length;
        if(revoked.isNotEmpty)_error='O acesso a um espaço foi encerrado. A fila correspondente foi removida.';});
    }catch(_){if(mounted)setState((){_groups=null;_error='Não foi possível verificar o acesso. As alterações pendentes continuam guardadas nesta conta.';});}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _create()async{
    final title=_title.text.trim();
    if(_busy||title.isEmpty||title.length>120)return;
    if(!await _confirm(context,'Criar viagem compartilhada?','O nome será enviado à Conta Miau. Nenhum outro dado da viagem pessoal será enviado.')||!mounted)return;
    setState(()=>_busy=true);
    SharedWorkspace? result;
    try{result=SharedWorkspace.fromJson(await _call('create',{'id':_createId,'title':title}));_createId=collaborationId();_title.clear();}
    catch(_){if(mounted)setState(()=>_error='Não foi possível criar. Tente novamente com o mesmo formulário.');}
    finally{if(mounted)setState(()=>_busy=false);}
    if(mounted&&result!=null)await _open(result.group);
  }

  Future<void> _join()async{
    final code=_code.text.trim().toLowerCase(),name=_name.text.trim();
    if(_busy||!RegExp(r'^[a-f0-9]{64}$').hasMatch(code)||name.isEmpty||name.length>80){
      setState(()=>_error='Confira o código de convite e o nome de exibição.');return;
    }
    if(!await _confirm(context,'Aceitar convite?','Seu nome de exibição será visível aos membros deste espaço.')||!mounted)return;
    setState(()=>_busy=true);
    SharedWorkspace? result;
    try{result=SharedWorkspace.fromJson(await _call('join',{'code':code,'name':name}));_code.clear();_name.clear();}
    catch(_){if(mounted)setState(()=>_error='Convite inválido, expirado ou indisponível. Atualize a lista se já tiver aceitado.');}
    finally{if(mounted)setState(()=>_busy=false);}
    if(mounted&&result!=null)await _open(result.group);
  }

  Future<void> _open(SharedGroup group)async{
    if(_busy)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_Workspace(
      group:group,account:widget.account,store:widget.store,trip:widget.trip,itinerary:widget.itinerary,
    )));
    if(mounted)await _load();
  }

  @override
  Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Espaços compartilhados são separados das viagens pessoais. Compartilhe somente o que deseja que o grupo veja. Cofre, diário e fotos não são enviados.'),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!),
    Text('$_pending espaço(s) com alterações pendentes neste aparelho.'),
    TextButton(onPressed:_busy?null:_load,child:const Text('Atualizar viagens compartilhadas')),
    for(final group in _groups??<SharedGroup>[])
      Card(child:ListTile(title:Text(group.title),subtitle:Text(_role(group.role)),onTap:_busy?null:()=>_open(group))),
    if(_groups?.isEmpty==true)const Text('Nenhuma viagem compartilhada.'),
    const SizedBox(height:16),
    Text('Criar espaço',style:Theme.of(context).textTheme.titleLarge),
    TextField(controller:_title,maxLength:120,enabled:!_busy,decoration:const InputDecoration(labelText:'Nome da viagem compartilhada')),
    FilledButton(onPressed:_busy?null:_create,child:const Text('Criar')),
    const SizedBox(height:16),
    Text('Participar por convite',style:Theme.of(context).textTheme.titleLarge),
    TextField(controller:_code,maxLength:64,enabled:!_busy,autocorrect:false,enableSuggestions:false,decoration:const InputDecoration(labelText:'Código do convite')),
    TextField(controller:_name,maxLength:80,enabled:!_busy,decoration:const InputDecoration(labelText:'Seu nome no grupo')),
    FilledButton(onPressed:_busy?null:_join,child:const Text('Entrar na viagem')),
  ]);
}

String _role(String role)=>switch(role){'owner'=>'Proprietário','editor'=>'Editor',_=>'Leitor'};

class _Workspace extends StatefulWidget{
  const _Workspace({required this.group,required this.account,required this.store,this.trip,this.itinerary});
  final SharedGroup group;
  final String account;
  final CollaborationStore store;
  final Trip? trip;
  final ItineraryStore? itinerary;
  @override
  State<_Workspace> createState()=>_WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> with WidgetsBindingObserver{
  SharedWorkspace? _remote;
  SharedDraft? _draft;
  bool _busy=false;
  bool _conflict=false;
  bool _routeOpen=false;
  String? _error;
  String get _id=>widget.group.id;
  bool get _sameAccount=>CoverCloud.instance.owner==widget.account;
  bool get _editable=>_sameAccount&&_remote?.group.canEdit==true&&!_conflict;
  List<SharedItem> get _items=>_draft?.items??_remote?.items??[];
  Future<Map<String,dynamic>> _call(String action,Map<String,Object?> args)=>
    CoverCloud.instance.collaboration(widget.account,action,{'group':_id,...args});

  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CoverCloud.instance.addListener(_accountChanged);
    _load();
  }
  void _accountChanged(){
    if(mounted&&!_sameAccount)setState((){_remote=null;_draft=null;_error='A conta foi alterada.';});
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed&&!_busy&&!_routeOpen&&_sameAccount)_load();
  }
  @override
  void dispose(){
    CoverCloud.instance.removeListener(_accountChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load()async{
    if(_busy||!_sameAccount)return;
    setState((){_busy=true;_error=null;});
    try{
      final draft=await widget.store.loadSharedDraft(widget.account,_id);
      final remote=SharedWorkspace.fromJson(await _call('get',{}));
      if(!mounted||!_sameAccount)return;
      setState((){_remote=remote;_draft=draft;_conflict=draft!=null&&draft.revision!=remote.revision;});
    }catch(_){
      if(mounted)setState((){_remote=null;_draft=null;_error='Não foi possível validar sua participação. A fila local foi preservada; reconecte para verificar o acesso.';});
    }finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _stage(List<SharedItem> items,{bool rebase=false})async{
    if(_busy||!_sameAccount||_remote?.group.canEdit!=true||(!rebase&&_conflict))return;
    if(!validSharedItems(items)){setState(()=>_error='Limite de 200 itens ou tamanho do espaço excedido.');return;}
    final remote=_remote!;
    final current=_draft;
    final draft=SharedDraft(_id,collaborationId(),rebase?remote.revision:current?.revision??remote.revision,
      rebase?remote.items:current?.base??remote.items,items);
    setState(()=>_busy=true);
    try{
      await widget.store.saveSharedDraft(widget.account,draft);
      if(mounted&&_sameAccount)setState((){_draft=draft;_conflict=false;_error=null;});
    }catch(_){if(mounted)setState(()=>_error='Não foi possível guardar a alteração. A fila anterior foi mantida.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _sync()async{
    final draft=_draft;
    if(_busy||draft==null||!_sameAccount||_remote?.group.canEdit!=true)return;
    setState(()=>_busy=true);
    try{
      // Retry the exact operation even when the revision changed: it may already have committed.
      final response=await _call('push',draft.pushArgs());
      if(response['accepted']==true){
        await widget.store.clearSharedDraft(widget.account,_id);
      }
      final remote=SharedWorkspace.fromJson(await _call('get',{}));
      if(!mounted||!_sameAccount)return;
      setState((){_remote=remote;_draft=response['accepted']==true?null:draft;
        _conflict=response['accepted']!=true;_error=_conflict?'O grupo foi alterado. Revise o conflito antes de enviar.':null;});
    }catch(_){if(mounted)setState((){_remote=null;_draft=null;_error='Envio não confirmado. Reconecte e verifique o acesso; a fila persistente será conferida novamente.';});}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _resolve()async{
    final draft=_draft,remote=_remote;
    if(draft==null||remote==null||_busy||_routeOpen||!remote.group.canEdit)return;
    final merge=mergeShared(draft.base,draft.items,remote.items);
    _routeOpen=true;
    try{
      final result=await Navigator.of(context).push<List<SharedItem>>(MaterialPageRoute(builder:(_)=>_ConflictPage(merge:merge)));
      if(mounted&&result!=null)await _stage(result,rebase:true);
    }finally{_routeOpen=false;}
  }

  Future<void> _discard()async{
    if(_busy||!_sameAccount||!await _confirm(context,'Descartar alterações pendentes?','A versão do grupo será mantida. Suas alterações ainda não confirmadas serão removidas deste aparelho.')||!mounted)return;
    setState(()=>_busy=true);
    try{await widget.store.clearSharedDraft(widget.account,_id);if(mounted)setState((){_draft=null;_conflict=false;_error=null;});}
    catch(_){if(mounted)setState(()=>_error='Não foi possível remover a fila.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _edit([SharedItem? initial])async{
    if(!_editable||_busy||_routeOpen)return;
    _routeOpen=true;
    try{
      final item=await Navigator.of(context).push<SharedItem>(MaterialPageRoute(builder:(_)=>_ItemEditor(initial:initial)));
      if(mounted&&item!=null)await _stage([for(final old in _items)if(old.id!=item.id)old,item]);
    }finally{_routeOpen=false;}
  }

  Future<void> _import()async{
    if(!_editable||_busy||_routeOpen||widget.trip?.id==null||widget.itinerary==null)return;
    _routeOpen=true;
    try{
      final activities=await widget.itinerary!.listActivities(widget.trip!.id!);
      if(!mounted)return;
      final selected=await Navigator.of(context).push<List<SharedItem>>(MaterialPageRoute(builder:(_)=>_ImportPage(activities:activities)));
      if(mounted&&selected!=null)await _stage([..._items,...selected]);
    }catch(_){if(mounted)setState(()=>_error='Não foi possível abrir o roteiro pessoal.');}
    finally{_routeOpen=false;}
  }

  Future<void> _invite(String role)async{
    if(_busy||_remote?.group.isOwner!=true||!_sameAccount)return;
    setState(()=>_busy=true);
    try{
      final response=await _call('invite',{'role':role});
      if(!mounted||!_sameAccount)return;
      final code=response['code'] as String;
      await showDialog<void>(context:context,builder:(context)=>AlertDialog(
        scrollable:true,title:Text('Convite de ${_role(role)}'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('Uso único, válido por 24 horas. Envie apenas à pessoa convidada.'),
          SelectableText(code),
        ]),actions:[
          TextButton(onPressed:()async{await Clipboard.setData(ClipboardData(text:code));},child:const Text('Copiar código')),
          FilledButton(onPressed:()=>Navigator.pop(context),child:const Text('Fechar')),
        ],
      ));
    }catch(_){if(mounted)setState(()=>_error='Não foi possível gerar convite.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _admin(String action,String label,{String? user,bool exit=false})async{
    if(_busy||!_sameAccount||!await _confirm(context,label,'A alteração afeta o espaço compartilhado. As viagens pessoais não serão alteradas.')||!mounted)return;
    setState(()=>_busy=true);
    try{
      final result=await _call(action,{if(user!=null)'user':user});
      if(exit){
        await widget.store.clearSharedDraft(widget.account,_id);
        if(mounted)Navigator.pop(context);
      }else if(mounted&&_sameAccount){setState(()=>_remote=SharedWorkspace.fromJson(result));}
    }catch(_){if(mounted)setState(()=>_error='Não foi possível confirmar a alteração. Atualize o espaço.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  @override
  Widget build(BuildContext context){
    final remote=_remote;
    return Scaffold(appBar:AppBar(title:const Text('Espaço compartilhado')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        if(!_sameAccount)const Text('A conta mudou. Volte e entre novamente.')
        else...[
          if(_busy)const LinearProgressIndicator(),
          if(_error!=null)Text(_error!),
          TextButton(onPressed:_busy?null:_load,child:const Text('Verificar acesso e atualizar')),
          if(remote!=null)...[
            Text(remote.group.title,style:Theme.of(context).textTheme.headlineSmall),
            Text('${_role(remote.group.role)} · Revisão ${remote.revision}'),
            if(_draft!=null)...[
              const Text('Alterações guardadas neste aparelho, ainda não confirmadas no grupo.'),
              FilledButton(onPressed:_busy||!remote.group.canEdit?null:_sync,child:const Text('Sincronizar alterações')),
              if(_conflict)OutlinedButton(onPressed:_busy||!remote.group.canEdit?null:_resolve,child:const Text('Revisar conflito')),
              TextButton(onPressed:_busy?null:_discard,child:const Text('Descartar alterações pendentes')),
            ],
            if(remote.group.canEdit)...[
              FilledButton(onPressed:_busy||!_editable?null:()=>_edit(),child:const Text('Adicionar item compartilhado')),
              if(widget.trip!=null&&widget.itinerary!=null)
                OutlinedButton(onPressed:_busy||!_editable?null:_import,child:const Text('Copiar atividades do roteiro pessoal')),
            ],
            if(_items.isEmpty)const Text('Nenhum item compartilhado.'),
            for(final kind in SharedKind.values)...[
              if(_items.any((i)=>i.kind==kind))Text(kind.label,style:Theme.of(context).textTheme.titleLarge),
              for(final item in _items.where((i)=>i.kind==kind))
                Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  Text(item.title,style:Theme.of(context).textTheme.titleMedium),
                  if(item.day!=null)Text(formatDate(item.day)),
                  if(item.detail.isNotEmpty)Text(item.detail),
                  CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('Concluído'),value:item.done,
                    onChanged:_busy||!_editable?null:(v)=>_stage([for(final old in _items)if(old.id==item.id)
                      SharedItem(id:old.id,kind:old.kind,title:old.title,day:old.day,detail:old.detail,done:v==true)else old])),
                  if(remote.group.canEdit)Wrap(spacing:8,children:[
                    TextButton(onPressed:_busy||!_editable?null:()=>_edit(item),child:const Text('Editar')),
                    TextButton(onPressed:_busy||!_editable?null:()async{
                      if(await _confirm(context,'Remover item?','A exclusão será enviada ao grupo ao sincronizar.')&&mounted)await _stage(_items.where((i)=>i.id!=item.id).toList());
                    },child:const Text('Remover')),
                  ]),
                ]))),
            ],
            const SizedBox(height:16),
            Text('Participantes',style:Theme.of(context).textTheme.titleLarge),
            const Text('Proprietário · controle de acesso'),
            for(final member in remote.members)
              Card(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                ListTile(title:Text(member['name'] as String),subtitle:Text(_role(member['role'] as String))),
                if(remote.group.isOwner)TextButton(onPressed:_busy?null:()=>_admin('revoke','Revogar participante?',user:member['id'] as String),child:const Text('Revogar acesso')),
              ])),
            if(remote.group.isOwner)...[
              OutlinedButton(onPressed:_busy?null:()=>_invite('editor'),child:const Text('Convidar editor')),
              OutlinedButton(onPressed:_busy?null:()=>_invite('viewer'),child:const Text('Convidar leitor')),
              TextButton(onPressed:_busy?null:()=>_admin('cancel_invites','Cancelar todos os convites?'),child:const Text('Cancelar convites ativos')),
              TextButton(onPressed:_busy?null:()=>_admin('delete','Excluir espaço para todos?',exit:true),child:const Text('Excluir espaço compartilhado')),
            ]else TextButton(onPressed:_busy?null:()=>_admin('leave','Sair deste espaço?',exit:true),child:const Text('Sair da viagem compartilhada')),
          ],
        ],
      ])));
  }
}

class _ItemEditor extends StatefulWidget{
  const _ItemEditor({this.initial});
  final SharedItem? initial;
  @override
  State<_ItemEditor> createState()=>_ItemEditorState();
}
class _ItemEditorState extends State<_ItemEditor>{
  late final _title=TextEditingController(text:widget.initial?.title);
  late final _day=TextEditingController(text:widget.initial?.day==null?'':formatDate(widget.initial!.day));
  late final _detail=TextEditingController(text:widget.initial?.detail);
  late SharedKind _kind=widget.initial?.kind??SharedKind.activity;
  String? _error;
  @override
  void dispose(){_title.dispose();_day.dispose();_detail.dispose();super.dispose();}
  void _save(){
    final day=fromBrazilianDate(_day.text);
    final item=SharedItem(id:widget.initial?.id??collaborationId(),kind:_kind,title:_title.text.trim(),day:day,detail:_detail.text.trim(),done:widget.initial?.done??false);
    if(!item.valid||(_day.text.trim().isNotEmpty&&day==null)){setState(()=>_error='Confira título, data e detalhes.');return;}
    Navigator.pop(context,item);
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Item compartilhado')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Visível para todos os participantes. Não inclua documentos, dados de saúde, códigos de reserva ou informações bancárias.'),
      DropdownButton<SharedKind>(value:_kind,isExpanded:true,itemHeight:null,items:[
        for(final kind in SharedKind.values)DropdownMenuItem(value:kind,child:Text(kind.label)),
      ],onChanged:(v){if(v!=null)setState(()=>_kind=v);}),
      TextField(controller:_title,maxLength:120,decoration:const InputDecoration(labelText:'Título')),
      TextField(controller:_day,decoration:const InputDecoration(labelText:'Data opcional (dd/mm/aaaa)')),
      TextField(controller:_detail,maxLength:500,maxLines:4,decoration:const InputDecoration(labelText:'Detalhes compartilhados')),
      if(_kind==SharedKind.expense)const Text('Anotação de despesa, não altera os saldos ou pagamentos pessoais.'),
      if(_error!=null)Text(_error!),
      FilledButton(onPressed:_save,child:const Text('Guardar alteração local')),
    ])));
}

class _ImportPage extends StatefulWidget{
  const _ImportPage({required this.activities});
  final List<ItineraryActivity> activities;
  @override
  State<_ImportPage> createState()=>_ImportPageState();
}
class _ImportPageState extends State<_ImportPage>{
  final _selected=<int>{};
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Selecionar atividades')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Somente título, data e horário das atividades selecionadas serão copiados. Local, notas e documentos não serão enviados. As cópias não alteram o roteiro pessoal.'),
      for(var i=0;i<widget.activities.length;i++)
        CheckboxListTile(title:Text(widget.activities[i].title),subtitle:Text(formatDate(widget.activities[i].day)),value:_selected.contains(i),
          onChanged:(v)=>setState((){if(v==true){_selected.add(i);}else{_selected.remove(i);}})),
      FilledButton(onPressed:_selected.isEmpty?null:()=>Navigator.pop(context,[
        for(final i in _selected)SharedItem(id:collaborationId(),kind:SharedKind.activity,title:widget.activities[i].title,
          day:widget.activities[i].day,detail:formatClock(widget.activities[i].minute)),
      ]),child:const Text('Copiar seleção para a fila')),
    ])));
}

class _ConflictPage extends StatefulWidget{
  const _ConflictPage({required this.merge});
  final SharedMerge merge;
  @override
  State<_ConflictPage> createState()=>_ConflictPageState();
}
class _ConflictPageState extends State<_ConflictPage>{
  final _choices=<String,bool>{};
  String _describe(SharedItem? i)=>i==null?'Item excluído':'${i.title}\n${i.kind.label} · ${i.day??'Sem data'}\n${i.detail}\n${i.done?'Concluído':'Pendente'}';
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Revisar alterações')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      Text('${widget.merge.items.length} item(ns) mesclado(s) sem conflito. Escolha a versão de cada item conflitante.'),
      for(final c in widget.merge.conflicts)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Sua versão:\n${_describe(c.local)}'),
        OutlinedButton(onPressed:()=>setState(()=>_choices[c.id]=true),child:Text(_choices[c.id]==true?'Sua versão selecionada':'Manter sua versão')),
        Text('Versão do grupo:\n${_describe(c.remote)}'),
        OutlinedButton(onPressed:()=>setState(()=>_choices[c.id]=false),child:Text(_choices[c.id]==false?'Versão do grupo selecionada':'Manter versão do grupo')),
      ]))),
      FilledButton(onPressed:_choices.length!=widget.merge.conflicts.length?null:(){
        final items=[...widget.merge.items];
        for(final c in widget.merge.conflicts){
          final item=_choices[c.id]==true?c.local:c.remote;
          if(item!=null)items.add(item);
        }
        Navigator.pop(context,items);
      },child:const Text('Guardar resolução para sincronizar')),
    ])));
}
