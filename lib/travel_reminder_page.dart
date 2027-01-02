import 'package:material_ui/material_ui.dart';

import 'itinerary.dart';
import 'travel_bridge.dart';
import 'travel_mode.dart';
import 'trips.dart';

class TravelReminderEditor extends StatefulWidget {
  const TravelReminderEditor({super.key,required this.tripId,required this.bridge,required this.defaultZone,this.activity,this.presetDay,this.presetCategory,this.defaultLead=60});
  final int tripId;
  final TravelBridge bridge;
  final String? defaultZone;
  final ActivityMoment? activity;
  final String? presetDay;
  final ReminderCategory? presetCategory;
  final int defaultLead;
  @override
  State<TravelReminderEditor> createState()=>_TravelReminderEditorState();
}

class _TravelReminderEditorState extends State<TravelReminderEditor>{
  late ReminderCategory _category=widget.presetCategory??(widget.activity==null?ReminderCategory.general:ReminderCategory.itinerary);
  late final _day=TextEditingController(text:widget.activity==null?(widget.presetDay==null?'':formatDate(widget.presetDay)):formatDate(widget.activity!.activity.day));
  late final _time=TextEditingController(text:widget.activity==null?'09:00':formatClock(widget.activity!.activity.minute));
  late final _zone=TextEditingController(text:widget.activity?.activity.zone.trim().isNotEmpty==true?widget.activity!.activity.zone:widget.defaultZone??'');
  late int _lead=widget.defaultLead;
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
      if(mounted){
        setState(()=>_busy=false);
        WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)Navigator.of(context).pop(true);});
      }
    }catch(_){
      if(mounted)setState(()=>_error='Não foi possível agendar. Confira fuso, data futura e categoria habilitada.');
    }finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  Widget build(BuildContext context)=>PopScope<bool>(canPop:!_busy,child:Scaffold(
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
  ));
}

