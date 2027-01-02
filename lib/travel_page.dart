import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'finance.dart';
import 'finance_page.dart';
import 'itinerary.dart';
import 'itinerary_page.dart';
import 'packing.dart';
import 'packing_page.dart';
import 'places.dart';
import 'reservations.dart';
import 'reservations_page.dart';
import 'travel_bridge.dart';
import 'travel_mode.dart';
import 'trips.dart';

class TravelPage extends StatefulWidget {
  const TravelPage({
    super.key,required this.trip,required this.store,
    this.bridge=const TravelBridge(),this.initialCategory,
  });

  final Trip trip;
  final TravelModeStore store;
  final TravelBridge bridge;
  final ReminderCategory? initialCategory;

  @override
  State<TravelPage> createState()=>_TravelPageState();
}

class _TravelPageState extends State<TravelPage> with WidgetsBindingObserver {
  List<ItineraryActivity> _activities=[];
  List<FinanceEntry> _expenses=[];
  List<SavedPlace> _places=[];
  List<TripReminder> _reminders=[];
  List<ActivityMoment> _moments=[];
  String? _zone;
  String? _day;
  String? _error;
  String? _weatherError;
  WeatherForecast? _weather;
  bool _busy=false;
  bool _weatherBusy=false;
  bool _allowed=false;
  bool _routeOpen=false;
  bool _loaded=false;
  bool _initialOpened=false;
  Timer? _clock;
  DateTime _now=DateTime.now().toUtc();
  int _revision=0;
  int get _id=>widget.trip.id!;
  Object get _store=>widget.store;

  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startClock();

  }

  void _startClock(){
    _clock?.cancel();
    _clock=Timer.periodic(const Duration(minutes:1),(_)=>_refreshClock());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed){
      _refreshClock();
      _refreshReminders();
      _startClock();
    }else{
      _clock?.cancel();
    }
  }

  @override
  void dispose(){
    _revision++;
    _clock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load()async{
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try{
      final store=_store;
      final zone=await widget.store.loadTravelData(_id,'zone');
      final activities=store is ItineraryStore?await store.listActivities(_id):<ItineraryActivity>[];
      final expenses=store is FinanceStore?recentExpenses(await store.listFinance(_id)):<FinanceEntry>[];
      final places=store is PlaceStore?await store.listPlaces():<SavedPlace>[];
      final weather=await WeatherRepository(widget.store).cached(_id);
      if(!mounted)return;
      setState((){
        _zone=zone?['zone'] as String?;
        _activities=activities;_expenses=expenses;_places=places;_weather=weather;
        _loaded=true;
      });
      await _refreshClock();
      await _refreshReminders();
    }catch(_){
      if(mounted){setState(()=>_error='Não foi possível abrir o modo viagem. Seus dados foram preservados.');}
    }finally{
      if(mounted){
        setState(()=>_busy=false);
        if(!_initialOpened && widget.initialCategory!=null){
          _initialOpened=true;
          WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_openCategory(widget.initialCategory!);});
        }
      }
    }
  }

  Future<void> _refreshClock()async{
    final token=++_revision;
    final now=DateTime.now().toUtc();
    final zone=_zone;
    final activities=List<ItineraryActivity>.of(_activities);
    final days=<String,String?>{};
    Future<String?> dayFor(String value) async {
      if(days.containsKey(value))return days[value];
      String? day;
      try{day=await widget.bridge.civilDay(value,now);}catch(_){}
      days[value]=day;
      return day;
    }
    final day=zone==null?null:await dayFor(zone);
    final moments=<ActivityMoment>[];
    for(final activity in activities){
      if(!mounted||token!=_revision)return;
      final explicit=activity.zone.trim();
      final chosen=explicit.isEmpty?zone:explicit;
      String? localDay;
      DateTime? at;
      if(chosen!=null){
        localDay=await dayFor(chosen);
        if(localDay!=null&&activity.minute!=null){
          try{at=await widget.bridge.resolve(activity.day,activity.minute!,chosen);}catch(_){}
        }
      }
      moments.add(ActivityMoment(activity,localDay,at));
    }
    if(mounted&&token==_revision){
      setState((){_now=now;_day=day;_moments=moments;});
    }
  }

  Future<void> _refreshReminders()async{
    try{
      final allowed=await widget.bridge.permission();
      final reminders=await widget.bridge.list(_id);
      if(mounted)setState((){_allowed=allowed;_reminders=reminders;});
    }catch(_){
      if(mounted)setState(()=>_allowed=false);
    }
  }

  Future<void> _setZone()async{
    if(_busy||_routeOpen)return;
    _routeOpen=true;
    final controller=TextEditingController(text:_zone??'');
    try{
      final selected=await showDialog<String>(
        context:context,
        builder:(dialogContext)=>AlertDialog(
          scrollable:true,
          title:const Text('Fuso da viagem'),
          content:Column(mainAxisSize:MainAxisSize.min,children:[
            const Text('Informe um identificador IANA, como America/Fortaleza ou Europe/Tallinn. Também aceita UTC-03:00. Atividades com fuso próprio usam esse fuso.'),
            const SizedBox(height:12),
            TextField(controller:controller,decoration:const InputDecoration(labelText:'Fuso horário')),
            TextButton(onPressed:()async{
              try{
                final zone=await widget.bridge.deviceZone();
                if(dialogContext.mounted)controller.text=zone;
              }catch(_){}
            },child:const Text('Usar fuso atual do aparelho')),
          ]),
          actions:[
            TextButton(onPressed:()=>Navigator.of(dialogContext).pop(),child:const Text('Cancelar')),
            FilledButton(onPressed:()=>Navigator.of(dialogContext).pop(controller.text.trim()),child:const Text('Salvar')),
          ],
        ),
      );
      if(!mounted||selected==null)return;
      if(await widget.bridge.civilDay(selected,DateTime.now().toUtc())==null){
        if(mounted)setState(()=>_error='Fuso inválido. Use IANA ou um deslocamento UTC.');
        return;
      }
      await widget.store.saveTravelData(_id,'zone',{'zone':selected});
      if(mounted){
        setState((){_zone=selected;_error=null;});
        await _refreshClock();
      }
    }catch(_){if(mounted)setState(()=>_error='Não foi possível salvar o fuso.');}
    finally{controller.dispose();_routeOpen=false;}
  }

  Future<void> _openCategory(ReminderCategory category)async{
    if(_routeOpen)return;
    final store=_store;
    Widget? page;
    switch(category){
      case ReminderCategory.itinerary:
        if(store is ItineraryStore)page=ItineraryPage(trip:widget.trip,store:store);
      case ReminderCategory.reservations:
      case ReminderCategory.documents:
        if(store is ReservationStore)page=ReservationsPage(trip:widget.trip,store:store,travelDay:_day);
      case ReminderCategory.packing:
        if(store is PackingStore)page=PackingPage(trip:widget.trip,store:store);
      case ReminderCategory.general:
        return;
    }
    if(page==null)return;
    _routeOpen=true;
    try{
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>page!));
      if(mounted)await _load();
    }finally{_routeOpen=false;}
  }

  Future<void> _finance()async{
    final store=_store;
    if(_routeOpen||store is! FinanceStore)return;
    _routeOpen=true;
    try{
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>FinancePage(trip:widget.trip,store:store)));
      if(mounted)await _load();
    }finally{_routeOpen=false;}
  }

  Future<void> _reminder({ActivityMoment? activity})async{
    if(_routeOpen||_busy)return;
    _routeOpen=true;
    try{
      final result=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:(_)=>_ReminderEditor(
        tripId:_id,bridge:widget.bridge,defaultZone:_zone,
        activity:activity,
      )));
      if(mounted&&result==true)await _refreshReminders();
    }finally{_routeOpen=false;}
  }

  Future<void> _removeReminder(TripReminder reminder)async{
    if(_busy||_routeOpen)return;
    setState(()=>_busy=true);
    try{await widget.bridge.remove(reminder.key);await _refreshReminders();}
    catch(_){if(mounted)setState(()=>_error='Não foi possível cancelar o lembrete.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _chooseWeather()async{
    if(_weatherBusy||_routeOpen||_busy)return;
    _routeOpen=true;
    Coordinates? point;
    try{
      point=await Navigator.of(context).push<Coordinates>(MaterialPageRoute(builder:(_)=>_WeatherPlacePage(places:_places)));
    }finally{_routeOpen=false;}
    if(mounted&&point!=null)await _fetchWeather(point);
  }

  Future<void> _fetchWeather(Coordinates point)async{
    if(_weatherBusy)return;
    setState((){_weatherBusy=true;_weatherError=null;});
    try{
      final result=await WeatherRepository(widget.store).get(_id,point);
      if(mounted)setState(()=>_weather=result);
    }catch(_){
      if(mounted)setState(()=>_weatherError='Previsão indisponível ou limite de uma consulta por hora atingido. A previsão anterior, se houver, continua identificada.');
    }finally{if(mounted)setState(()=>_weatherBusy=false);}
  }

  Widget _heading(String text)=>Padding(
    padding:const EdgeInsets.only(top:18,bottom:8),
    child:Text(text,style:Theme.of(context).textTheme.titleLarge),
  );

  Widget _activityCard(ActivityMoment moment,{bool next=false}){
    final activity=moment.activity;
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(next)const Text('Próxima atividade com horário confirmado'),
        Text(activity.title,style:Theme.of(context).textTheme.titleMedium),
        Text('${formatDate(activity.day)} · ${formatClock(activity.minute)}'),
        Text('Fuso: ${activity.zone.trim().isNotEmpty?activity.zone:_zone??'não definido'}'),
        if(activity.place.isNotEmpty)Text(activity.place),
        if(activity.duration!=null)Text('${activity.duration} min'),
        if(activity.minute!=null&&moment.at==null)const Text('Horário não resolvido; revise o fuso.'),
        if(moment.at!=null&&moment.at!.isAfter(_now))
          TextButton(onPressed:_busy?null:()=>_reminder(activity:moment),child:const Text('Criar lembrete')),
      ],
    )));
  }

  Widget _forecast(){
    final weather=_weather;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(weather==null)const Text('Nenhum destino selecionado para previsão.'),
      if(weather!=null)...[
        Text('Destino: ${weather.point.display} · ${weather.timezone}'),
        Text('Consulta: ${weather.checked.toLocal().toString().substring(0,16)} (hora do aparelho)'),
        if(!weather.fresh(_now))const Text('Previsão em cache, consultada há mais de uma hora.'),
        for(final day in weather.days)
          Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
            crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(formatDate(day.date),style:Theme.of(context).textTheme.titleMedium),
              Text(day.condition),
              Text('Mínima: ${day.min?.toStringAsFixed(0)??'—'} °C · Máxima: ${day.max?.toStringAsFixed(0)??'—'} °C'),
              Text('Probabilidade máxima de chuva: ${day.rain?.toStringAsFixed(0)??'—'}%'),
            ],
          ))),
        TextButton(onPressed:_weatherBusy?null:()=>_fetchWeather(weather.point),child:const Text('Atualizar previsão')),
      ],
      if(_weatherBusy)const LinearProgressIndicator(),
      if(_weatherError!=null)Text(_weatherError!),
      OutlinedButton(onPressed:_weatherBusy?null:_chooseWeather,child:const Text('Escolher destino para clima')),
      TextButton(onPressed:()async{
        try{await widget.bridge.attribution();}catch(_){}
      },child:const Text('Dados meteorológicos: Open-Meteo (CC BY 4.0)')),
    ]);
  }

  @override
  Widget build(BuildContext context){
    final agenda=TravelAgenda(_moments,_now);
    final store=_store;
    return Scaffold(
      appBar:AppBar(title:const Text('Modo viagem')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        Text(widget.trip.title,style:Theme.of(context).textTheme.headlineSmall),
        Text('${widget.trip.destination}, ${widget.trip.country}'),
        if(_day!=null)Text('Hoje na viagem: ${formatDate(_day)}'),
        Text(_zone==null?'Defina o fuso da viagem para calcular o dia local.':'Fuso da viagem: $_zone'),
        TextButton(onPressed:_busy?null:_setZone,child:const Text('Configurar fuso')),
        if(_busy)const LinearProgressIndicator(),
        if(_error!=null)...[Text(_error!),TextButton(onPressed:_busy?null:_load,child:const Text('Tentar novamente'))],
        if(_loaded)...[
          _heading('Agora e a seguir'),
          if(agenda.upcoming!=null)_activityCard(agenda.upcoming!,next:true)
          else const Text('Nenhuma próxima atividade com horário e fuso confirmados.'),
          if(agenda.unresolved>0)Text('${agenda.unresolved} atividade(s) com dia ou horário não resolvido. Revise no roteiro.'),
          _heading('Hoje no roteiro'),
          if(agenda.today.isEmpty)const Text('Nenhuma atividade localizada no dia atual.'),
          for(final moment in agenda.today)_activityCard(moment),
          if(store is ItineraryStore)
            OutlinedButton(onPressed:_busy?null:()=>_openCategory(ReminderCategory.itinerary),child:const Text('Abrir roteiro')),
          _heading('Acessos rápidos'),
          if(store is ReservationStore)
            FilledButton(onPressed:_busy?null:()=>_openCategory(ReminderCategory.reservations),child:const Text('Reservas e documentos protegidos')),
          if(store is ReservationStore)const Text('Autentique-se para consultar reservas do dia, códigos, PDFs e validades. Nenhum conteúdo do cofre é carregado nesta tela.'),
          if(store is PackingStore)
            OutlinedButton(onPressed:_busy?null:()=>_openCategory(ReminderCategory.packing),child:const Text('Bagagem e checklist')),
          _heading('Despesas recentes'),
          if(_expenses.isEmpty)const Text('Nenhuma despesa contratada cadastrada.'),
          for(final expense in _expenses)
            Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(expense.title,style:Theme.of(context).textTheme.titleMedium),
              Text('Contratado: ${money(expense.actual!,expense.currency)}'),
              Text('Pago: ${money(expense.paidAmount,expense.currency)}'),
              Text(expense.date==null?'Sem data cadastrada':'Primeira parcela: ${formatDate(expense.date)}'),
            ]))),
          if(store is FinanceStore)FilledButton(onPressed:_busy?null:_finance,child:const Text('Registrar ou consultar despesa')),
          _heading('Lembretes'),
          Text(_allowed?'Notificações habilitadas no aparelho.':'Notificações desativadas; você ainda pode usar o modo viagem.'),
          const Text('Lembretes locais, sem conteúdo privado. O Android pode atrasar a entrega. Não substituem alarmes críticos de embarque.'),
          FilledButton(onPressed:_busy?null:()=>_reminder(),child:const Text('Novo lembrete')),
          TextButton(onPressed:()async{
            try{await widget.bridge.settings();}catch(_){}
          },child:const Text('Ajustes de notificações do Android')),
          if(_reminders.isEmpty)const Text('Nenhum lembrete agendado.'),
          for(final reminder in _reminders)
            Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text(reminder.category.label,style:Theme.of(context).textTheme.titleMedium),
              Text('${reminder.at.toLocal().toString().substring(0,16)} (hora do aparelho)'),
              TextButton(onPressed:_busy?null:()=>_removeReminder(reminder),child:const Text('Cancelar lembrete')),
            ]))),
          _heading('Previsão do tempo'),
          _forecast(),
        ],
      ])),
    );
  }
}

