import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'backup.dart';
import 'itinerary.dart';
import 'travel_bridge.dart';
import 'trips.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key,required this.store,required this.trips});
  final BackupStore store;
  final List<Trip> trips;
  @override
  State<BackupPage> createState()=>_BackupPageState();
}

class _BackupPageState extends State<BackupPage>{
  static const _channel=MethodChannel('br.com.miau.viagens/portable-backup');
  final _selected=<int>{};
  bool _covers=true,_finance=false,_packing=true,_busy=false,_changed=false;
  String? _message;
  TravelBackup? _preview;

  Future<String?> _password({required bool create}) async {
    return showDialog<String>(context:context,builder:(_)=>_PasswordDialog(create:create));
  }

  Future<void> _export()async{
    if(_busy||_selected.isEmpty)return;
    setState((){_busy=true;_message=null;_preview=null;});
    Uint8List? plaintext;
    try{
      final snapshot=await widget.store.prepareBackup(BackupSelection(
        widget.trips.where((t)=>_selected.contains(t.id)).map((t)=>t.id!).toList(),
        covers:_covers,finance:_finance,packing:_packing,
      ));
      plaintext=snapshot.encode();
      if(!mounted)return;
      final confirm=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
        scrollable:true,title:const Text('Conferir backup'),
        content:Text('${snapshot.trips.length} viagem(ns), ${snapshot.records} registros. '
          'Capas: ${(snapshot.coverBytes/1048576).toStringAsFixed(2)} MiB. '
          'Arquivo cifrado: ${((plaintext!.length+48)/1048576).toStringAsFixed(2)} MiB. '
          'Cofre, reservas, diário, fotos, sessão e espaços compartilhados não estão incluídos.'),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancelar')),
          FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Definir senha')),
        ],
      ));
      if(confirm!=true||!mounted)return;
      final password=await _password(create:true);
      if(password==null||!mounted)return;
      final sealed=await _channel.invokeMethod<Uint8List>('encrypt',{'bytes':plaintext,'password':password});
      if(sealed==null||sealed.length>backupFileLimit)throw const FormatException('Arquivo inválido');
      final saved=await _channel.invokeMethod<bool>('export',sealed);
      if(mounted)setState(()=>_message=saved==true?'Arquivo cifrado gravado e conferido.':'Exportação cancelada.');
    }on FormatException catch(e){
      if(mounted)setState(()=>_message=e.message);
    }catch(_){if(mounted)setState(()=>_message='Não foi possível exportar. Confira os limites e o destino. Os dados locais foram mantidos.');}
    finally{if (plaintext != null) { plaintext.fillRange(0,plaintext.length,0); }if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _import()async{
    if(_busy)return;
    setState((){_busy=true;_preview=null;_message=null;});
    Uint8List? plaintext;
    try{
      final archive=await _channel.invokeMethod<Uint8List>('import');
      if(archive==null||!mounted)return;
      if(archive.length>backupFileLimit)throw const FormatException('Arquivo acima do limite');
      final password=await _password(create:false);
      if(password==null||!mounted)return;
      plaintext=await _channel.invokeMethod<Uint8List>('decrypt',{'bytes':archive,'password':password});
      if(plaintext==null)throw const FormatException('Arquivo inválido');
      final preview=TravelBackup.decode(plaintext);
      if(mounted)setState(()=>_preview=preview);
    }catch(_){if(mounted)setState(()=>_message='Não foi possível abrir: senha incorreta, arquivo danificado ou formato incompatível. Nada foi restaurado.');}
    finally{if (plaintext != null) plaintext.fillRange(0,plaintext.length,0);if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _restore()async{
    final preview=_preview;
    if(_busy||preview==null)return;
    setState((){_busy=true;_message=null;});
    try{
      final count=await widget.store.restoreBackup(preview);
      if(mounted)setState((){_changed=_changed||count>0;_preview=null;
        _message=count==0?'Este mesmo conteúdo já foi restaurado neste aparelho.':'$count viagem(ns) restaurada(s) como novas cópias. Nada existente foi substituído.';});
    }catch(_){if(mounted)setState(()=>_message='Restauração não concluída. Nenhuma viagem existente foi substituída.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  @override
  Widget build(BuildContext context)=>PopScope<bool>(
    canPop:false,
    onPopInvokedWithResult:(didPop,_) {
      if(!didPop&&!_busy)Navigator.of(context).pop(_changed);
    },
    child:Scaffold(appBar:AppBar(title:const Text('Backup portátil'),leading:IconButton(
      tooltip:'Voltar',onPressed:_busy?null:()=>Navigator.of(context).pop(_changed),icon:const Icon(Icons.arrow_back),
    )),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Exporte viagens selecionadas em um arquivo cifrado por senha, sem depender de conta. Guarde a senha: não há recuperação.'),
      if(_busy)const LinearProgressIndicator(),
      if(_message!=null)Semantics(liveRegion:true,child:Text(_message!)),
      Text('Exportar',style:Theme.of(context).textTheme.titleLarge),
      if(widget.trips.isEmpty)const Text('Nenhuma viagem cadastrada.'),
      for(final trip in widget.trips.where((t)=>t.id!=null))
        CheckboxListTile(title:Text(trip.title),subtitle:Text(trip.destination),value:_selected.contains(trip.id),
          onChanged:_busy?null:(v)=>setState((){if(v==true){_selected.add(trip.id!);}else{_selected.remove(trip.id);}})),
      CheckboxListTile(title:const Text('Incluir capas'),value:_covers,onChanged:_busy?null:(v)=>setState(()=>_covers=v==true)),
      CheckboxListTile(title:const Text('Incluir orçamento e despesas'),value:_finance,onChanged:_busy?null:(v)=>setState(()=>_finance=v==true)),
      CheckboxListTile(title:const Text('Incluir bagagem e malas'),value:_packing,onChanged:_busy?null:(v)=>setState(()=>_packing=v==true)),
      const Text('Roteiro e dados básicos incluídos. Limite: 100 viagens, 10 MiB em capas, 16 MiB de dados já serializados.'),
      FilledButton(onPressed:_busy||_selected.isEmpty?null:_export,child:const Text('Preparar backup')),
      const Divider(),
      Text('Restaurar',style:Theme.of(context).textTheme.titleLarge),
      const Text('As viagens serão importadas como novas cópias. O arquivo precisa da senha original.'),
      OutlinedButton(onPressed:_busy?null:_import,child:const Text('Escolher arquivo de backup')),
      if(_preview!=null)...[
        Text('${_preview!.trips.length} viagem(ns) verificadas · ${_preview!.records} registros'),
        for(final item in _preview!.trips)Text(item.trip.title),
        FilledButton(onPressed:_busy?null:_restore,child:const Text('Restaurar como novas viagens')),
        TextButton(onPressed:_busy?null:()=>setState(()=>_preview=null),child:const Text('Descartar prévia')),
      ],
    ]))),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.create});
  final bool create;
  @override
  State<_PasswordDialog> createState()=>_PasswordDialogState();
}
class _PasswordDialogState extends State<_PasswordDialog>{
  final _password=TextEditingController(),_repeat=TextEditingController();
  String? _error;
  @override
  void dispose(){_password.clear();_repeat.clear();_password.dispose();_repeat.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(
    scrollable:true,title:Text(widget.create?'Senha do backup':'Desbloquear backup'),
    content:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('Use uma senha exclusiva de pelo menos 12 caracteres.'),
      TextField(controller:_password,obscureText:true,autocorrect:false,enableSuggestions:false,maxLength:256,
        decoration:const InputDecoration(labelText:'Senha')),
      if(widget.create)TextField(controller:_repeat,obscureText:true,autocorrect:false,enableSuggestions:false,maxLength:256,
        decoration:const InputDecoration(labelText:'Repita a senha')),
      if(_error!=null)Text(_error!),
    ]),actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancelar')),
      FilledButton(onPressed:(){
        final value=_password.text;
        if(value.length<12||value.length>256||(widget.create&&value!=_repeat.text)){
          setState(()=>_error='Confira o tamanho e a confirmação da senha.');return;
        }
        Navigator.pop(context,value);
      },child:const Text('Continuar')),
    ]);
}

