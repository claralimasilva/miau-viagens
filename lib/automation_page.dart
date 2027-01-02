import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'automation.dart';
import 'calendar_sync.dart';
import 'miau_glyph.dart';
import 'offline_cities.dart';
import 'places.dart';
import 'trips.dart';

/// Local prefix suggestions only. No address service request while typing.
class CitySuggestions extends StatefulWidget {
  const CitySuggestions({super.key,required this.controller,required this.onSelected,
    this.enabled = true,this.search});
  final TextEditingController controller;
  final ValueChanged<PlaceMatch> onSelected;
  final bool enabled;
  final Future<List<PlaceMatch>> Function(String)? search;
  @override
  State<CitySuggestions> createState()=>_CitySuggestionsState();
}
class _CitySuggestionsState extends State<CitySuggestions> {
  Timer? _timer;
  int _generation=0;
  String _last='';
  List<PlaceMatch> _matches=[];
  bool _selecting=false;
  bool _running=false;
  bool _queued=false;

  @override
  void initState(){
    super.initState();
    _last=widget.controller.text;
    widget.controller.addListener(_change);
  }
  @override
  void didUpdateWidget(covariant CitySuggestions old){
    super.didUpdateWidget(old);
    if(old.controller!=widget.controller){
      old.controller.removeListener(_change);
      widget.controller.addListener(_change);
      _change();
    }
    if(!widget.enabled){_timer?.cancel();_generation++;_queued=false;_matches=[];}
  }
  void _change(){
    final query=widget.controller.text.trim();
    if(_last==query)return;
    _last=query;
    _timer?.cancel();
    _generation++;
    _queued=false;
    if(mounted)setState(()=>_matches=[]);
    if(_selecting||!widget.enabled||query.split(',').first.trim().length<2||query.length>200)return;
    _timer=Timer(const Duration(milliseconds:350),_search);
  }
  Future<void> _search()async{
    if(!mounted||!widget.enabled)return;
    if(_running){_queued=true;return;}
    final token=_generation;
    final query=_last;
    _running=true;
    try{
      final matches=await (widget.search ?? const OfflineCityIndex().search)(query);
      if(mounted&&widget.enabled&&token==_generation)setState(()=>_matches=matches.take(5).toList());
    }catch(_){/* The manual field and explicit search stay available. */}
    finally{
      _running=false;
      if(mounted&&_queued){_queued=false;unawaited(_search());}
    }
  }
  @override
  void dispose(){
    _timer?.cancel();_generation++;
    widget.controller.removeListener(_change);
    super.dispose();
  }
  @override
  Widget build(BuildContext context){
    if(!widget.enabled||_matches.isEmpty)return const SizedBox.shrink();
    return Card(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Padding(padding:EdgeInsets.fromLTRB(12,8,12,0),
        child:Text('Sugestões de cidades · $offlineCityCredit')),
      for(final match in _matches)
        ListTile(title:Text(match.name),subtitle:Text(match.address),
          onTap:(){
            _selecting=true;_generation++;_timer?.cancel();_queued=false;
            setState(()=>_matches=[]);
            try{widget.onSelected(match);}finally{_selecting=false;}
          }),
    ]));
  }
}

class CalendarTripPicker extends StatefulWidget {
  const CalendarTripPicker({super.key,this.source=const CalendarTripSource()});
  final CalendarTripSource source;
  @override
  State<CalendarTripPicker> createState()=>_CalendarTripPickerState();
}
class _CalendarTripPickerState extends State<CalendarTripPicker>{
  List<CalendarChoice>? _calendars;
  String? _calendar,_error;
  bool _busy=false;
  late DateTime _from=DateTime.now().subtract(const Duration(days:30));
  late DateTime _to=DateTime.now().add(const Duration(days:180));
  List<CalendarTripSeed>? _events;
  String _filter='';