class _ReminderEditor extends StatefulWidget {
  const _ReminderEditor({required this.tripId,required this.bridge,required this.defaultZone,this.activity});
  final int tripId;
  final TravelBridge bridge;
  final String? defaultZone;
  final ActivityMoment? activity;
  @override
  State<_ReminderEditor> createState()=>_ReminderEditorState();
}

class _ReminderEditorState extends State<_ReminderEditor>{
  late ReminderCategory _category=widget.activity==null?ReminderCategory.general:ReminderCategory.itinerary;
  late final _day=TextEditingController(text:widget.activity==null?'':formatDate(widget.activity!.activity.day));
  late final _time=TextEditingController(text:widget.activity==null?'09:00':formatClock(widget.activity!.activity.minute));
  late final _zone=TextEditingController(text:widget.activity?.activity.zone.trim().isNotEmpty==true?widget.activity!.activity.zone:widget.defaultZone??'');
  int _lead=60;
  bool _busy=false;
  String? _error;
  @override
  void dispose(){_day.dispose();_time.dispose();_zone.dispose();super.dispose();}
  Future<void> _save()async{
    if(_busy)return;
    final day=fromBrazilianDate(_day.text);
    final minute=parseClock(_time.text);
    if(day==null||minute==null||_zone.text.trim().isEmpty){
      setState(()=>_error='Confira data, horário e fuso.');return;
    }
    setState((){_busy=true;_error=null;});
    try{
      final instant=await widget.bridge.resolve(day,minute,_zone.text.trim());
      if(instant==null)throw StateError('Horário inválido');
      final at=instant.subtract(Duration(minutes:_lead));
      if(!at.isAfter(DateTime.now().toUtc()))throw StateError('Horário já passou');
      if(!await widget.bridge.permission(request:true)){
        if(mounted)setState(()=>_error='Permissão não concedida. Ative notificações nos Ajustes do Android para agendar.');
        return;
      }
      if(!mounted)return;
      await widget.bridge.schedule(TripReminder(manualReminderKey(widget.tripId,_category,at),widget.tripId,_category,at));
      if(mounted)Navigator.of(context).pop(true);
    }catch(_){
      if(mounted)setState(()=>_error='Não foi possível agendar. Confira fuso, data futura e categoria habilitada.');
    }finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Agendar lembrete')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(20),children:[
      const Text('O lembrete é uma cópia do horário escolhido. Se o roteiro ou a reserva mudar, cancele e agende novamente. Notificações não contêm nomes nem códigos.'),
      DropdownButton<ReminderCategory>(isExpanded:true,itemHeight:null,value:_category,
        items:[for(final c in ReminderCategory.values)DropdownMenuItem(value:c,child:Text(c.label))],
        onChanged:_busy?null:(v){if(v!=null)setState(()=>_category=v);}),
      TextField(controller:_day,enabled:!_busy,decoration:const InputDecoration(labelText:'Data do compromisso',hintText:'dd/mm/aaaa')),
      const SizedBox(height:12),
      TextField(controller:_time,enabled:!_busy,decoration:const InputDecoration(labelText:'Horário local',hintText:'hh:mm')),
      const SizedBox(height:12),
      TextField(controller:_zone,enabled:!_busy,decoration:const InputDecoration(labelText:'Fuso IANA ou UTC±hh:mm')),
      TextButton(onPressed:_busy?null:()async{
        try{final zone=await widget.bridge.deviceZone();if(mounted)_zone.text=zone;}catch(_){}
      },child:const Text('Usar fuso do aparelho')),
      const Text('Antecedência'),
      DropdownButton<int>(isExpanded:true,value:_lead,items:const[
        DropdownMenuItem(value:0,child:Text('No horário')),
        DropdownMenuItem(value:30,child:Text('30 minutos antes')),
        DropdownMenuItem(value:60,child:Text('1 hora antes')),
        DropdownMenuItem(value:180,child:Text('3 horas antes')),
        DropdownMenuItem(value:1440,child:Text('1 dia antes')),
        DropdownMenuItem(value:10080,child:Text('7 dias antes')),
        DropdownMenuItem(value:43200,child:Text('30 dias antes')),
      ],onChanged:_busy?null:(v){if(v!=null)setState(()=>_lead=v);}),
      if(_error!=null)Text(_error!),
      if(_busy)const LinearProgressIndicator(),
      FilledButton(onPressed:_busy?null:_save,child:const Text('Agendar e permitir notificações')),
    ])),
  );
}