class CalendarHandoffPage extends StatefulWidget {
  const CalendarHandoffPage({super.key,required this.trips,required this.store});
  final List<Trip> trips;
  final ItineraryStore store;
  @override
  State<CalendarHandoffPage> createState()=>_CalendarHandoffPageState();
}
class _CalendarHandoffPageState extends State<CalendarHandoffPage>{
  static const _channel=MethodChannel('br.com.miau.viagens/portable-backup');
  List<ItineraryActivity> _activities=[];
  int? _trip;
  bool _busy=false;
  String? _message;
  final _opened=<int>{};
  Future<void> _load(int? id)async{
    if(id==null||_busy)return;
    setState((){_trip=id;_busy=true;_activities=[];_message=null;});
    try{
      final items=await widget.store.listActivities(id);
      if(mounted)setState(()=>_activities=items);
    }catch(_){if(mounted)setState(()=>_message='Não foi possível abrir o roteiro.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _send(ItineraryActivity a)async{
    if(_busy)return;
    setState((){_busy=true;_message=null;});
    try{
      final allDay=a.minute==null;
      final zone=a.zone.trim();
      if(!allDay&&zone.isEmpty){
        if(mounted)setState(()=>_message='Defina o fuso da atividade no roteiro antes de enviá-la.');
        return;
      }
      final start=allDay?parseCivilDate(a.day):await const TravelBridge().resolve(a.day,a.minute!,zone);
      if(start==null)throw const FormatException();
      final end=start.add(allDay?const Duration(days:1):Duration(minutes:a.duration??60));
      if(!mounted)return;
      final yes=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
        scrollable:true,title:const Text('Abrir evento na agenda?'),
        content:Text('Serão enviados título, dia e horário de "${a.title}". '
          '${!allDay&&a.duration==null?'Duração sugerida: 1 hora, editável na agenda. ':''}'
          '${_opened.contains(a.id)?'Este item já foi aberto nesta sessão. Confira se já existe na agenda para evitar duplicatas. ':''}'
          'Você escolhe a agenda (inclusive Google, se disponível) e confirma o salvamento. Não há sincronização automática.'),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancelar')),
          FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Abrir agenda')),
        ],
      ));
      if(yes!=true||!mounted)return;
      await _channel.invokeMethod<bool>('calendar',{'title':a.title,'start':start.millisecondsSinceEpoch,
        'end':end.millisecondsSinceEpoch,'allDay':allDay});
      if(mounted)setState((){if(a.id!=null)_opened.add(a.id!);_message='Editor da agenda aberto. O aplicativo externo confirma se o evento foi salvo.';});
    }catch(_){if(mounted)setState(()=>_message='Agenda indisponível ou horário inválido. Nenhum salvamento foi confirmado.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Integrações')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      Text('Agenda do Android / Google Agenda',style:Theme.of(context).textTheme.titleLarge),
      const Text('Abra um evento por vez no editor de uma agenda instalada. Sem acesso de leitura, permissão de calendário ou envio automático.'),
      DropdownButton<int>(isExpanded:true,itemHeight:null,value:_trip,hint:const Text('Escolher viagem'),
        items:[for(final t in widget.trips.where((t)=>t.id!=null))DropdownMenuItem(value:t.id,child:Text(t.title))],
        onChanged:_busy?null:_load),
      if(_busy)const LinearProgressIndicator(),
      if(_message!=null)Text(_message!),
      for(final a in _activities)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(a.title),Text('${formatDate(a.day)} · ${formatClock(a.minute)}'),
          OutlinedButton(onPressed:_busy?null:()=>_send(a),child:Text(_opened.contains(a.id)?'Abrir novamente (confira duplicatas)':'Abrir na agenda')),
        ],
      ))),
      const Divider(),
      const Text('Miau Duo, Carro, Remédios e Miauboxd'),
      const Text('Importação direta indisponível: não foi confirmado um contrato de recebimento de viagens nesses aplicativos. Nenhum dado será enviado por links de login ou conexão.'),
    ])));
}