  Future<void> _connect()async{
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try{
      if(!await widget.source.provider.allowed(request:true))throw StateError('Permissão');
      final choices=await widget.source.provider.calendars();
      if(mounted)setState((){
        _calendars=choices;
        _calendar=choices.length==1?choices.single.key:null;
        _events=null;
      });
    }catch(_){if(mounted)setState(()=>_error='Não foi possível acessar a Google Agenda. Confira as permissões e a conta sincronizada no Android.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _date(bool start)async{
    final chosen=await showDatePicker(context:context,initialDate:start?_from:_to,
      firstDate:DateTime(1900),lastDate:DateTime(2200,12,31),helpText:'Selecionar data',cancelText:'Cancelar',confirmText:'Confirmar');
    if(chosen==null||!mounted)return;
    setState((){
      if(start){_from=chosen;if(_to.isBefore(chosen))_to=chosen;}
      else{_to=chosen;if(_from.isAfter(chosen))_from=chosen;}
      _events=null;
    });
  }
  Future<void> _load()async{
    if(_busy||_calendar==null)return;
    setState((){_busy=true;_events=null;_error=null;});
    try{
      final events=await widget.source.events(_calendar!,_from,_to);
      if(mounted)setState(()=>_events=events);
    }on FormatException catch(e){if(mounted)setState(()=>_error=e.message);}
    catch(_){if(mounted)setState(()=>_error='Não foi possível ler os eventos. Confira a agenda e tente novamente.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  String _dateText(DateTime value)=>formatDate('${value.year.toString().padLeft(4,'0')}-${value.month.toString().padLeft(2,'0')}-${value.day.toString().padLeft(2,'0')}');
  @override
  Widget build(BuildContext context){
    final query=normalizedSearch(_filter);
    final visible=_events?.where((e)=>normalizedSearch('${e.title} ${e.place}').contains(query)).toList();
    return Scaffold(appBar:AppBar(title:const Text('Escolher pela Google Agenda')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        const Text('Escolha um evento ou período de viagem. Só o evento escolhido preenche o formulário. Nenhum evento será criado ou alterado.'),
        FilledButton(onPressed:_busy?null:_connect,child:Text(_calendars==null?'Escolher agenda Google':'Atualizar agendas')),
        if(_calendars?.isEmpty==true)const Text('Nenhuma agenda Google sincronizada e gravável disponível.'),
        if(_calendars?.isNotEmpty==true)...[
          DropdownButton<String>(isExpanded:true,itemHeight:null,value:_calendar,
            hint:const Text('Escolher agenda'),
            items:[for(final c in _calendars!)DropdownMenuItem(value:c.key,child:Text(c.label))],
            onChanged:_busy?null:(v)=>setState((){_calendar=v;_events=null;})),
          const SizedBox(height:8),
          OutlinedButton(onPressed:_busy?null:()=>_date(true),child:Text('De ${_dateText(_from)}')),
          const SizedBox(height:8),
          OutlinedButton(onPressed:_busy?null:()=>_date(false),child:Text('Até ${_dateText(_to)}')),
          const SizedBox(height:8),
          FilledButton(onPressed:_busy||_calendar==null?null:_load,child:const Text('Buscar eventos')),
        ],
        if(_busy)const LinearProgressIndicator(),
        if(_error!=null)Text(_error!),
        if(visible!=null)...[
          TextField(decoration:const InputDecoration(labelText:'Filtrar por viagem ou destino',prefixIcon:MiauGlyph('magnifying-glass')),
            onChanged:(v)=>setState(()=>_filter=v)),
          const Text('Até 100 eventos não recorrentes. Confira datas e destino.'),
          if(visible.isEmpty)const Text('Nenhum evento encontrado neste filtro.'),
          for(final event in visible)Card(child:ListTile(title:Text(event.title),
            subtitle:Text('${formatDate(event.start)} – ${formatDate(event.end)}${event.place.isEmpty?'':'\n${event.place}'}'),
            trailing:const MiauGlyph('caret-right'),
            onTap:()=>Navigator.pop(context,event))),
        ],
      ])));
  }
}

class StoragePage extends StatefulWidget{
  const StoragePage({super.key,required this.store,required this.places});
  final StorageInspectionStore store;
  final PlaceStore places;
  @override
  State<StoragePage> createState()=>_StoragePageState();
}
class _StoragePageState extends State<StoragePage>{
  StorageUsage? _usage;
  Map<String,int>? _payloads;
  bool _busy=false;
  String? _message;
  @override
  void initState(){super.initState();_refresh();}
  Future<void> _refresh()async{
    if(_busy)return;
    setState((){_busy=true;_message=null;});
    try{
      final usage=await const AutomationBridge().storage();
      final payloads=await widget.store.storagePayloads();
      if(mounted)setState((){_usage=usage;_payloads=payloads;});
    }catch(_){if(mounted)setState(()=>_message='Não foi possível medir o armazenamento. Nenhum arquivo foi alterado.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _cleanSearch()async{
    if(_busy)return;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      scrollable:true,title:const Text('Limpar cache de buscas?'),
      content:const Text('Remove apenas resultados temporários de pesquisa de endereços. Lugares salvos, viagens, documentos e mapas baixados são mantidos. O banco pode reservar espaço para reutilização.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Limpar cache'))],
    ));
    if(yes!=true||!mounted)return;
    setState(()=>_busy=true);
    try{await widget.places.clearPlaceSearch();}
    catch(_){if(mounted)setState(()=>_message='Não foi possível limpar o cache.');return;}
    finally{if(mounted)setState(()=>_busy=false);}
    if(mounted)await _refresh();
  }
  String _size(int bytes)=>bytes<1024?'$bytes B':'${(bytes/1048576).toStringAsFixed(2)} MiB';
  @override
  Widget build(BuildContext context){
    final usage=_usage;
    const labels={'database':'Banco de dados e arquivos auxiliares','covers':'Capas de viagens',
      'maps':'Arquivos de mapas identificados','cache':'Cache e código temporário','other':'Outros dados internos'};
    return Scaffold(appBar:AppBar(title:const Text('Armazenamento')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        const Text('Medição dos arquivos internos do Miau Viagens. Não inclui o APK, arquivos exportados ou dados de outros aplicativos.'),
        if(_busy)const LinearProgressIndicator(),
        if(_message!=null)Text(_message!),
        if(usage!=null)...[
          const SizedBox(height:12),
          Text(_size(usage.total),style:Theme.of(context).textTheme.headlineMedium),
          Text(usage.partial?'Medição parcial · alguns arquivos não puderam ser lidos':'Total medido no aparelho'),
          for(final key in StorageUsage.categories)Padding(padding:const EdgeInsets.only(top:12),child:Column(
            crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('${labels[key]} · ${_size(usage.bytes[key]!)}'),
              const SizedBox(height:4),
              LinearProgressIndicator(value:usage.total==0?0:usage.bytes[key]!/usage.total),
            ])),
          if(usage.total>100*1048576)const Padding(padding:EdgeInsets.only(top:12),
            child:Text('Mais de 100 MiB: vale revisar fotos, anexos e regiões offline. Este é um alerta de revisão, não um limite obrigatório.')),
          const SizedBox(height:16),
          Text('Conteúdo dentro do banco',style:Theme.of(context).textTheme.titleMedium),
          const Text('Valores lógicos, já incluídos no total do banco. Não somar novamente.'),
          for(final entry in _payloads?.entries??const <MapEntry<String,int>>[])ListTile(
            contentPadding:EdgeInsets.zero,title:Text(entry.key),subtitle:Text(_size(entry.value))),
        ],
        const SizedBox(height:12),
        OutlinedButton(onPressed:_busy?null:_refresh,child:const Text('Medir novamente')),
        const SizedBox(height:8),
        OutlinedButton(onPressed:_busy?null:_cleanSearch,child:const Text('Limpar cache de buscas')),
        const SizedBox(height:8),
        OutlinedButton(onPressed:_busy?null:()async{
          try{await const AutomationBridge().systemStorage();}
          catch(_){if(mounted)setState(()=>_message='Ajustes do Android indisponíveis.');}
        },child:const Text('Armazenamento nos ajustes do Android')),
        const Text('Para liberar mapas offline, remova regiões na tela de mapa. Exclua fotos e documentos somente nos módulos correspondentes. Nenhum dado pessoal é apagado automaticamente.'),
      ])));
  }
}

Future<LocationSuggestion?> chooseLocationSuggestion(BuildContext context) async {
  final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
    scrollable:true,title:const Text('Sugerir pela localização atual?'),
    content:const Text('Usaremos uma posição aproximada uma única vez. O serviço de endereços do Android pode consultar a rede para sugerir cidade, região e país. Nada será salvo até sua confirmação. Não há rastreamento em segundo plano.'),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Usar localização'))],
  ));
  if(confirmed!=true)return null;
  if(!context.mounted)return null;
  return const AutomationBridge().location();
}