class _WeatherPlacePage extends StatefulWidget{
  const _WeatherPlacePage({required this.places});
  final List<SavedPlace> places;
  @override
  State<_WeatherPlacePage> createState()=>_WeatherPlacePageState();
}
class _WeatherPlacePageState extends State<_WeatherPlacePage>{
  final _lat=TextEditingController();
  final _lon=TextEditingController();
  String? _error;
  @override
  void dispose(){_lat.dispose();_lon.dispose();super.dispose();}
  void _choose(Coordinates point){
    Navigator.of(context).pop(point);
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Destino da previsão')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Ao escolher um destino, apenas as coordenadas arredondadas serão enviadas ao Open-Meteo. Não usamos o GPS para consultar a previsão.'),
      for(final place in widget.places.where((p)=>p.point!=null))
        ListTile(title:Text(place.name),subtitle:Text(place.address),onTap:()=>_choose(place.point!)),
      TextField(controller:_lat,decoration:const InputDecoration(labelText:'Latitude'),keyboardType:const TextInputType.numberWithOptions(decimal:true,signed:true)),
      const SizedBox(height:12),
      TextField(controller:_lon,decoration:const InputDecoration(labelText:'Longitude'),keyboardType:const TextInputType.numberWithOptions(decimal:true,signed:true)),
      if(_error!=null)Text(_error!),
      FilledButton(onPressed:(){
        final point=Coordinates.parse(_lat.text,_lon.text);
        if(point==null){setState(()=>_error='Coordenadas inválidas.');return;}
        _choose(point);
      },child:const Text('Consultar previsão')),
    ])),
  );
}
