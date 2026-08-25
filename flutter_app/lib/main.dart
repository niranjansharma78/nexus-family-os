import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'file_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const supabaseUrl=String.fromEnvironment('SUPABASE_URL');
  const supabaseKey=String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  if(supabaseUrl.isEmpty || supabaseKey.isEmpty){
    throw StateError('SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY are required.');
  }
  await Supabase.initialize(url:supabaseUrl,anonKey:supabaseKey);
  CurrencyState.autoDetect();
  runApp(const NexusApp());
}

String nexusAuthMessage(Object error){
  final raw=error.toString().toLowerCase();
  if(raw.contains('failed host lookup') || raw.contains('socketexception') ||
     raw.contains('authretryablefetchexception')){
    return 'Unable to reach the secure login service. Check your internet connection and try again.';
  }
  if(raw.contains('not authenticated'))return 'Your login session expired. Please sign in again.';
  if(raw.contains('invalid login credentials'))return 'Email or password is incorrect.';
  if(raw.contains('email not confirmed'))return 'Please verify your email before signing in.';
  if(raw.contains('user already registered') || raw.contains('already been registered')){
    return 'An account already exists for this email. Sign in instead.';
  }
  return 'We could not complete sign-in. Please try again.';
}

class NexusAuth {
  static SupabaseClient get client=>Supabase.instance.client;
  static Future<void> signOut()async{
    await client.auth.signOut();
    Api.token=null;
    final prefs=await SharedPreferences.getInstance();
    await prefs.remove('token');
  }
}

class NexusRefresh {
  static final ValueNotifier<int> expenses=ValueNotifier<int>(0);
  static final ValueNotifier<int> family=ValueNotifier<int>(0);
  static void expenseChanged()=>expenses.value++;
  static void familyChanged()=>family.value++;
}

class CurrencyState {
  static const Map<String,String> symbols={
    'INR':'₹','USD':'\$','GBP':'£','EUR':'€','AED':'د.إ'
  };
  static String code='INR';

  static String get symbol=>symbols[code]??code;

  static String detectFromLocale(){
    final country=WidgetsBinding.instance.platformDispatcher.locale.countryCode?.toUpperCase()??'';
    if(country=='IN')return 'INR';
    if(country=='US')return 'USD';
    if(country=='GB')return 'GBP';
    if(country=='AE')return 'AED';
    if({
      'AT','BE','CY','EE','FI','FR','DE','GR','IE','IT','LV','LT','LU',
      'MT','NL','PT','SK','SI','ES','HR'
    }.contains(country))return 'EUR';
    return 'INR';
  }

  static void autoDetect(){
    code=detectFromLocale();
  }

  static void setCode(String value){
    if(symbols.containsKey(value))code=value;
  }

  static String money(dynamic value,{int decimals=0}){
    final n=((value as num?)??0).toDouble();
    final formatted=NumberFormat.currency(
      locale:'en',
      symbol:symbol,
      decimalDigits:decimals
    ).format(n);
    return formatted;
  }
}

class Api {
  static String get baseUrl {
    const configured = String.fromEnvironment('API_BASE_URL');
    if (configured.isNotEmpty) return configured;
    if (kIsWeb) return 'http://127.0.0.1:8000';
    return 'http://10.0.2.2:8000';
  }

  static String? token;
  static Future<Map<String,String>> _headers() async {
    final session=Supabase.instance.client.auth.currentSession;
    final liveToken=session?.accessToken ?? token;
    if(liveToken!=null && liveToken.isNotEmpty) token=liveToken;
    return {
      'Content-Type':'application/json',
      if(liveToken!=null && liveToken.isNotEmpty)'Authorization':'Bearer $liveToken',
    };
  }

  static Future<dynamic> post(String path, Map<String, dynamic> body) async {
    final r = await http.post(Uri.parse('$baseUrl$path'), headers: await _headers(), body: jsonEncode(body));
    if (r.statusCode >= 400) {
      dynamic msg = r.body;
      try { msg = jsonDecode(r.body)['detail'] ?? r.body; } catch (_) {}
      throw Exception(msg);
    }
    return jsonDecode(r.body);
  }

  static Future<dynamic> get(String path) async {
    final r = await http.get(Uri.parse('$baseUrl$path'), headers: await _headers());
    if (r.statusCode >= 400) {
      dynamic msg = r.body;
      try { msg = jsonDecode(r.body)['detail'] ?? r.body; } catch (_) {}
      throw Exception(msg);
    }
    return jsonDecode(r.body);
  }

  static Future<dynamic> put(String path, Map<String, dynamic> body) async {
    final r = await http.put(Uri.parse('$baseUrl$path'), headers: await _headers(), body: jsonEncode(body));
    if (r.statusCode >= 400) {
      dynamic msg = r.body;
      try { msg = jsonDecode(r.body)['detail'] ?? r.body; } catch (_) {}
      throw Exception(msg);
    }
    return jsonDecode(r.body);
  }

  static Future<dynamic> delete(String path) async {
    final r = await http.delete(Uri.parse('$baseUrl$path'), headers: await _headers());
    if (r.statusCode >= 400) {
      dynamic msg = r.body;
      try { msg = jsonDecode(r.body)['detail'] ?? r.body; } catch (_) {}
      throw Exception(msg);
    }
    return jsonDecode(r.body);
  }

  static Future<dynamic> uploadFile(String path, PickedLocalFile file) async {
    if(file.bytes.isEmpty) throw Exception('File data could not be read');
    final req=http.MultipartRequest('POST',Uri.parse('$baseUrl$path'));
    final liveHeaders=await _headers();
    final authHeader=liveHeaders['Authorization'];
    if(authHeader!=null)req.headers['Authorization']=authHeader;
    req.files.add(http.MultipartFile.fromBytes('file',file.bytes,filename:file.name));
    final streamed=await req.send();
    final r=await http.Response.fromStream(streamed);
    if(r.statusCode>=400){
      dynamic msg=r.body;
      try{msg=jsonDecode(r.body)['detail']??r.body;}catch(_){}
      throw Exception(msg);
    }
    return jsonDecode(r.body);
  }

  static Future<Uint8List> downloadBytes(String path) async {
    final r=await http.get(
      Uri.parse('$baseUrl$path'),
      headers:await _headers());
    if(r.statusCode>=400){
      dynamic msg=r.body;
      try{msg=jsonDecode(r.body)['detail']??r.body;}catch(_){}
      throw Exception(msg);
    }
    return r.bodyBytes;
  }
}


class NexusScrollBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    return Scrollbar(
      controller: details.controller,
      thumbVisibility: true,
      interactive: true,
      thickness: 9,
      radius: const Radius.circular(8),
      child: child,
    );
  }
}

const nexusBlue = Color(0xFF1267E5);
const paleBlue = Color(0xFFF4F8FF);
const ink = Color(0xFF172033);

class NexusApp extends StatelessWidget {
  const NexusApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Nexus Family OS',
    scrollBehavior: NexusScrollBehavior(),
    builder:(context,child)=>Shortcuts(
      shortcuts:<ShortcutActivator,Intent>{
        const SingleActivator(LogicalKeyboardKey.arrowDown):
          const ScrollIntent(direction:AxisDirection.down,type:ScrollIncrementType.line),
        const SingleActivator(LogicalKeyboardKey.arrowUp):
          const ScrollIntent(direction:AxisDirection.up,type:ScrollIncrementType.line),
        const SingleActivator(LogicalKeyboardKey.pageDown):
          const ScrollIntent(direction:AxisDirection.down,type:ScrollIncrementType.page),
        const SingleActivator(LogicalKeyboardKey.pageUp):
          const ScrollIntent(direction:AxisDirection.up,type:ScrollIncrementType.page),
        const SingleActivator(LogicalKeyboardKey.home):
          const ScrollIntent(direction:AxisDirection.up,type:ScrollIncrementType.page),
        const SingleActivator(LogicalKeyboardKey.end):
          const ScrollIntent(direction:AxisDirection.down,type:ScrollIncrementType.page),
      },
      child:child??const SizedBox.shrink(),
    ),
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: nexusBlue, brightness: Brightness.light),
      scaffoldBackgroundColor: const Color(0xFFF8FAFD),
      appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, foregroundColor: ink, elevation: 0),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        margin:EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side:const BorderSide(color:Color(0xFFE8EDF5))),
      ),
      navigationBarTheme:NavigationBarThemeData(
        height:68,
        backgroundColor:Colors.white,
        indicatorColor:const Color(0xFFE7F0FF),
        labelTextStyle:WidgetStateProperty.resolveWith((states)=>TextStyle(
          fontSize:10.5,
          fontWeight:states.contains(WidgetState.selected)?FontWeight.w800:FontWeight.w600,
          color:states.contains(WidgetState.selected)?nexusBlue:const Color(0xFF6D7788))),
      ),
      filledButtonTheme:FilledButtonThemeData(
        style:FilledButton.styleFrom(
          minimumSize:const Size(0,46),
          shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
          textStyle:const TextStyle(fontWeight:FontWeight.w800))),
      outlinedButtonTheme:OutlinedButtonThemeData(
        style:OutlinedButton.styleFrom(
          minimumSize:const Size(0,44),
          shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
          textStyle:const TextStyle(fontWeight:FontWeight.w700))),
      listTileTheme:const ListTileThemeData(
        contentPadding:EdgeInsets.symmetric(horizontal:14,vertical:2),
        iconColor:Color(0xFF285FD7)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Color(0xFFDDE4EF))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Color(0xFFDDE4EF))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: nexusBlue, width: 1.5)),
      ),
    ),
    home: const NexusSplashGate(),
  );
}

class NexusBrandMark extends StatelessWidget{
  final double size;
  const NexusBrandMark({super.key,this.size=48});
  @override Widget build(BuildContext c)=>Container(
    width:size,height:size,
    decoration:BoxDecoration(
      gradient:const LinearGradient(
        begin:Alignment.topLeft,end:Alignment.bottomRight,
        colors:[Color(0xFF1478FF),Color(0xFF3948D8),Color(0xFF7B2CBF)]),
      borderRadius:BorderRadius.circular(size*.28),
      boxShadow:[BoxShadow(
        color:const Color(0xFF2B5DE5).withValues(alpha:.18),
        blurRadius:size*.35,offset:Offset(0,size*.12))]),
    child:Stack(alignment:Alignment.center,children:[
      Text('N',style:TextStyle(
        color:Colors.white,fontSize:size*.57,
        fontWeight:FontWeight.w900,height:1)),
      Positioned(
        right:size*.12,top:size*.10,
        child:Icon(Icons.home_rounded,color:const Color(0xFF68E0E4),size:size*.25)),
      Positioned(
        bottom:size*.09,
        child:Row(mainAxisSize:MainAxisSize.min,children:[
          Icon(Icons.circle,color:Colors.white,size:size*.075),
          SizedBox(width:size*.035),
          Icon(Icons.circle,color:Colors.white.withValues(alpha:.82),size:size*.065),
          SizedBox(width:size*.035),
          Icon(Icons.circle,color:Colors.white.withValues(alpha:.68),size:size*.055),
        ])),
    ]));
}

class NexusOnboarding {
  static const key='nexus_setup_complete_v27';
  static Future<bool> isDone()async{
    final p=await SharedPreferences.getInstance();
    return p.getBool(key)??false;
  }
  static Future<void> complete()async{
    final p=await SharedPreferences.getInstance();
    await p.setBool(key,true);
  }
}

class NexusSetupWizard extends StatefulWidget{
  const NexusSetupWizard({super.key});
  @override State<NexusSetupWizard> createState()=>_NexusSetupWizardState();
}
class _NexusSetupWizardState extends State<NexusSetupWizard>{
  final PageController controller=PageController();
  int step=0;
  String currency=CurrencyState.code;

  Future<void> next()async{
    if(step==1 && currency!=CurrencyState.code){
      try{
        await Api.put('/settings/currency',{'currency_code':currency});
        CurrencyState.setCode(currency);
      }catch(_){}
    }
    if(step<5){
      setState(()=>step++);
      await controller.animateToPage(
        step,duration:const Duration(milliseconds:260),curve:Curves.easeOutCubic);
    }else{
      await NexusOnboarding.complete();
      if(mounted)Navigator.pushReplacement(
        context,MaterialPageRoute(builder:(_)=>const DashboardPage()));
    }
  }

  Widget card({
    required IconData icon,required String title,required String text,
    Widget? body,String? action,VoidCallback? onAction
  })=>Padding(
    padding:const EdgeInsets.fromLTRB(22,12,22,8),
    child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
      Container(
        width:84,height:84,
        decoration:BoxDecoration(
          gradient:const LinearGradient(
            colors:[Color(0xFF165DFF),Color(0xFF6536D8)]),
          borderRadius:BorderRadius.circular(27),
          boxShadow:[BoxShadow(
            color:const Color(0xFF165DFF).withValues(alpha:.20),
            blurRadius:26,offset:const Offset(0,10))]),
        child:Icon(icon,color:Colors.white,size:42)),
      const SizedBox(height:22),
      Text(title,textAlign:TextAlign.center,
        style:const TextStyle(fontSize:26,fontWeight:FontWeight.w900,color:ink,height:1.05)),
      const SizedBox(height:9),
      Text(text,textAlign:TextAlign.center,
        style:const TextStyle(fontSize:13,height:1.5,color:Color(0xFF687386))),
      if(body!=null)...[const SizedBox(height:18),body],
      if(action!=null)...[
        const SizedBox(height:15),
        OutlinedButton.icon(
          onPressed:onAction,
          icon:const Icon(Icons.open_in_new_rounded,size:17),
          label:Text(action)),
      ],
    ]));

  @override Widget build(BuildContext c)=>Scaffold(
    backgroundColor:const Color(0xFFF7F9FD),
    body:SafeArea(child:Column(children:[
      Padding(
        padding:const EdgeInsets.fromLTRB(18,12,18,4),
        child:Row(children:[
          Container(
            width:34,height:34,
            decoration:BoxDecoration(
              gradient:const LinearGradient(colors:[Color(0xFF165DFF),Color(0xFF6D32D8)]),
              borderRadius:BorderRadius.circular(11)),
            child:const Icon(Icons.hub_rounded,color:Colors.white,size:20)),
          const SizedBox(width:9),
          const Text('NEXUS',style:TextStyle(
            fontSize:16,fontWeight:FontWeight.w900,letterSpacing:1.7)),
          const Spacer(),
          Text('${step+1}/6',style:const TextStyle(
            fontSize:11,fontWeight:FontWeight.w800,color:Color(0xFF7C8696))),
        ])),
      LinearProgressIndicator(
        value:(step+1)/6,minHeight:3,
        backgroundColor:const Color(0xFFE8ECF3)),
      Expanded(child:PageView(
        controller:controller,
        physics:const NeverScrollableScrollPhysics(),
        children:[
          card(
            icon:Icons.family_restroom_rounded,
            title:'Welcome to your Family OS',
            text:'A simple place to track money, protect commitments, plan goals and understand what your family can safely do next.'),
          card(
            icon:Icons.public_rounded,
            title:'Set your home currency',
            text:'Nexus will use this currency consistently across budgets, reports and family insights.',
            body:DropdownButtonFormField<String>(
              initialValue:currency,
              isExpanded:true,
              decoration:const InputDecoration(labelText:'Currency'),
              items:CurrencyState.symbols.entries.map((e)=>DropdownMenuItem(
                value:e.key,child:Text('${e.value}  ${e.key}'))).toList(),
              onChanged:(v)=>setState(()=>currency=v??currency))),
          card(
            icon:Icons.groups_2_rounded,
            title:'Bring your family together',
            text:'Add family profiles now or later. You can invite app users without creating duplicate family members.',
            action:'Manage family',
            onAction:()=>Navigator.push(c,MaterialPageRoute(
              builder:(_)=>const FamilyMembersPage()))),
          card(
            icon:Icons.account_balance_rounded,
            title:'Identify your accounts',
            text:'Add personal bank/card accounts. Account-last-4 helps Nexus separate personal, business and own-account transfers.',
            action:'Add financial accounts',
            onAction:()=>Navigator.push(c,MaterialPageRoute(
              builder:(_)=>const AccountsStatementsPage()))),
          card(
            icon:Icons.sms_rounded,
            title:'Automate transaction capture',
            text:'Nexus Plus can read likely bank/card transaction SMS locally, extract only financial fields and reduce manual entry.',
            action:'Review SMS automation',
            onAction:()=>Navigator.push(c,MaterialPageRoute(
              builder:(_)=>const SmsTransactionsPage()))),
          card(
            icon:Icons.auto_awesome_rounded,
            title:'You are ready',
            text:'Start with today. Nexus will learn your recurring patterns, merchant mappings and account rules as you use it.',
            body:Container(
              padding:const EdgeInsets.all(14),
              decoration:BoxDecoration(
                color:Colors.white,borderRadius:BorderRadius.circular(16),
                border:Border.all(color:const Color(0xFFE4E9F1))),
              child:const Row(children:[
                Icon(Icons.verified_rounded,color:Color(0xFF168A72)),
                SizedBox(width:9),
                Expanded(child:Text(
                  'You can change every setup choice later.',
                  style:TextStyle(fontWeight:FontWeight.w800))),
              ]))),
        ])),
      Padding(
        padding:const EdgeInsets.fromLTRB(18,8,18,16),
        child:Row(children:[
          if(step>0)TextButton(
            onPressed:()async{
              setState(()=>step--);
              await controller.animateToPage(
                step,duration:const Duration(milliseconds:220),curve:Curves.easeOut);
            },child:const Text('Back')),
          const Spacer(),
          if(step<5)TextButton(
            onPressed:next,child:const Text('Skip')),
          const SizedBox(width:6),
          FilledButton.icon(
            onPressed:next,
            icon:Icon(step==5?Icons.check_rounded:Icons.arrow_forward_rounded,size:18),
            label:Text(step==5?'Open Nexus':'Continue')),
        ]),
      ),
    ])),
  );
}

class NexusSplashGate extends StatefulWidget{
  const NexusSplashGate({super.key});
  @override State<NexusSplashGate> createState()=>_NexusSplashGateState();
}
class _NexusSplashGateState extends State<NexusSplashGate>{
  @override void initState(){
    super.initState();
    _start();
  }
  Future<void> _start()async{
    await Future.delayed(const Duration(milliseconds:1550));
    Widget next=const LoginPage();
    final session=Supabase.instance.client.auth.currentSession;
    if(session!=null){
      Api.token=session.accessToken;
      try{
        final me=Map<String,dynamic>.from(await Api.get('/me'));
        if(me['member_setup_required']==true){
          next=const MemberSetupWizard();
        }else{
          next=await NexusOnboarding.isDone()
            ?const DashboardPage()
            :const NexusSetupWizard();
        }
      }catch(_){
        await NexusAuth.signOut();
      }
    }
    if(mounted)Navigator.pushReplacement(
      context,PageRouteBuilder(
        pageBuilder:(_,a,b)=>next,
        transitionsBuilder:(_,a,b,child)=>FadeTransition(opacity:a,child:child),
        transitionDuration:const Duration(milliseconds:420)));
  }

  @override Widget build(BuildContext c)=>Scaffold(
    body:Container(
      decoration:const BoxDecoration(
        gradient:LinearGradient(
          begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:[Color(0xFF0C55C9),Color(0xFF1267E5),Color(0xFF53A6FF)])),
      child:SafeArea(child:Stack(children:[
        Positioned(
          right:-70,top:-70,
          child:Container(width:230,height:230,decoration:BoxDecoration(
            shape:BoxShape.circle,color:Colors.white.withValues(alpha:.08)))),
        Positioned(
          left:-85,bottom:-90,
          child:Container(width:260,height:260,decoration:BoxDecoration(
            shape:BoxShape.circle,color:Colors.white.withValues(alpha:.07)))),
        Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
          SizedBox(
            width:150,height:150,
            child:Stack(alignment:Alignment.center,children:[
              Container(
                width:132,height:132,
                decoration:BoxDecoration(
                  shape:BoxShape.circle,
                  border:Border.all(color:Colors.white.withValues(alpha:.16),width:1.2))),
              Positioned(
                left:5,top:62,
                child:Container(
                  width:34,height:34,
                  decoration:BoxDecoration(
                    color:Colors.white.withValues(alpha:.16),
                    shape:BoxShape.circle),
                  child:const Icon(Icons.person_rounded,color:Colors.white,size:18))),
              Positioned(
                right:7,top:28,
                child:Container(
                  width:31,height:31,
                  decoration:BoxDecoration(
                    color:Colors.white.withValues(alpha:.14),
                    shape:BoxShape.circle),
                  child:const Icon(Icons.savings_outlined,color:Colors.white,size:16))),
              Positioned(
                right:15,bottom:18,
                child:Container(
                  width:30,height:30,
                  decoration:BoxDecoration(
                    color:Colors.white.withValues(alpha:.13),
                    shape:BoxShape.circle),
                  child:const Icon(Icons.auto_awesome_rounded,color:Colors.white,size:16))),
              Container(
                width:86,height:86,
                decoration:BoxDecoration(
                  color:Colors.white,
                  borderRadius:BorderRadius.circular(27),
                  boxShadow:[BoxShadow(
                    color:Colors.black.withValues(alpha:.15),
                    blurRadius:28,offset:const Offset(0,12))]),
                child:const NexusBrandMark(size:86)),
            ]),
          ),
          const SizedBox(height:16),
          const Text('NEXUS',style:TextStyle(
            color:Colors.white,fontSize:32,fontWeight:FontWeight.w900,letterSpacing:4)),
          const SizedBox(height:5),
          Text('FAMILY OS',style:TextStyle(
            color:Colors.white.withValues(alpha:.90),fontSize:12,
            fontWeight:FontWeight.w800,letterSpacing:3)),
          const SizedBox(height:9),
          Text('Your family. One financial view.',
            style:TextStyle(
              color:Colors.white.withValues(alpha:.78),
              fontSize:11,fontWeight:FontWeight.w600)),
          const SizedBox(height:24),
          SizedBox(width:84,child:LinearProgressIndicator(
            minHeight:3,borderRadius:BorderRadius.circular(4),
            backgroundColor:Colors.white.withValues(alpha:.20),
            color:Colors.white)),
        ])),
        Positioned(
          bottom:24,left:0,right:0,
          child:Text('Money • Family • Intelligence',
            textAlign:TextAlign.center,
            style:TextStyle(
              color:Colors.white.withValues(alpha:.72),
              fontSize:10.5,fontWeight:FontWeight.w600,letterSpacing:.7))),
      ])),
    ),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController(), password = TextEditingController();
  bool loading = false;

  Future<void> login() async {
    setState(() => loading = true);
    try {
      final response=await Supabase.instance.client.auth.signInWithPassword(
        email:email.text.trim(),password:password.text);
      if(response.session==null)throw Exception('Supabase did not return a session');
      Api.token=response.session!.accessToken;
      final me=Map<String,dynamic>.from(await Api.get('/me'));
      if(mounted){
        final done=await NexusOnboarding.isDone();
        Navigator.pushReplacement(
          context,MaterialPageRoute(
            builder:(_)=>me['member_setup_required']==true
              ?const MemberSetupWizard()
              :(done?const DashboardPage():const NexusSetupWizard())));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(nexusAuthMessage(e))));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _cloudAuthPreview(String provider){
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:Text('$provider sign-in will activate when the production cloud authentication project is connected.')));
  }

  @override
  Widget build(BuildContext c){
    final mobile=MediaQuery.sizeOf(c).width<600;
    return Scaffold(
      body:Container(
        decoration:const BoxDecoration(
          gradient:LinearGradient(
            begin:Alignment.topCenter,end:Alignment.bottomCenter,
            colors:[Color(0xFFF1F6FF),Color(0xFFFAFBFE),Colors.white])),
        child:SafeArea(
          child:Center(
            child:SingleChildScrollView(
              padding:EdgeInsets.symmetric(horizontal:mobile?20:28,vertical:22),
              child:ConstrainedBox(
                constraints:const BoxConstraints(maxWidth:440),
                child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  Row(children:[
                    const NexusBrandMark(size:48),
                    const SizedBox(width:11),
                    const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                      Text('NEXUS',style:TextStyle(
                        fontSize:20,fontWeight:FontWeight.w900,letterSpacing:2,color:ink)),
                      Text('FAMILY OS',style:TextStyle(
                        fontSize:8.5,fontWeight:FontWeight.w800,letterSpacing:1.7,
                        color:Color(0xFF687386))),
                    ]),
                  ]),
                  SizedBox(height:mobile?34:42),
                  const Text('Welcome back',
                    style:TextStyle(fontSize:31,fontWeight:FontWeight.w900,color:ink)),
                  const SizedBox(height:6),
                  const Text(
                    'Your family money, goals and intelligence — together.',
                    style:TextStyle(fontSize:13,color:Color(0xFF687386),height:1.45)),
                  const SizedBox(height:24),

                  Row(children:[
                    Expanded(child:OutlinedButton.icon(
                      onPressed:()=>_cloudAuthPreview('Mobile OTP'),
                      icon:const Icon(Icons.phone_android_rounded,size:19),
                      label:const Text('Mobile'),
                      style:OutlinedButton.styleFrom(
                        minimumSize:const Size(0,48),
                        shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))))),
                    const SizedBox(width:8),
                    Expanded(child:OutlinedButton.icon(
                      onPressed:()=>_cloudAuthPreview('Google'),
                      icon:const Icon(Icons.g_mobiledata_rounded,size:25),
                      label:const Text('Google'),
                      style:OutlinedButton.styleFrom(
                        minimumSize:const Size(0,48),
                        shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))))),
                    const SizedBox(width:8),
                    Expanded(child:OutlinedButton.icon(
                      onPressed:()=>_cloudAuthPreview('Apple'),
                      icon:const Icon(Icons.apple_rounded,size:20),
                      label:const Text('Apple'),
                      style:OutlinedButton.styleFrom(
                        minimumSize:const Size(0,48),
                        shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))))),
                  ]),
                  const SizedBox(height:16),
                  Row(children:[
                    const Expanded(child:Divider()),
                    Padding(
                      padding:const EdgeInsets.symmetric(horizontal:10),
                      child:Text('or use email',style:TextStyle(
                        fontSize:10.5,color:Colors.grey.shade600))),
                    const Expanded(child:Divider()),
                  ]),
                  const SizedBox(height:16),
                  TextField(
                    controller:email,
                    textInputAction:TextInputAction.next,
                    keyboardType:TextInputType.emailAddress,
                    decoration:InputDecoration(
                      labelText:'Email address',
                      prefixIcon:const Icon(Icons.mail_outline_rounded))),
                  const SizedBox(height:12),
                  TextField(
                    controller:password,
                    obscureText:true,
                    textInputAction:TextInputAction.done,
                    onSubmitted:(_){if(!loading)login();},
                    decoration:InputDecoration(
                      labelText:'Password',
                      prefixIcon:const Icon(Icons.lock_outline_rounded))),
                  const SizedBox(height:16),
                  SizedBox(height:52,child:FilledButton(
                    onPressed:loading?null:login,
                    style:FilledButton.styleFrom(
                      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(15))),
                    child:loading
                      ?const SizedBox(width:20,height:20,child:CircularProgressIndicator(
                        strokeWidth:2,color:Colors.white))
                      :const Text('Sign in to Nexus',
                        style:TextStyle(fontSize:15,fontWeight:FontWeight.w800)))),
                  const SizedBox(height:10),
                  Row(mainAxisAlignment:MainAxisAlignment.center,children:[
                    const Text('New to Nexus?',style:TextStyle(color:Color(0xFF687386))),
                    TextButton(
                      onPressed:()=>Navigator.push(
                        c,MaterialPageRoute(builder:(_)=>const RegisterPage())),
                      child:const Text('Create family')),
                  ]),
                  Center(child:TextButton.icon(
                    onPressed:()=>Navigator.push(
                      c,MaterialPageRoute(builder:(_)=>const JoinFamilyPage())),
                    icon:const Icon(Icons.group_add_outlined,size:18),
                    label:const Text('I have a family invite'))),
                  const SizedBox(height:14),
                  Text(
                    'Secure sign-in • One Nexus account across web and mobile',
                    textAlign:TextAlign.center,
                    style:TextStyle(fontSize:9.5,color:Colors.grey.shade600)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

}

class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key});
  @override State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final name = TextEditingController(), family = TextEditingController(), email = TextEditingController(), password = TextEditingController();
  bool loading = false;

  Future<void> register() async {
    setState(() => loading = true);
    try {
      final response=await Supabase.instance.client.auth.signUp(
        email:email.text.trim(),
        password:password.text,
        data:{
          'full_name':name.text.trim(),
          'family_name':family.text.trim(),
          'currency_code':CurrencyState.code,
        });
      if(response.session==null){
        if(!mounted)return;
        await showDialog(
          context:context,
          barrierDismissible:false,
          builder:(d)=>AlertDialog(
            icon:const Icon(Icons.mark_email_read_rounded,size:42,color:Color(0xFF285FD7)),
            title:const Text('Check your email'),
            content:Text(
              'Your Nexus account has been created. Verify ${email.text.trim()} and then sign in.',
              textAlign:TextAlign.center),
            actions:[FilledButton(
              onPressed:()=>Navigator.pop(d),
              child:const Text('Back to sign in'))]));
        if(mounted)Navigator.pop(context);
        return;
      }
      Api.token=response.session!.accessToken;
      await Api.get('/me');
      if (mounted) Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const DashboardPage()), (_) => false);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(nexusAuthMessage(e))));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: const Text('Create family account')),
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 620),
      child: ListView(padding: const EdgeInsets.all(20), children: [
        TextField(controller: name, decoration: InputDecoration(labelText: 'Your name', prefixIcon: Icon(Icons.person_outline))),
        const SizedBox(height: 12),
        TextField(controller: family, decoration: InputDecoration(labelText: 'Family name', prefixIcon: Icon(Icons.groups_outlined))),
        const SizedBox(height: 12),
        TextField(controller: email, decoration: InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline))),
        const SizedBox(height: 12),
        TextField(controller: password, obscureText: true, decoration: InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline))),
        const SizedBox(height: 20),
        SizedBox(height: 52, child: FilledButton(onPressed: loading ? null : register, child: Text(loading ? 'Creating...' : 'Create account'))),
      ]),
    )),
  );
}

class TimeAwareHomeHero extends StatelessWidget{
  final String name;
  final double safe,pending;
  final num? change;
  const TimeAwareHomeHero({
    super.key,required this.name,required this.safe,required this.pending,this.change});

  @override Widget build(BuildContext c){
    final hour=DateTime.now().hour;
    final morning=hour<11;
    final afternoon=hour>=11&&hour<17;
    final evening=hour>=17&&hour<20;
    final greeting=morning?'Good morning':afternoon?'Good afternoon':evening?'Good evening':'Good night';
    final colors=morning
      ?const [Color(0xFF1D6EF2),Color(0xFF6AA9FF),Color(0xFFFFC36B)]
      :afternoon
        ?const [Color(0xFF1557D6),Color(0xFF4C8EF7),Color(0xFF4BC7C7)]
        :evening
          ?const [Color(0xFF4D35A8),Color(0xFF8754D6),Color(0xFFF08C6E)]
          :const [Color(0xFF081B45),Color(0xFF173C7D),Color(0xFF43358F)];
    final insight=safe>0
      ?'${CurrencyState.money(safe)} safe to allocate'
      :pending>0
        ?'${CurrencyState.money(pending)} commitments protected'
        :'Your family finances are ready';
    final skyIcon=morning||afternoon
      ?Icons.wb_sunny_rounded
      :evening?Icons.wb_twilight_rounded:Icons.nightlight_round;
    return Container(
      height:196,
      clipBehavior:Clip.antiAlias,
      decoration:BoxDecoration(
        gradient:LinearGradient(
          begin:Alignment.topLeft,end:Alignment.bottomRight,colors:colors),
        borderRadius:BorderRadius.circular(26),
        boxShadow:[BoxShadow(
          color:colors.first.withValues(alpha:.20),
          blurRadius:24,offset:const Offset(0,10))]),
      child:Stack(children:[
        Positioned(
          right:-22,top:-30,
          child:Container(
            width:150,height:150,
            decoration:BoxDecoration(
              shape:BoxShape.circle,
              color:Colors.white.withValues(alpha:.08)))),
        Positioned(
          right:24,top:19,
          child:Icon(skyIcon,color:Colors.white.withValues(alpha:.88),size:34)),
        if(!morning && !afternoon)...[
          Positioned(
            right:78,top:26,
            child:Icon(Icons.star_rounded,color:Colors.white.withValues(alpha:.55),size:10)),
          Positioned(
            right:112,top:45,
            child:Icon(Icons.star_rounded,color:Colors.white.withValues(alpha:.36),size:7)),
        ],
        Positioned(
          left:0,right:0,bottom:0,
          child:SizedBox(
            height:65,
            child:Stack(alignment:Alignment.bottomCenter,children:[
              Container(height:28,color:Colors.black.withValues(alpha:.10)),
              Positioned(left:10,bottom:0,child:Container(
                width:42,height:43,
                decoration:BoxDecoration(
                  color:Colors.white.withValues(alpha:.11),
                  borderRadius:const BorderRadius.vertical(top:Radius.circular(4))))),
              Positioned(left:57,bottom:0,child:Container(
                width:56,height:55,
                decoration:BoxDecoration(
                  color:Colors.white.withValues(alpha:.09),
                  borderRadius:const BorderRadius.vertical(top:Radius.circular(6))))),
              Positioned(right:75,bottom:0,child:Container(
                width:49,height:39,
                decoration:BoxDecoration(
                  color:Colors.white.withValues(alpha:.10),
                  borderRadius:const BorderRadius.vertical(top:Radius.circular(5))))),
              Positioned(right:19,bottom:0,child:Container(
                width:50,height:52,
                decoration:BoxDecoration(
                  color:Colors.white.withValues(alpha:.08),
                  borderRadius:const BorderRadius.vertical(top:Radius.circular(6))))),
              Positioned(
                bottom:12,
                child:Row(mainAxisSize:MainAxisSize.min,children:[
                  Icon(Icons.person_rounded,size:28,color:Colors.white.withValues(alpha:.36)),
                  Icon(Icons.person_rounded,size:23,color:Colors.white.withValues(alpha:.30)),
                  Icon(Icons.child_care_rounded,size:21,color:Colors.white.withValues(alpha:.34)),
                ])),
            ]))),
        Padding(
          padding:const EdgeInsets.fromLTRB(18,17,18,14),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(greeting.toUpperCase(),style:TextStyle(
              fontSize:9.5,fontWeight:FontWeight.w900,letterSpacing:1.5,
              color:Colors.white.withValues(alpha:.74))),
            const SizedBox(height:3),
            Text(name,maxLines:1,overflow:TextOverflow.ellipsis,
              style:const TextStyle(
                color:Colors.white,fontSize:25,fontWeight:FontWeight.w900,height:1)),
            const SizedBox(height:10),
            Container(
              padding:const EdgeInsets.symmetric(horizontal:11,vertical:8),
              decoration:BoxDecoration(
                color:Colors.white.withValues(alpha:.15),
                borderRadius:BorderRadius.circular(13),
                border:Border.all(color:Colors.white.withValues(alpha:.12))),
              child:Row(mainAxisSize:MainAxisSize.min,children:[
                const Icon(Icons.savings_outlined,color:Colors.white,size:17),
                const SizedBox(width:7),
                Flexible(child:Text(insight,maxLines:1,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(
                    color:Colors.white,fontSize:12,fontWeight:FontWeight.w800))),
              ])),
            if(change!=null)...[
              const SizedBox(height:7),
              Text(
                '${change!.toStringAsFixed(1)}% vs last month',
                style:TextStyle(
                  color:Colors.white.withValues(alpha:.78),
                  fontSize:10,fontWeight:FontWeight.w700)),
            ],
          ])),
      ]),
    );
  }
}

class MemberSetupWizard extends StatefulWidget{
  const MemberSetupWizard({super.key});
  @override State<MemberSetupWizard> createState()=>_MemberSetupWizardState();
}
class _MemberSetupWizardState extends State<MemberSetupWizard>{
  Map<String,dynamic>? me;
  final name=TextEditingController();
  final occupationDetail=TextEditingController();
  final insurer=TextEditingController();
  final healthCover=TextEditingController();

  String gender='';
  String occupationType='';
  String healthStatus='Not specified';
  DateTime? dob;
  DateTime? healthRenewal;
  int step=0;
  bool loading=true,saving=false;

  @override void initState(){super.initState();_load();}
  @override void dispose(){
    name.dispose();
    occupationDetail.dispose();
    insurer.dispose();
    healthCover.dispose();
    super.dispose();
  }

  Future<void> _load()async{
    try{
      final d=Map<String,dynamic>.from(await Api.get('/me'));
      if(!mounted)return;
      PlanState.fromServer(d['subscription_plan']);
      name.text='${d['name']??''}';
      occupationDetail.text='${d['occupation_detail']??''}';
      insurer.text='${d['health_insurer']??''}';
      final cover=((d['health_cover_amount'] as num?)??0).toDouble();
      healthCover.text=cover>0?cover.toStringAsFixed(0):'';
      gender='${d['gender']??''}';
      occupationType='${d['occupation_type']??''}';
      healthStatus='${d['health_insurance_status']??'Not specified'}';
      final rawDob=d['dob'];
      if(rawDob!=null && '$rawDob'.isNotEmpty)dob=DateTime.tryParse('$rawDob');
      final rawRenew=d['health_renewal_date'];
      if(rawRenew!=null && '$rawRenew'.isNotEmpty){
        healthRenewal=DateTime.tryParse('$rawRenew');
      }
      setState((){me=d;loading=false;});
    }catch(_){
      if(mounted)setState(()=>loading=false);
    }
  }

  Future<DateTime?> _pickDate(DateTime? current,{bool dobMode=false})async{
    final now=DateTime.now();
    return showDatePicker(
      context:context,
      initialDate:current??(dobMode?DateTime(now.year-30,now.month,now.day):now),
      firstDate:dobMode?DateTime(1920):DateTime(now.year-1),
      lastDate:dobMode?now:DateTime(now.year+20));
  }

  bool _validateStep(){
    if(step==0){
      if(name.text.trim().isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('Please enter your name.')));
        return false;
      }
    }
    return true;
  }

  void next(){
    if(!_validateStep())return;
    if(step<3)setState(()=>step++);
  }

  void back(){
    if(step>0)setState(()=>step--);
  }

  Future<void> save()async{
    if(!_validateStep())return;
    setState(()=>saving=true);
    try{
      final cover=double.tryParse(healthCover.text.trim())??0;
      await Api.put('/profile',{
        'name':name.text.trim(),
        'gender':gender,
        'dob':dob==null?null:DateFormat('yyyy-MM-dd').format(dob!),
        'relationship':'${me?['relationship']??'Family Member'}',
        'occupation_type':occupationType,
        'occupation_detail':occupationDetail.text.trim(),
        'health_insurance_status':healthStatus,
        'health_insurer':insurer.text.trim(),
        'health_cover_amount':cover,
        'health_renewal_date':healthRenewal==null
          ?null
          :DateFormat('yyyy-MM-dd').format(healthRenewal!),
        'photo_path':'${me?['photo_path']??''}',
        'parent_user_id':me?['parent_user_id'],
        'spouse_user_id':me?['spouse_user_id'],
      });
      if(!mounted)return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder:(_)=>const DashboardPage()),
        (_)=>false);
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Could not save setup. Please try again.')));
    }finally{
      if(mounted)setState(()=>saving=false);
    }
  }

  Widget _progress(){
    return Row(children:List.generate(4,(i)=>Expanded(
      child:Container(
        height:5,
        margin:EdgeInsets.only(right:i<3?6:0),
        decoration:BoxDecoration(
          borderRadius:BorderRadius.circular(5),
          color:i<=step?const Color(0xFF285FD7):const Color(0xFFE4EAF2))))));
  }

  Widget _identityStep(){
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('About you',
        style:TextStyle(fontSize:22,fontWeight:FontWeight.w900)),
      const SizedBox(height:5),
      const Text(
        'These details help personalise reminders, planning and family insights.',
        style:TextStyle(color:Color(0xFF687386),height:1.4)),
      const SizedBox(height:18),
      Card(child:Padding(
        padding:const EdgeInsets.all(16),
        child:Column(children:[
          Row(children:[
            const CircleAvatar(
              radius:30,
              child:Icon(Icons.person_rounded,size:34)),
            const SizedBox(width:12),
            Expanded(child:Column(
              crossAxisAlignment:CrossAxisAlignment.start,
              children:[
                Text('${me?['relationship']??'Family Member'}',
                  style:const TextStyle(fontWeight:FontWeight.w900)),
                Text('${me?['email']??''}',
                  overflow:TextOverflow.ellipsis,
                  style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
              ])),
            const Text('Photo later',
              style:TextStyle(fontSize:10,color:Color(0xFF7A8494))),
          ]),
          const SizedBox(height:14),
          TextField(
            controller:name,
            textInputAction:TextInputAction.next,
            decoration:const InputDecoration(
              labelText:'Your name',
              prefixIcon:Icon(Icons.badge_outlined))),
          const SizedBox(height:12),
          DropdownButtonFormField<String>(
            initialValue:gender.isEmpty?null:gender,
            decoration:const InputDecoration(
              labelText:'Gender',
              prefixIcon:Icon(Icons.person_outline_rounded)),
            items:const [
              DropdownMenuItem(value:'Male',child:Text('Male')),
              DropdownMenuItem(value:'Female',child:Text('Female')),
              DropdownMenuItem(value:'Other',child:Text('Other')),
              DropdownMenuItem(value:'Prefer not to say',child:Text('Prefer not to say')),
            ],
            onChanged:(v)=>setState(()=>gender=v??'')),
          const SizedBox(height:12),
          InkWell(
            onTap:()async{
              final picked=await _pickDate(dob,dobMode:true);
              if(picked!=null)setState(()=>dob=picked);
            },
            child:InputDecorator(
              decoration:const InputDecoration(
                labelText:'Date of birth',
                prefixIcon:Icon(Icons.cake_outlined)),
              child:Text(
                dob==null
                  ?'Select date'
                  :DateFormat('dd MMM yyyy').format(dob!)))),
        ]))),
    ]);
  }

  Widget _workStep(){
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('Work & life',
        style:TextStyle(fontSize:22,fontWeight:FontWeight.w900)),
      const SizedBox(height:5),
      const Text(
        'Occupation helps Nexus tailor cash-flow, tax and future-planning suggestions.',
        style:TextStyle(color:Color(0xFF687386),height:1.4)),
      const SizedBox(height:18),
      Card(child:Padding(
        padding:const EdgeInsets.all(16),
        child:Column(children:[
          DropdownButtonFormField<String>(
            initialValue:occupationType.isEmpty?null:occupationType,
            decoration:const InputDecoration(
              labelText:'Occupation',
              prefixIcon:Icon(Icons.work_outline_rounded)),
            items:const [
              DropdownMenuItem(value:'Salaried',child:Text('Salaried')),
              DropdownMenuItem(value:'Business',child:Text('Business')),
              DropdownMenuItem(value:'Student',child:Text('Student')),
              DropdownMenuItem(value:'Homemaker',child:Text('Homemaker')),
              DropdownMenuItem(value:'Retired',child:Text('Retired')),
              DropdownMenuItem(value:'Other',child:Text('Other')),
            ],
            onChanged:(v)=>setState(()=>occupationType=v??'')),
          const SizedBox(height:12),
          TextField(
            controller:occupationDetail,
            maxLines:2,
            decoration:const InputDecoration(
              labelText:'Occupation details (optional)',
              hintText:'Company, business type, course, etc.',
              prefixIcon:Icon(Icons.edit_note_rounded))),
        ]))),
      const SizedBox(height:12),
      Container(
        padding:const EdgeInsets.all(14),
        decoration:BoxDecoration(
          color:const Color(0xFFF5F8FC),
          borderRadius:BorderRadius.circular(16)),
        child:const Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Icon(Icons.info_outline_rounded,color:Color(0xFF285FD7)),
          SizedBox(width:10),
          Expanded(child:Text(
            'Family budgets, bank accounts and shared commitments are already connected. You do not need to set them up again.',
            style:TextStyle(fontSize:12,color:Color(0xFF526070),height:1.4))),
        ])),
    ]);
  }

  Widget _healthStep(){
    final insured=healthStatus=='Insured';
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('Health protection',
        style:TextStyle(fontSize:22,fontWeight:FontWeight.w900)),
      const SizedBox(height:5),
      const Text(
        'Optional health-cover details help Nexus surface renewal reminders and family protection gaps.',
        style:TextStyle(color:Color(0xFF687386),height:1.4)),
      const SizedBox(height:18),
      Card(child:Padding(
        padding:const EdgeInsets.all(16),
        child:Column(children:[
          DropdownButtonFormField<String>(
            initialValue:healthStatus,
            decoration:const InputDecoration(
              labelText:'Health insurance status',
              prefixIcon:Icon(Icons.health_and_safety_outlined)),
            items:const [
              DropdownMenuItem(value:'Not specified',child:Text('Not specified')),
              DropdownMenuItem(value:'Insured',child:Text('Insured')),
              DropdownMenuItem(value:'Not insured',child:Text('Not insured')),
            ],
            onChanged:(v)=>setState(()=>healthStatus=v??'Not specified')),
          if(insured)...[
            const SizedBox(height:12),
            TextField(
              controller:insurer,
              decoration:const InputDecoration(
                labelText:'Insurer',
                prefixIcon:Icon(Icons.apartment_rounded))),
            const SizedBox(height:12),
            TextField(
              controller:healthCover,
              keyboardType:TextInputType.number,
              decoration:InputDecoration(
                labelText:'Cover amount',
                prefixIcon:Padding(
                  padding:const EdgeInsets.all(16),
                  child:Text(CurrencyState.symbol,
                    style:const TextStyle(fontWeight:FontWeight.w800))))),
            const SizedBox(height:12),
            InkWell(
              onTap:()async{
                final picked=await _pickDate(healthRenewal);
                if(picked!=null)setState(()=>healthRenewal=picked);
              },
              child:InputDecorator(
                decoration:const InputDecoration(
                  labelText:'Renewal date',
                  prefixIcon:Icon(Icons.event_repeat_rounded)),
                child:Text(
                  healthRenewal==null
                    ?'Select date'
                    :DateFormat('dd MMM yyyy').format(healthRenewal!)))),
          ],
        ]))),
      const SizedBox(height:12),
      const Text(
        'You can update or remove these details anytime from your profile.',
        textAlign:TextAlign.center,
        style:TextStyle(fontSize:11,color:Color(0xFF7A8494))),
    ]);
  }

  Widget _financeStep(){
    final unlocked=PlanState.allows(NexusPlan.plus);
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('Connect your finances',
        style:TextStyle(fontSize:22,fontWeight:FontWeight.w900)),
      const SizedBox(height:5),
      const Text(
        'Optional. Connect your own banking data to reduce manual entry and improve reconciliation.',
        style:TextStyle(color:Color(0xFF687386),height:1.4)),
      const SizedBox(height:18),
      Card(child:Padding(
        padding:const EdgeInsets.all(16),
        child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[
            Container(
              padding:const EdgeInsets.all(10),
              decoration:BoxDecoration(
                color:const Color(0xFFEAF2FF),
                borderRadius:BorderRadius.circular(14)),
              child:const Icon(Icons.account_balance_rounded,color:Color(0xFF285FD7))),
            const SizedBox(width:12),
            const Expanded(child:Column(
              crossAxisAlignment:CrossAxisAlignment.start,
              children:[
                Text('Bank accounts & statements',
                  style:TextStyle(fontWeight:FontWeight.w900)),
                SizedBox(height:3),
                Text(
                  'Add accounts, import statements and reconcile transactions.',
                  style:TextStyle(fontSize:11.5,color:Color(0xFF687386))),
              ])),
            if(!unlocked)
              const Chip(label:Text('PLUS')),
          ]),
          const SizedBox(height:16),
          if(unlocked)
            FilledButton.icon(
              onPressed:()=>Navigator.push(
                context,
                MaterialPageRoute(builder:(_)=>const AccountsStatementsPage())),
              icon:const Icon(Icons.add_link_rounded),
              label:const Text('Connect / add bank account'))
          else
            FilledButton.icon(
              onPressed:()=>Navigator.push(
                context,
                MaterialPageRoute(
                  builder:(_)=>const PremiumPreviewPage(
                    title:'Connect your finances',
                    description:'Nexus Plus unlocks bank accounts, statement import and transaction reconciliation for your family.',
                    requiredPlan:NexusPlan.plus))),
              icon:const Icon(Icons.workspace_premium_rounded),
              label:const Text('View Nexus Plus')),
          const SizedBox(height:8),
          const Text(
            'You can skip this now and connect later from Accounts & Bank Statements.',
            textAlign:TextAlign.center,
            style:TextStyle(fontSize:10.5,color:Color(0xFF7A8494),height:1.35)),
        ]))),
      const SizedBox(height:12),
      Container(
        padding:const EdgeInsets.all(14),
        decoration:BoxDecoration(
          color:const Color(0xFFF5F8FC),
          borderRadius:BorderRadius.circular(16)),
        child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Icon(Icons.family_restroom_rounded,color:Color(0xFF285FD7)),
          const SizedBox(width:10),
          Expanded(child:Text(
            PlanState.current==NexusPlan.free
              ?'Your family is currently on Free. A family Plus or AI entitlement can unlock shared premium finance tools for linked members.'
              :'Your family ${PlanState.label} entitlement is active on this account.',
            style:const TextStyle(fontSize:12,color:Color(0xFF526070),height:1.4))),
        ])),
    ]);
  }

  @override Widget build(BuildContext c){
    if(loading)return const Scaffold(body:Center(child:CircularProgressIndicator()));
    final family='${me?['family_name']??'your family'}';
    final pages=[_identityStep(),_workStep(),_healthStep(),_financeStep()];

    return Scaffold(
      body:SafeArea(
        child:Center(
          child:SingleChildScrollView(
            padding:const EdgeInsets.all(22),
            child:ConstrainedBox(
              constraints:const BoxConstraints(maxWidth:540),
              child:Column(
                crossAxisAlignment:CrossAxisAlignment.stretch,
                children:[
                  const Align(
                    alignment:Alignment.center,
                    child:NexusBrandMark(size:68)),
                  const SizedBox(height:12),
                  Text(
                    step==0?'Welcome to $family':'Complete your profile',
                    textAlign:TextAlign.center,
                    style:const TextStyle(fontSize:26,fontWeight:FontWeight.w900)),
                  const SizedBox(height:12),
                  _progress(),
                  const SizedBox(height:22),
                  AnimatedSwitcher(
                    duration:const Duration(milliseconds:220),
                    child:KeyedSubtree(
                      key:ValueKey(step),
                      child:pages[step])),
                  const SizedBox(height:20),
                  Row(children:[
                    if(step>0)...[
                      Expanded(child:OutlinedButton(
                        onPressed:saving?null:back,
                        child:const Text('Back'))),
                      const SizedBox(width:10),
                    ],
                    Expanded(
                      flex:2,
                      child:FilledButton.icon(
                        onPressed:saving?null:(step<3?next:save),
                        icon:saving
                          ?const SizedBox(
                            width:18,height:18,
                            child:CircularProgressIndicator(strokeWidth:2))
                          :Icon(step<3
                            ?Icons.arrow_forward_rounded
                            :Icons.check_circle_outline_rounded),
                        label:Text(
                          saving
                            ?'Saving...'
                            :(step<3?'Continue':'Finish setup')))),
                  ]),
                  const SizedBox(height:10),
                  Text(
                    'Step ${step+1} of 4',
                    textAlign:TextAlign.center,
                    style:const TextStyle(fontSize:10.5,color:Color(0xFF7A8494))),
                ]))))));
  }
}


class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  Map<String, dynamic>? data;
  Map<String, dynamic>? analytics;
  Map<String, dynamic>? intelligence;
  Map<String, dynamic>? goalsSummary;
  Map<String, dynamic>? monthlySummary;
  Map<String, dynamic>? me;
  String? error;
  final ScrollController _dashboardScroll=ScrollController();

  void _dashboardScrollBy(double delta){
    if(!_dashboardScroll.hasClients)return;
    final target=(_dashboardScroll.offset+delta).clamp(0.0,_dashboardScroll.position.maxScrollExtent).toDouble();
    _dashboardScroll.animateTo(target,duration:const Duration(milliseconds:180),curve:Curves.easeOut);
  }

  Future<void> load() async {
    try {
      final values = await Future.wait([
        Api.get('/dashboard'),
        Api.get('/analytics'),
        Api.get('/intelligence'),
        Api.get('/goals-summary'),
        Api.get('/monthly-financial-summary'),
        Api.get('/me'),
      ]);
      if (mounted) {
        final meData=Map<String,dynamic>.from(values[5]);
        CurrencyState.setCode('${meData['currency_code']??CurrencyState.code}');
        PlanState.fromServer(meData['subscription_plan']);
        setState(() {
          data = Map<String, dynamic>.from(values[0]);
          analytics = Map<String, dynamic>.from(values[1]);
          intelligence = Map<String, dynamic>.from(values[2]);
          goalsSummary = Map<String, dynamic>.from(values[3]);
          monthlySummary = Map<String, dynamic>.from(values[4]);
          me = meData;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  void _onExpenseChanged(){if(mounted)load();}
  @override void initState() {
    super.initState();
    NexusRefresh.expenses.addListener(_onExpenseChanged);
    load();
  }
  @override void dispose(){
    NexusRefresh.expenses.removeListener(_onExpenseChanged);
    _dashboardScroll.dispose();
    super.dispose();
  }

  Future<void> _downloadHomeMonthlyReport()async{
    if(!PlanState.allows(NexusPlan.ai)){
      if(!mounted)return;
      await Navigator.push(context,MaterialPageRoute(builder:(_)=>const PremiumPreviewPage(
        title:'AI Monthly Report',
        description:'AI plan unlocks one-click monthly PDF download with surplus, tax provision, goal allocation and family insights.',
        requiredPlan:NexusPlan.ai)));
      return;
    }
    try{
      final month=DateFormat('yyyy-MM').format(DateTime.now());
      final bytes=await Api.downloadBytes('/monthly-report.pdf?month=$month&currency_code=${CurrencyState.code}');
      await LocalFileBridge.savePdf('nexus-family-report-$month.pdf',bytes);
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Monthly report downloaded')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(nexusAuthMessage(e))));
    }
  }

  Future<void> _changeCurrency()async{
    final chosen=await showDialog<String>(
      context:context,
      builder:(d)=>SimpleDialog(
        title:const Text('Family currency'),
        children:CurrencyState.symbols.entries.map((e)=>SimpleDialogOption(
          onPressed:()=>Navigator.pop(d,e.key),
          child:Row(children:[
            SizedBox(width:38,child:Text(e.value,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w800))),
            Text(e.key,style:const TextStyle(fontWeight:FontWeight.w800)),
            if(e.key==CurrencyState.code)...[
              const Spacer(),const Icon(Icons.check_rounded,color:nexusBlue)
            ]
          ]),
        )).toList(),
      ),
    );
    if(chosen==null || chosen==CurrencyState.code)return;
    try{
      await Api.put('/settings/currency',{'currency_code':chosen});
      if(mounted)setState(()=>CurrencyState.setCode(chosen));
      await load();
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(nexusAuthMessage(e))));
    }
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    Api.token = null;
    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginPage()),
        (_) => false,
      );
    }
  }

  Widget _insightCard(String label, String value, IconData icon, {String? subtitle}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF2FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: nexusBlue),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: Color(0xFF687386), fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: ink)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle, style: const TextStyle(fontSize: 12, color: Color(0xFF7B8494))),
              ],
            ],
          )),
        ]),
      ),
    );
  }

  Widget _homeShortcut({
    required String label,required IconData icon,required Widget page,
    required NexusPlan plan,required Color tint,
  }){
    final unlocked=PlanState.allows(plan);
    return Tooltip(
      message:unlocked?label:'$label • ${plan==NexusPlan.ai?'AI':'PLUS'}',
      child:InkWell(
        borderRadius:BorderRadius.circular(14),
        onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>unlocked?page:PremiumPreviewPage(
          title:label,
          description:plan==NexusPlan.ai
            ?'$label is available with Nexus AI.'
            :'$label is available with Nexus Plus.',
          requiredPlan:plan))).then((_)=>load()),
        child:Container(
          width:56,padding:const EdgeInsets.symmetric(vertical:7,horizontal:3),
          decoration:BoxDecoration(
            color:tint.withValues(alpha:.10),
            borderRadius:BorderRadius.circular(14),
            border:Border.all(color:tint.withValues(alpha:.16))),
          child:Column(mainAxisSize:MainAxisSize.min,children:[
            Stack(clipBehavior:Clip.none,children:[
              Icon(icon,color:tint,size:21),
              if(!unlocked)Positioned(right:-8,top:-7,child:Container(
                padding:const EdgeInsets.symmetric(horizontal:3,vertical:1),
                decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(5)),
                child:Text(plan==NexusPlan.ai?'AI':'PLUS',style:TextStyle(fontSize:6.5,fontWeight:FontWeight.w900,color:tint)))),
            ]),
            const SizedBox(height:3),
            Text(label,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.center,
              style:const TextStyle(fontSize:7.8,fontWeight:FontWeight.w800)),
          ]),
        ),
      ),
    );
  }

  Widget _homeShortcutBar(){
    return Wrap(spacing:5,runSpacing:5,alignment:WrapAlignment.center,children:[
      _homeShortcut(label:'Goals',icon:Icons.flag_rounded,page:const GoalsPage(),plan:NexusPlan.plus,tint:nexusBlue),
      _homeShortcut(label:'Tax',icon:Icons.receipt_long_rounded,page:const TaxCenterPage(),plan:NexusPlan.ai,tint:const Color(0xFF7B61FF)),
      _homeShortcut(label:'Bank Recon',icon:Icons.account_balance_rounded,page:const AccountsStatementsPage(),plan:NexusPlan.plus,tint:const Color(0xFF168A72)),
      _homeShortcut(label:'Budget',icon:Icons.pie_chart_rounded,page:const BudgetsPage(),plan:NexusPlan.plus,tint:const Color(0xFFE58B2A)),
      _homeShortcut(label:'Invest',icon:Icons.show_chart_rounded,page:const InvestmentsPage(),plan:NexusPlan.plus,tint:const Color(0xFFB64A75)),
    ]);
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(
      title:MediaQuery.sizeOf(c).width<700
        ?const Row(mainAxisSize:MainAxisSize.min,children:[
            NexusBrandMark(size:30),
            SizedBox(width:7),
            Text('NEXUS',style:TextStyle(fontWeight:FontWeight.w900,letterSpacing:1.5,fontSize:17)),
          ])
        :const Text('Nexus Family OS', style: TextStyle(fontWeight: FontWeight.w800)),
      actions: [
        if(monthlySummary!=null && MediaQuery.sizeOf(c).width>=700)IconButton(
          onPressed:_downloadHomeMonthlyReport,
          tooltip:PlanState.allows(NexusPlan.ai)?'Download monthly PDF':'Monthly PDF • AI',
          icon:const Icon(Icons.picture_as_pdf_rounded,size:22),
        ),
        if(me!=null)TextButton(
          onPressed:_changeCurrency,
          style:TextButton.styleFrom(
            padding:EdgeInsets.symmetric(
              horizontal:MediaQuery.sizeOf(c).width<700?5:10)),
          child:Text(
            MediaQuery.sizeOf(c).width<700
              ?CurrencyState.code
              :'${CurrencyState.symbol} ${CurrencyState.code}',
            style:const TextStyle(fontWeight:FontWeight.w900,fontSize:11)),
        ),
        if(me!=null)Padding(
          padding:const EdgeInsets.symmetric(horizontal:4),
          child:ActionChip(
            avatar:Icon(
              PlanState.current==NexusPlan.ai?Icons.auto_awesome_rounded:
              PlanState.current==NexusPlan.plus?Icons.workspace_premium_rounded:
              Icons.person_outline_rounded,
              size:16,color:nexusBlue),
            label:Text(
              PlanState.label,
              style:TextStyle(
                fontWeight:FontWeight.w900,
                fontSize:MediaQuery.sizeOf(c).width<700?9:12)),
            onPressed:()=>Navigator.push(
              c,MaterialPageRoute(builder:(_)=>PlansPage(
                highlight:PlanState.current==NexusPlan.free
                  ?NexusPlan.plus
                  :PlanState.current==NexusPlan.plus?NexusPlan.ai:NexusPlan.ai))),
          ),
        ),
        if (me != null) InkWell(
          borderRadius:BorderRadius.circular(30),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const ProfileFamilyPage())).then((_)=>load()),
          child:Padding(
            padding:const EdgeInsets.symmetric(horizontal:8),
            child:Row(children:[
              CircleAvatar(
                radius:16,backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,
                child:Text('${me!['name']}'.isEmpty?'?':'${me!['name']}'[0].toUpperCase(),style:const TextStyle(fontWeight:FontWeight.w900)),
              ),
              if(MediaQuery.sizeOf(c).width>=700)...[
                const SizedBox(width:7),
                Text('${me!['name']}',style:const TextStyle(fontWeight:FontWeight.w700,color:Color(0xFF687386))),
              ],
            ]),
          ),
        ),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_dashboardScrollBy(-520),tooltip:'Page up',icon:const Icon(Icons.keyboard_arrow_up_rounded)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_dashboardScrollBy(520),tooltip:'Page down',icon:const Icon(Icons.keyboard_arrow_down_rounded)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed: load, tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed: logout, tooltip: 'Logout', icon: const Icon(Icons.logout_rounded)),
      ],
    ),
    bottomNavigationBar: const AppBottomNav(selectedIndex: 0),
    body: error != null
      ? Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline_rounded, size: 44, color: Colors.red),
            const SizedBox(height: 12),
            Text(error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('Retry')),
          ]),
        ))
      : (data == null || analytics == null || intelligence == null || goalsSummary == null || monthlySummary == null)
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
          onRefresh: load,
          child: LayoutBuilder(builder: (context, constraints) {
            final wide = constraints.maxWidth > 900;
            final monthTotal = ((data!['month_total'] as num?) ?? 0).toDouble();
            final familyBudget = ((analytics!['family_budget'] as num?) ?? 0).toDouble();
            final budgetPct = ((analytics!['family_budget_used_pct'] as num?) ?? 0).toDouble();
            final projected = ((analytics!['projected_month_end'] as num?) ?? 0).toDouble();
            final dailyAvg = ((analytics!['daily_average'] as num?) ?? 0).toDouble();
            final topCategory = Map<String,dynamic>.from(analytics!['top_category'] ?? {});
            final topPayment = Map<String,dynamic>.from(analytics!['top_payment_mode'] ?? {});
            final change = analytics!['month_change_pct'];

            return Focus(
              autofocus:true,
              onKeyEvent:(node,event){
                if(event is KeyDownEvent){
                  if(event.logicalKey==LogicalKeyboardKey.arrowDown){_dashboardScrollBy(90);return KeyEventResult.handled;}
                  if(event.logicalKey==LogicalKeyboardKey.arrowUp){_dashboardScrollBy(-90);return KeyEventResult.handled;}
                  if(event.logicalKey==LogicalKeyboardKey.pageDown){_dashboardScrollBy(520);return KeyEventResult.handled;}
                  if(event.logicalKey==LogicalKeyboardKey.pageUp){_dashboardScrollBy(-520);return KeyEventResult.handled;}
                }
                return KeyEventResult.ignored;
              },
              child:Scrollbar(
              controller:_dashboardScroll,
              thumbVisibility: wide,
              child: ListView(
                controller:_dashboardScroll,
                primary: false,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 12, wide ? 28 : 16, 140),
                children: [
                  TimeAwareHomeHero(
                    name:'${me!['name']}',
                    safe:((monthlySummary!['safe_to_allocate'] as num?)??0).toDouble(),
                    pending:((monthlySummary!['pending_commitments'] as num?)??0).toDouble(),
                    change:change is num?change:null),
                  if(!wide)...[
                    const SizedBox(height:8),
                    Align(alignment:Alignment.centerRight,child:_homeShortcutBar()),
                  ],
                  const SizedBox(height: 12),

                  if (wide)
                    Row(children: [
                      Expanded(child: MetricCard('Today', '${CurrencyState.symbol}${((data!['today_total'] as num?) ?? 0).toStringAsFixed(0)}', Icons.today_rounded)),
                      const SizedBox(width: 12),
                      Expanded(child: MetricCard('This month', '${CurrencyState.symbol}${monthTotal.toStringAsFixed(0)}', Icons.calendar_month_rounded)),
                      const SizedBox(width: 12),
                      Expanded(child: MetricCard(
                        'Monthly budget',
                        familyBudget > 0 ? '${CurrencyState.symbol}${familyBudget.toStringAsFixed(0)} • ${budgetPct.toStringAsFixed(0)}%' : 'Not set',
                        Icons.account_balance_wallet_outlined,
                      )),
                    ])
                  else
                    _MobileMoneySnapshot(
                      today:((data!['today_total'] as num?)??0).toDouble(),
                      month:monthTotal,
                      budget:familyBudget,
                      budgetPct:budgetPct,
                      safe:((monthlySummary?['safe_to_allocate'] as num?)??0).toDouble(),
                    ),

                  const SizedBox(height: 12),
                  CompactHomeOverview(
                    dailyAvg:dailyAvg,
                    projected:projected,
                    topCategory:'${topCategory['category'] ?? '—'}',
                    topPayment:'${topPayment['payment_mode'] ?? '—'}',
                    dailyTrend:List<Map<String,dynamic>>.from((analytics!['daily_trend'] as List).map((e)=>Map<String,dynamic>.from(e))),
                    categoryMix:List<Map<String,dynamic>>.from((analytics!['category_mix'] as List).map((e)=>Map<String,dynamic>.from(e))),
                    memberMix:List<Map<String,dynamic>>.from((analytics!['member_mix'] as List).map((e)=>Map<String,dynamic>.from(e))),
                  ),

                  const SizedBox(height:16),
                  IntelligenceAlertsCard(data:intelligence!),

                  const SizedBox(height:16),
                  LayoutBuilder(builder:(context,box){
                    final panels=<Widget>[
                      _HomePanel(title:'Budget watch',icon:Icons.account_balance_wallet_outlined,child:BudgetWatchCard(
                        familyBudget:familyBudget,familySpent:monthTotal,projected:projected,
                        categoryBudgets:List<Map<String,dynamic>>.from((analytics!['category_budgets'] as List).map((e)=>Map<String,dynamic>.from(e))),
                        paymentLimits:List<Map<String,dynamic>>.from((analytics!['payment_limits'] as List).map((e)=>Map<String,dynamic>.from(e))),
                        onOpen:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const BudgetsPage())).then((_)=>load()))),
                      _HomePanel(title:'Upcoming obligations',icon:Icons.event_note_rounded,
                        child:FinancialCalendarSummaryCard(onOpen:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const FinancialHubPage())).then((_)=>load()))),
                      _HomePanel(title:'Family wealth',icon:Icons.show_chart_rounded,
                        child:WealthSummaryCard(onOpen:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const InvestmentsPage())).then((_)=>load()))),
                      _HomePanel(title:'Cash flow',icon:Icons.account_balance_wallet_rounded,
                        child:CashFlowSummaryCard(onOpen:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const MonthlyReportPage())).then((_)=>load()))),
                    ];
                    if(box.maxWidth>800)return GridView.count(
                      crossAxisCount:2,shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),
                      crossAxisSpacing:12,mainAxisSpacing:12,childAspectRatio:2.15,children:panels);
                    return _MobileHomeLinks(
                      onBudget:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const BudgetsPage())).then((_)=>load()),
                      onBills:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const FinancialHubPage())).then((_)=>load()),
                      onWealth:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const InvestmentsPage())).then((_)=>load()),
                      onReport:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const MonthlyReportPage())).then((_)=>load()),
                    );
                  }),
                  const SizedBox(height:22),
                  Card(child:InkWell(
                    borderRadius:BorderRadius.circular(18),
                    onTap:()=>PlanState.allows(NexusPlan.plus)
                      ?Navigator.push(c,MaterialPageRoute(builder:(_)=>const GoalsPage()))
                      :Navigator.push(c,MaterialPageRoute(builder:(_)=>const PremiumPreviewPage(
                          title:'Goals',
                          description:'Track family goals, monthly savings and required contribution to stay on target.',
                          requiredPlan:NexusPlan.plus))),
                    child:Padding(
                      padding:const EdgeInsets.all(14),
                      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                        Row(children:[
                          const Icon(Icons.flag_rounded,color:nexusBlue),
                          const SizedBox(width:8),
                          const Expanded(child:Text('Family Goals',style:TextStyle(fontSize:16,fontWeight:FontWeight.w900))),
                          if(!PlanState.allows(NexusPlan.plus))const Text('🔒 PLUS'),
                          const Icon(Icons.chevron_right_rounded),
                        ]),
                        const SizedBox(height:10),
                        Wrap(spacing:8,runSpacing:8,children:[
                          Chip(label:Text('${goalsSummary!['goal_count']??0} goals')),
                          Chip(label:Text('Saved ${CurrencyState.symbol}${((goalsSummary!['saved_total'] as num?)??0).toStringAsFixed(0)}')),
                          Chip(label:Text('This month ${CurrencyState.symbol}${((goalsSummary!['saved_this_month'] as num?)??0).toStringAsFixed(0)}')),
                          Chip(label:Text('Need ${CurrencyState.symbol}${((goalsSummary!['monthly_required_total'] as num?)??0).toStringAsFixed(0)}/mo')),
                        ]),
                        const SizedBox(height:8),
                        LinearProgressIndicator(
                          value:(((goalsSummary!['overall_progress_pct'] as num?)??0).toDouble().clamp(0,100))/100,
                          minHeight:8,
                          borderRadius:BorderRadius.circular(8),
                        ),
                        const SizedBox(height:5),
                        Text(
                          '${((goalsSummary!['overall_progress_pct'] as num?)??0).toStringAsFixed(0)}% of family goal targets funded',
                          style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                      ]),
                    ),
                  )),
                  const SizedBox(height:12),
                  Card(child:InkWell(
                    borderRadius:BorderRadius.circular(18),
                    onTap:()=>PlanState.allows(NexusPlan.plus)
                      ?Navigator.push(c,MaterialPageRoute(builder:(_)=>const MonthlyReportPage()))
                      :Navigator.push(c,MaterialPageRoute(builder:(_)=>const PremiumPreviewPage(
                          title:'Monthly Financial Report',
                          description:'See true surplus after commitments and goals, then decide how much can safely move to savings or investments.',
                          requiredPlan:NexusPlan.plus))),
                    child:Padding(
                      padding:const EdgeInsets.symmetric(horizontal:14,vertical:12),
                      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                        Row(children:[
                          Container(
                            width:38,height:38,
                            decoration:BoxDecoration(color:const Color(0xFFEAF2FF),borderRadius:BorderRadius.circular(10)),
                            child:const Icon(Icons.savings_outlined,color:nexusBlue,size:21)),
                          const SizedBox(width:10),
                          const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                            Text('Surplus & savings plan',style:TextStyle(fontSize:15,fontWeight:FontWeight.w900)),
                            Text('What is genuinely safe to move after commitments and goals',
                              style:TextStyle(fontSize:10.5,color:Color(0xFF687386))),
                          ])),
                          if(!PlanState.allows(NexusPlan.plus))const Text('🔒 PLUS'),
                          const Icon(Icons.chevron_right_rounded),
                        ]),
                        const SizedBox(height:10),
                        Wrap(spacing:7,runSpacing:7,children:[
                          Chip(label:Text('Free cash ${CurrencyState.symbol}${((monthlySummary!['free_cash_after_commitments'] as num?)??0).toStringAsFixed(0)}')),
                          Chip(label:Text('Goal need/mo ${CurrencyState.symbol}${((monthlySummary!['goal_monthly_required'] as num?)??0).toStringAsFixed(0)}')),
                          Chip(label:Text('True surplus ${CurrencyState.symbol}${((monthlySummary!['true_surplus'] as num?)??0).toStringAsFixed(0)}')),
                          Chip(label:Text('Safe to allocate ${CurrencyState.symbol}${((monthlySummary!['safe_to_allocate'] as num?)??0).toStringAsFixed(0)}')),
                        ]),
                      ]),
                    ),
                  )),
                  const SizedBox(height:22),
                  const SectionTitle('Recent expenses'),
                  const SizedBox(height: 10),
                  ...(data!['recent'] as List).map((x) => Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                      leading: CircleAvatar(
                        backgroundColor: const Color(0xFFEAF2FF),
                        foregroundColor: nexusBlue,
                        child: Icon(_categoryIcon(x['category'])),
                      ),
                      title: Text(x['category'], style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${x['member']} • ${x['payment_mode']}\n${_prettyDate(x['expense_date'])} • ${x['visibility']}'),
                      isThreeLine: true,
                      trailing: Text('${CurrencyState.symbol}${(x['amount'] as num).toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  )),
                ],
              ),
            ),
          );
        }),
        ),
  );
}

class IntelligenceAlertsCard extends StatelessWidget{
  final Map<String,dynamic> data;
  const IntelligenceAlertsCard({super.key,required this.data});

  IconData _icon(String type){
    if(type=='payment')return Icons.notifications_active_outlined;
    if(type=='cash_flow')return Icons.account_balance_wallet_outlined;
    if(type=='budget')return Icons.speed_rounded;
    return Icons.auto_awesome_outlined;
  }
  Color _tone(String severity){
    if(severity=='critical')return Colors.red;
    if(severity=='warning')return Colors.orange;
    return nexusBlue;
  }

  @override Widget build(BuildContext c){
    final rows=List<Map<String,dynamic>>.from(
      ((data['alerts'] as List?)??[]).map((e)=>Map<String,dynamic>.from(e)));
    final summary=Map<String,dynamic>.from(data['summary']??{});
    return Card(child:Padding(
      padding:const EdgeInsets.all(14),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[
          Container(padding:const EdgeInsets.all(8),decoration:BoxDecoration(
            color:const Color(0xFFEAF2FF),borderRadius:BorderRadius.circular(10)),
            child:const Icon(Icons.auto_awesome_rounded,color:nexusBlue,size:20)),
          const SizedBox(width:9),
          const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Nexus intelligence',style:TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
            Text('Explainable alerts from your current family finances',style:TextStyle(fontSize:11,color:Color(0xFF687386))),
          ])),
          if(((summary['critical'] as num?)??0)>0)
            Chip(label:Text('${summary['critical']} urgent'),visualDensity:VisualDensity.compact),
        ]),
        if(rows.isEmpty)...[
          const SizedBox(height:12),
          const Row(children:[Icon(Icons.check_circle_outline_rounded,color:Colors.green),
            SizedBox(width:8),Expanded(child:Text('No urgent financial alerts right now.'))]),
        ] else ...[
          const SizedBox(height:8),
          ...rows.take(MediaQuery.sizeOf(c).width<600?2:4).map((x){
            final tone=_tone('${x['severity']}');
            return Container(
              margin:const EdgeInsets.only(top:7),
              padding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
              decoration:BoxDecoration(
                border:Border.all(color:tone.withValues(alpha:.25)),
                borderRadius:BorderRadius.circular(11)),
              child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Icon(_icon('${x['type']}'),color:tone,size:20),
                const SizedBox(width:9),
                Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text('${x['title']}',style:const TextStyle(fontWeight:FontWeight.w800,fontSize:13)),
                  const SizedBox(height:2),
                  Text('${x['message']}',style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                  if('${x['action']??''}'.isNotEmpty)...[
                    const SizedBox(height:3),
                    Text('${x['action']}',style:TextStyle(fontSize:11,fontWeight:FontWeight.w700,color:tone)),
                  ],
                ])),
              ]),
            );
          }),
          if(rows.length>(MediaQuery.sizeOf(c).width<600?2:4))...[
            const SizedBox(height:6),
            Align(
              alignment:Alignment.centerRight,
              child:TextButton.icon(
                onPressed:()=>Navigator.push(
                  c,MaterialPageRoute(builder:(_)=>const IntelligencePage())),
                icon:const Icon(Icons.arrow_forward_rounded,size:17),
                label:Text('View all ${rows.length} alerts')),
            ),
          ],
        ],
      ]),
    ));
  }
}

class _HomePanel extends StatelessWidget{
  final String title;final IconData icon;final Widget child;
  const _HomePanel({required this.title,required this.icon,required this.child});
  @override Widget build(BuildContext c)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Icon(icon,size:18,color:nexusBlue),const SizedBox(width:6),
      Text(title,style:const TextStyle(fontSize:15,fontWeight:FontWeight.w900))]),
    const SizedBox(height:5),Expanded(child:child),
  ]);
}

class AnalyticsCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget child;
  const AnalyticsCard({super.key, required this.title, required this.subtitle, required this.child});

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ink)),
          const SizedBox(height: 2),
          Text(subtitle, style: const TextStyle(color: Color(0xFF7B8494), fontSize: 12)),
          const SizedBox(height: 16),
          SizedBox(height: 250, child: child),
        ],
      ),
    ),
  );
}

class SpendingLineChart extends StatelessWidget {
  final List<Map<String,dynamic>> rows;
  const SpendingLineChart({super.key, required this.rows});

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Center(child: Text('No spending data yet'));
    final spots = <FlSpot>[];
    for (var i = 0; i < rows.length; i++) {
      spots.add(FlSpot(i.toDouble(), ((rows[i]['amount'] as num?) ?? 0).toDouble()));
    }
    return LineChart(LineChartData(
      minY: 0,
      gridData: const FlGridData(show: true, drawVerticalLine: false),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles: AxisTitles(sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 48,
          getTitlesWidget: (v, meta) => Text(_compactMoney(v), style: const TextStyle(fontSize: 10, color: Color(0xFF7B8494))),
        )),
        bottomTitles: AxisTitles(sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 28,
          interval: rows.length > 14 ? 5 : 2,
          getTitlesWidget: (v, meta) {
            final i = v.round();
            if (i < 0 || i >= rows.length) return const SizedBox.shrink();
            final d = DateTime.tryParse(rows[i]['date'] ?? '');
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(d == null ? '' : '${d.day}', style: const TextStyle(fontSize: 10, color: Color(0xFF7B8494))),
            );
          },
        )),
      ),
      lineTouchData: LineTouchData(
        touchTooltipData: LineTouchTooltipData(
          getTooltipColor: (_) => const Color(0xFF334155),
          tooltipBorderRadius: BorderRadius.circular(7),
          tooltipPadding: const EdgeInsets.symmetric(horizontal:8,vertical:5),
          getTooltipItems: (spots)=>spots.map((s)=>LineTooltipItem(
            '${CurrencyState.symbol}${s.y.toStringAsFixed(0)}',
            const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700),
          )).toList(),
        ),
        getTouchedSpotIndicator:(barData,spotIndexes)=>spotIndexes.map((_)=>TouchedSpotIndicatorData(
          const FlLine(color:nexusBlue,strokeWidth:1),
          FlDotData(
            show:true,
            getDotPainter:(spot,percent,bar,index)=>FlDotCirclePainter(
              radius:4,
              color:nexusBlue,
              strokeWidth:2,
              strokeColor:Colors.white,
            ),
          ),
        )).toList(),
      ),
      lineBarsData: [
        LineChartBarData(
          spots: spots,
          isCurved: true,
          curveSmoothness: 0.22,
          preventCurveOverShooting: true,
          preventCurveOvershootingThreshold: 2.0,
          color: nexusBlue,
          barWidth: 3,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(show: true, color: const Color(0x121267E5)),
        )
      ],
    ));
  }
}

class CategoryPieChart extends StatelessWidget {
  final List<Map<String,dynamic>> rows;
  const CategoryPieChart({super.key, required this.rows});

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Center(child: Text('No category data yet'));
    final total = rows.fold<double>(0, (s, x) => s + ((x['amount'] as num?) ?? 0).toDouble());
    final visible = rows.take(6).toList();
    final palette = [
      nexusBlue,
      const Color(0xFF5E88E5),
      const Color(0xFF7DA7F2),
      const Color(0xFF3F51B5),
      const Color(0xFF78909C),
      const Color(0xFF90CAF9),
    ];
    return Row(children: [
      Expanded(
        child: PieChart(PieChartData(
          centerSpaceRadius: 42,
          sectionsSpace: 2,
          sections: List.generate(visible.length, (i) {
            final a = ((visible[i]['amount'] as num?) ?? 0).toDouble();
            return PieChartSectionData(
              value: a,
              color: palette[i % palette.length],
              radius: 54,
              title: total > 0 ? '${(a / total * 100).round()}%' : '',
              titleStyle: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white),
            );
          }),
        )),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: ListView.builder(
          itemCount: visible.length,
          itemBuilder: (c, i) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: palette[i % palette.length], shape: BoxShape.circle)),
              const SizedBox(width: 7),
              Expanded(child: Text('${visible[i]['category']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11))),
              Text(_compactMoney(((visible[i]['amount'] as num?) ?? 0).toDouble()), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ),
    ]);
  }
}

class SimpleBarChart extends StatelessWidget {
  final List<Map<String,dynamic>> rows;
  final String labelKey;
  const SimpleBarChart({super.key, required this.rows, required this.labelKey});

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Center(child: Text('No data yet'));
    final visible = rows.take(6).toList();
    return BarChart(BarChartData(
      alignment: BarChartAlignment.spaceAround,
      borderData: FlBorderData(show: false),
      gridData: const FlGridData(show: true, drawVerticalLine: false),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles: AxisTitles(sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 46,
          getTitlesWidget: (v, meta) => Text(_compactMoney(v), style: const TextStyle(fontSize: 10, color: Color(0xFF7B8494))),
        )),
        bottomTitles: AxisTitles(sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 34,
          getTitlesWidget: (v, meta) {
            final i = v.round();
            if (i < 0 || i >= visible.length) return const SizedBox.shrink();
            final label = '${visible[i][labelKey]}';
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SizedBox(width: 62, child: Text(label, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 9))),
            );
          },
        )),
      ),
      barGroups: List.generate(visible.length, (i) => BarChartGroupData(
        x: i,
        barRods: [
          BarChartRodData(
            toY: ((visible[i]['amount'] as num?) ?? 0).toDouble(),
            width: 22,
            color: nexusBlue,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
          )
        ],
      )),
    ));
  }
}

class BudgetWatchCard extends StatelessWidget {
  final double familyBudget,familySpent,projected;
  final List<Map<String,dynamic>> categoryBudgets,paymentLimits;
  final VoidCallback? onOpen;
  const BudgetWatchCard({
    super.key,
    required this.familyBudget,
    required this.familySpent,
    required this.projected,
    required this.categoryBudgets,
    required this.paymentLimits,
    this.onOpen,
  });

  @override Widget build(BuildContext c){
    if(familyBudget<=0){
      return InkWell(
        onTap:onOpen,
        child:Padding(
          padding:const EdgeInsets.all(12),
          child:Row(children:[
            const Icon(Icons.account_balance_wallet_outlined,color:nexusBlue),
            const SizedBox(width:9),
            const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('No monthly budget set',style:TextStyle(fontWeight:FontWeight.w900)),
              Text('Set one so Nexus can warn before spending runs ahead.',
                style:TextStyle(fontSize:10.5,color:Color(0xFF687386))),
            ])),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),
      );
    }

    final remaining=familyBudget-familySpent;
    final pct=familySpent/familyBudget;
    final projectedGap=familyBudget-projected;

    final categoryRisk=categoryBudgets
      .where((x)=>((x['budget'] as num?)??0).toDouble()>0)
      .map((x){
        final spent=((x['spent'] as num?)??0).toDouble();
        final budget=((x['budget'] as num?)??0).toDouble();
        return {...x,'risk_pct':spent/budget};
      }).toList()
      ..sort((a,b)=>((b['risk_pct'] as num).toDouble()).compareTo((a['risk_pct'] as num).toDouble()));

    final risky=categoryRisk.where((x)=>((x['risk_pct'] as num).toDouble())>=.8).take(2).toList();

    String action;
    if(projected>familyBudget){
      action='At the current pace, month-end spend may exceed budget by ${CurrencyState.symbol}${(projected-familyBudget).toStringAsFixed(0)}.';
    }else if(pct>=.8){
      action='Only ${CurrencyState.symbol}${remaining.clamp(0,double.infinity).toStringAsFixed(0)} remains. Slow discretionary spending.';
    }else{
      action='You are within plan. About ${CurrencyState.symbol}${projectedGap.clamp(0,double.infinity).toStringAsFixed(0)} of headroom is forecast.';
    }

    return InkWell(
      onTap:onOpen,
      child:Padding(
        padding:const EdgeInsets.all(12),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text('Budget control',style:TextStyle(fontWeight:FontWeight.w900)),
              Text(
                remaining>=0
                  ?'${CurrencyState.symbol}${remaining.toStringAsFixed(0)} remaining'
                  :'${CurrencyState.symbol}${(-remaining).toStringAsFixed(0)} over budget',
                style:TextStyle(
                  fontSize:17,fontWeight:FontWeight.w900,
                  color:remaining<0?Colors.red:nexusBlue)),
            ])),
            Text('${(pct*100).toStringAsFixed(0)}%',
              style:TextStyle(fontWeight:FontWeight.w900,color:pct>=1?Colors.red:nexusBlue)),
          ]),
          const SizedBox(height:7),
          ClipRRect(borderRadius:BorderRadius.circular(7),child:LinearProgressIndicator(
            value:pct.clamp(0.0,1.0).toDouble(),
            minHeight:7,
            backgroundColor:const Color(0xFFE8EDF5),
            color:pct>=1?Colors.red:(pct>=.8?Colors.orange:nexusBlue))),
          const SizedBox(height:7),
          Text('Forecast month-end ${CurrencyState.symbol}${projected.toStringAsFixed(0)}',
            style:const TextStyle(fontSize:10.5,fontWeight:FontWeight.w700,color:Color(0xFF687386))),
          if(risky.isNotEmpty)...[
            const SizedBox(height:5),
            Text(
              'Watch: ${risky.map((x)=>'${x['category']} ${(((x['risk_pct'] as num).toDouble())*100).toStringAsFixed(0)}%').join(' • ')}',
              maxLines:1,overflow:TextOverflow.ellipsis,
              style:const TextStyle(fontSize:10.5,color:Color(0xFF687386))),
          ],
          const SizedBox(height:7),
          Row(children:[
            const Icon(Icons.lightbulb_outline_rounded,size:16,color:nexusBlue),
            const SizedBox(width:5),
            Expanded(child:Text(action,
              maxLines:2,overflow:TextOverflow.ellipsis,
              style:const TextStyle(fontSize:10.5,fontWeight:FontWeight.w700))),
            const Icon(Icons.chevron_right_rounded,size:18),
          ]),
        ]),
      ),
    );
  }
}

String _compactMoney(double v) {
  if (v.abs() >= 10000000) return '${CurrencyState.symbol}${(v / 10000000).toStringAsFixed(1)}Cr';
  if (v.abs() >= 100000) return '${CurrencyState.symbol}${(v / 100000).toStringAsFixed(1)}L';
  if (v.abs() >= 1000) return '${CurrencyState.symbol}${(v / 1000).toStringAsFixed(0)}K';
  return '${CurrencyState.symbol}${v.toStringAsFixed(0)}';
}

class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle(this.text, {super.key});
  @override Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink));
}

class MetricCard extends StatelessWidget {
  final String label, value;
  final IconData icon;
  const MetricCard(this.label, this.value, this.icon, {super.key});

  @override
  Widget build(BuildContext c) => Card(
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 86),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal:14,vertical:12),
        child: Row(children:[
          Container(
            width:40,height:40,
            decoration:BoxDecoration(
              color:const Color(0xFFEAF2FF),
              borderRadius:BorderRadius.circular(11),
            ),
            child:Icon(icon,color:nexusBlue,size:21),
          ),
          const SizedBox(width:12),
          Expanded(child:Column(
            mainAxisSize:MainAxisSize.min,
            crossAxisAlignment:CrossAxisAlignment.start,
            children:[
              Text(label,
                maxLines:1,overflow:TextOverflow.ellipsis,
                style:const TextStyle(
                  fontSize:11,color:Color(0xFF687386),fontWeight:FontWeight.w700)),
              const SizedBox(height:3),
              FittedBox(
                fit:BoxFit.scaleDown,
                alignment:Alignment.centerLeft,
                child:Text(value,
                  maxLines:1,
                  style:const TextStyle(
                    fontSize:22,fontWeight:FontWeight.w900,color:ink)),
              ),
            ],
          )),
        ]),
      ),
    ),
  );
}

class AddExpensePage extends StatefulWidget {
  final Map<String, dynamic>? existing;
  const AddExpensePage({super.key, this.existing});
  @override State<AddExpensePage> createState() => _AddExpensePageState();
}

class _AddExpensePageState extends State<AddExpensePage> {
  List cats = [];
  List members = [];
  int? category;
  int? paidByUserId;
  final amount = TextEditingController(), note = TextEditingController();
  String payment = 'UPI', visibility = 'family';
  DateTime expenseDate = DateTime.now();
  bool saving = false;

  List<Map<String,dynamic>> get payerMembers {
    final byUserId=<int,Map<String,dynamic>>{};
    for(final raw in members){
      final m=Map<String,dynamic>.from(raw);
      int? userId;
      if(m['account_type']=='login'){
        userId=(m['id'] as num?)?.toInt();
      }else if(m['account_type']=='family_member' && m['login_status']=='active'){
        userId=(m['linked_user_id'] as num?)?.toInt();
      }
      if(userId!=null){
        byUserId[userId]={
          ...m,
          'payer_user_id':userId,
        };
      }
    }
    return byUserId.values.toList();
  }

  final paymentModes = const [
    ('UPI', Icons.qr_code_2_rounded),
    ('Cash', Icons.payments_outlined),
    ('Credit Card', Icons.credit_card_rounded),
    ('Bank Debit', Icons.account_balance_outlined),
    ('Bank Transfer', Icons.account_balance_outlined),
  ];

  @override
  void initState() {
    super.initState();
    Future.wait([Api.get('/categories'), Api.get('/family/members'), Api.get('/me')]).then((values) {
      if (mounted) setState(() {
        cats = values[0];
        members = values[1];
        final me = values[2];

        final validCategoryIds=cats.map<int>((x)=>(x['id'] as num).toInt()).toSet();
        final requestedCategory=(widget.existing?['category_id'] as num?)?.toInt();
        category=(requestedCategory!=null && validCategoryIds.contains(requestedCategory))
          ?requestedCategory
          :(cats.isNotEmpty?(cats.first['id'] as num).toInt():null);

        final requestedPayer=((widget.existing?['member_id'] ?? me['id']) as num?)?.toInt();
        final validPayers=payerMembers.map<int>((x)=>(x['payer_user_id'] as num).toInt()).toSet();
        final meId=(me['id'] as num?)?.toInt();
        if(requestedPayer!=null && validPayers.contains(requestedPayer)){
          paidByUserId=requestedPayer;
        }else if(meId!=null && validPayers.contains(meId)){
          paidByUserId=meId;
        }else{
          paidByUserId=validPayers.isNotEmpty?validPayers.first:null;
        }

        if (widget.existing != null) {
          amount.text = (widget.existing!['amount'] as num).toString();
          note.text = widget.existing!['note'] ?? '';
          payment = widget.existing!['payment_mode'] ?? 'UPI';
          visibility = widget.existing!['visibility'] ?? 'family';
          expenseDate = DateTime.parse(widget.existing!['expense_date']);
        }
      });
    });
  }

  Future<void> pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: expenseDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null) setState(() => expenseDate = picked);
  }

  Future<void> save() async {
    if (category == null || amount.text.trim().isEmpty) return;
    final parsed = double.tryParse(amount.text.replaceAll(',', '').trim());
    if (parsed == null || parsed <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid amount')));
      return;
    }
    setState(() => saving = true);
    try {
      final body = {
        'category_id': category,
        'amount': parsed,
        'expense_date': DateFormat('yyyy-MM-dd').format(expenseDate),
        'payment_mode': payment,
        'note': note.text.trim(),
        'visibility': visibility,
        'paid_by_user_id': paidByUserId,
        'source': widget.existing?['source'] ?? 'manual',
      };
      if (widget.existing == null) {
        await Api.post('/expenses', body);
      } else {
        await Api.put('/expenses/${widget.existing!['id']}', body);
      }
      NexusRefresh.expenseChanged();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(nexusAuthMessage(e))));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext c) => CallbackShortcuts(
    bindings:{
      const SingleActivator(LogicalKeyboardKey.enter):(){
        if(!saving) save();
      },
      const SingleActivator(LogicalKeyboardKey.numpadEnter):(){
        if(!saving) save();
      },
      const SingleActivator(LogicalKeyboardKey.escape):(){
        if(!saving) Navigator.maybePop(c);
      },
    },
    child:Focus(
      autofocus:true,
      child:Scaffold(
    appBar: AppBar(title: Text(widget.existing == null ? 'Add Expense' : 'Edit Expense', style: const TextStyle(fontWeight: FontWeight.w800))),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Scrollbar(
          child: ListView(
          primary: true,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 150),
          children: [
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textInputAction:TextInputAction.done,
              onSubmitted:(_){if(!saving)save();},
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              decoration: InputDecoration(labelText: 'Amount', prefixText: '${CurrencyState.symbol}  ', prefixIcon: Icon(Icons.currency_rupee_rounded)),
            ),
            const SizedBox(height: 18),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: pickDate,
              child: InputDecorator(
                decoration: InputDecoration(labelText: 'Date', prefixIcon: Icon(Icons.calendar_today_outlined), suffixIcon: Icon(Icons.chevron_right_rounded)),
                child: Text(DateFormat('dd MMM yyyy').format(expenseDate), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(height: 18),
            DropdownButtonFormField<int>(
              initialValue: payerMembers.any((m)=>m['payer_user_id']==paidByUserId)?paidByUserId:null,
              decoration: InputDecoration(labelText: 'Paid by', prefixIcon: Icon(Icons.person_outline_rounded)),
              items: payerMembers.map<DropdownMenuItem<int>>((m) => DropdownMenuItem<int>(
                value: (m['payer_user_id'] as num).toInt(),
                child: Text('${m['name']} • ${m['login_status']=='active'?'App user':m['role']}'),
              )).toList(),
              onChanged: (v) => setState(() => paidByUserId = v),
            ),
            const SizedBox(height: 22),
            const Text('Category', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10, runSpacing: 10,
              children: cats.map((x) {
                final selected = category == x['id'];
                return ChoiceChip(
                  selected: selected,
                  showCheckmark: false,
                  avatar: Icon(_categoryIcon(x['name']), size: 20, color: selected ? nexusBlue : const Color(0xFF687386)),
                  label: Text(x['name']),
                  onSelected: (_) => setState(() => category = x['id']),
                  selectedColor: const Color(0xFFEAF2FF),
                  side: BorderSide(color: selected ? nexusBlue : const Color(0xFFDDE4EF)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                );
              }).toList(),
            ),
            const SizedBox(height: 22),
            const Text('Payment mode', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10, runSpacing: 10,
              children: paymentModes.map((m) {
                final selected = payment == m.$1;
                return ChoiceChip(
                  selected: selected,
                  showCheckmark: false,
                  avatar: Icon(m.$2, size: 20, color: selected ? nexusBlue : const Color(0xFF687386)),
                  label: Text(m.$1),
                  onSelected: (_) => setState(() => payment = m.$1),
                  selectedColor: const Color(0xFFEAF2FF),
                  side: BorderSide(color: selected ? nexusBlue : const Color(0xFFDDE4EF)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                );
              }).toList(),
            ),
            const SizedBox(height: 22),
            TextField(
              controller:note,
              textInputAction:TextInputAction.done,
              onSubmitted:(_){if(!saving)save();},
              decoration:InputDecoration(labelText:'Note (optional)',prefixIcon:Icon(Icons.edit_note_rounded)),
            ),
            const SizedBox(height: 22),
            const Text('Visibility', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'family', icon: Icon(Icons.groups_rounded), label: Text('Family')),
                ButtonSegment(value: 'admin', icon: Icon(Icons.admin_panel_settings_outlined), label: Text('Admin only')),
                ButtonSegment(value: 'private', icon: Icon(Icons.lock_outline_rounded), label: Text('Private')),
              ],
              selected: {visibility},
              onSelectionChanged: (v) => setState(() => visibility = v.first),
              showSelectedIcon: false,
            ),
          ],
        ),
        ),
      ),
    ),
    bottomNavigationBar: SafeArea(
      minimum: const EdgeInsets.fromLTRB(18,8,18,14),
      child: Row(children:[
        SizedBox(height:54,child:OutlinedButton.icon(
          onPressed:()=>Navigator.pushAndRemoveUntil(c,MaterialPageRoute(builder:(_)=>const DashboardPage()),(_)=>false),
          icon:const Icon(Icons.home_outlined),label:const Text('Home'))),
        const SizedBox(width:10),
        SizedBox(height:54,child:OutlinedButton.icon(
          onPressed:saving?null:()=>Navigator.maybePop(c),
          icon:const Icon(Icons.close_rounded),label:const Text('Cancel'))),
        const SizedBox(width:10),
        Expanded(child:SizedBox(height:54,child:FilledButton.icon(
          onPressed:saving?null:save,
          icon:const Icon(Icons.save_outlined),
          label:Text(saving?'Saving...':(widget.existing==null?'Save Expense':'Update Expense'),
            style:const TextStyle(fontSize:16,fontWeight:FontWeight.w800)),
          style:FilledButton.styleFrom(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))),
        ))),
      ]),
    ),
      ),
    ),
  );
}


class JoinFamilyPage extends StatefulWidget{
  const JoinFamilyPage({super.key});
  @override State<JoinFamilyPage> createState()=>_JoinFamilyPageState();
}
class _JoinFamilyPageState extends State<JoinFamilyPage>{
  final code=TextEditingController();
  final email=TextEditingController();
  final password=TextEditingController();
  final name=TextEditingController();

  bool loading=false;
  bool obscure=true;
  bool createMode=false;

  bool get signedIn=>Supabase.instance.client.auth.currentSession!=null;

  Future<Session?> _ensureSession() async {
    final existing=Supabase.instance.client.auth.currentSession;
    if(existing!=null)return existing;

    final mail=email.text.trim();
    if(mail.isEmpty || password.text.isEmpty){
      throw Exception('Enter the invited email and password.');
    }

    if(createMode){
      if(name.text.trim().isEmpty){
        throw Exception('Enter your name.');
      }
      final response=await Supabase.instance.client.auth.signUp(
        email:mail,
        password:password.text,
        data:{
          'full_name':name.text.trim(),
          'family_name':'Temporary Family',
          'currency_code':CurrencyState.code,
        });
      if(response.session==null){
        throw Exception(
          'Account created. Verify your email, then return and sign in to join.');
      }
      return response.session;
    }

    final response=await Supabase.instance.client.auth.signInWithPassword(
      email:mail,
      password:password.text);
    return response.session;
  }

  Future<void> join()async{
    final value=code.text.trim().toUpperCase();
    if(value.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Enter the invitation code.')));
      return;
    }

    setState(()=>loading=true);
    try{
      final session=await _ensureSession();
      if(session==null)throw Exception('Could not establish login session.');

      Api.token=session.accessToken;

      // Provision/link the Nexus application profile first.
      await Api.get('/me');

      // Then move/link that cloud identity into the invited family.
      await Api.post('/family/invitations/accept',{'invite_code':value});
      NexusRefresh.familyChanged();

      if(!mounted)return;
      await showDialog(
        context:context,
        barrierDismissible:false,
        builder:(d)=>AlertDialog(
          icon:const Icon(
            Icons.family_restroom_rounded,
            size:42,
            color:Color(0xFF168A72)),
          title:const Text('Family joined'),
          content:const Text(
            'Your Nexus account is now linked to this family. Family data will sync across your devices.',
            textAlign:TextAlign.center),
          actions:[
            FilledButton(
              onPressed:()=>Navigator.pop(d),
              child:const Text('Continue'))
          ]));

      if(mounted){
        final me=Map<String,dynamic>.from(await Api.get('/me'));
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder:(_)=>me['member_setup_required']==true
              ?const MemberSetupWizard()
              :const DashboardPage()),
          (_)=>false);
      }
    }catch(e){
      final raw=e.toString();
      final lower=raw.toLowerCase();
      String message;

      if(raw.contains('different email')){
        message='This invitation belongs to another email. Use the exact email that was invited.';
      }else if(raw.contains('Valid invitation not found')){
        message='That invitation code is invalid, cancelled, or has already been used.';
      }else if(lower.contains('invalid login credentials')){
        message='No matching login was found. If this is your first time, choose Create account below.';
      }else if(lower.contains('user already registered') ||
               lower.contains('already been registered')){
        message='An account already exists for this email. Switch to Sign in and use your existing password.';
      }else if(lower.contains('email not confirmed') ||
               lower.contains('verify your email')){
        message='Verify this email first, then return and sign in to join the family.';
      }else if(raw.contains('Enter the invited email')){
        message='Enter the invited email and password.';
      }else if(raw.contains('Enter your name')){
        message='Enter your name to create the account.';
      }else{
        message='Could not join family. ${raw.replaceFirst('Exception: ', '')}';
      }

      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content:Text(message),
            duration:const Duration(seconds:7)));
      }
    }finally{
      if(mounted)setState(()=>loading=false);
    }
  }

  @override void dispose(){
    code.dispose();
    email.dispose();
    password.dispose();
    name.dispose();
    super.dispose();
  }

  @override Widget build(BuildContext c){
    final hasSession=signedIn;
    final currentEmail=Supabase.instance.client.auth.currentUser?.email ?? '';

    return Scaffold(
      appBar:AppBar(title:const Text('Join a family')),
      body:SafeArea(
        child:Center(
          child:SingleChildScrollView(
            padding:const EdgeInsets.all(24),
            child:ConstrainedBox(
              constraints:const BoxConstraints(maxWidth:460),
              child:Column(
                crossAxisAlignment:CrossAxisAlignment.stretch,
                children:[
                  const Icon(
                    Icons.family_restroom_rounded,
                    size:58,
                    color:Color(0xFF285FD7)),
                  const SizedBox(height:16),
                  const Text(
                    'Join your family',
                    textAlign:TextAlign.center,
                    style:TextStyle(
                      fontSize:26,
                      fontWeight:FontWeight.w900)),
                  const SizedBox(height:8),

                  Text(
                    hasSession
                      ?'Signed in as $currentEmail. Enter the invitation code.'
                      :createMode
                        ?'Create your Nexus login using the same email that received the invitation.'
                        :'Already have a Nexus account? Sign in with the invited email.',
                    textAlign:TextAlign.center,
                    style:const TextStyle(
                      color:Color(0xFF687386),
                      height:1.45)),
                  const SizedBox(height:22),

                  if(!hasSession)...[
                    SegmentedButton<bool>(
                      segments:const [
                        ButtonSegment<bool>(
                          value:false,
                          icon:Icon(Icons.login_rounded),
                          label:Text('Sign in')),
                        ButtonSegment<bool>(
                          value:true,
                          icon:Icon(Icons.person_add_alt_1_rounded),
                          label:Text('Create account')),
                      ],
                      selected:{createMode},
                      onSelectionChanged:(v)=>setState(()=>createMode=v.first)),
                    const SizedBox(height:16),

                    if(createMode)...[
                      TextField(
                        controller:name,
                        textInputAction:TextInputAction.next,
                        decoration:const InputDecoration(
                          labelText:'Your name',
                          prefixIcon:Icon(Icons.person_outline_rounded))),
                      const SizedBox(height:12),
                    ],

                    TextField(
                      controller:email,
                      keyboardType:TextInputType.emailAddress,
                      textInputAction:TextInputAction.next,
                      decoration:const InputDecoration(
                        labelText:'Invited email',
                        prefixIcon:Icon(Icons.mail_outline_rounded))),
                    const SizedBox(height:12),

                    TextField(
                      controller:password,
                      obscureText:obscure,
                      textInputAction:TextInputAction.next,
                      decoration:InputDecoration(
                        labelText:createMode?'Create password':'Password',
                        prefixIcon:const Icon(Icons.lock_outline_rounded),
                        suffixIcon:IconButton(
                          onPressed:()=>setState(()=>obscure=!obscure),
                          icon:Icon(
                            obscure
                              ?Icons.visibility_outlined
                              :Icons.visibility_off_outlined)))),
                    const SizedBox(height:16),
                  ],

                  TextField(
                    controller:code,
                    textCapitalization:TextCapitalization.characters,
                    textAlign:TextAlign.center,
                    maxLength:6,
                    style:const TextStyle(
                      fontSize:24,
                      fontWeight:FontWeight.w900,
                      letterSpacing:4),
                    decoration:const InputDecoration(
                      labelText:'Invite code',
                      counterText:'',
                      prefixIcon:Icon(Icons.key_rounded))),
                  const SizedBox(height:18),

                  SizedBox(
                    height:50,
                    child:FilledButton(
                      onPressed:loading?null:join,
                      child:Text(
                        loading
                          ?'Joining...'
                          :hasSession
                            ?'Join family'
                            :createMode
                              ?'Create account & join'
                              :'Sign in & join'))),
                ]))))));
  }
}


class FamilyMembersPage extends StatefulWidget {
  const FamilyMembersPage({super.key});
  @override State<FamilyMembersPage> createState()=>_FamilyMembersPageState();
}
class _FamilyMembersPageState extends State<FamilyMembersPage> {
  List members=[], invites=[];
  Map<String,dynamic>? me;
  final email=TextEditingController();
  String role='adult';
  bool loading=true;

  Future<void> load() async {
    try {
      final values=await Future.wait([Api.get('/me'),Api.get('/family/members')]);
      me=Map<String,dynamic>.from(values[0]); members=values[1];
      if(me!['is_admin']==true){
        final rawInvites=await Api.get('/family/invitations') as List;
        invites=rawInvites.where((x){
          final status='${x['status']??'pending'}'.toLowerCase();
          return status=='pending' || status=='created' || status=='sent';
        }).map((x){
          final m=Map<String,dynamic>.from(x);
          if('${m['role']}'.toLowerCase()=='member')m['role']='adult';
          return m;
        }).toList();
      }
      if(mounted)setState(()=>loading=false);
    } catch(e) {
      if(mounted){setState(()=>loading=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    }
  }
  void _onFamilyChanged(){if(mounted)load();}
  @override void initState(){
    super.initState();
    NexusRefresh.family.addListener(_onFamilyChanged);
    load();
  }
  @override void dispose(){
    NexusRefresh.family.removeListener(_onFamilyChanged);
    email.dispose();
    super.dispose();
  }

  Future<void> invite() async {
    if(email.text.trim().isEmpty)return;
    try {
      final d=await Api.post('/family/invitations',{'email':email.text.trim(),'role':role=='member'?'adult':role});
      email.clear();
      if(mounted) {
        await showDialog(context:context,builder:(c)=>AlertDialog(
          title:const Text('Invite created'),
          content:SelectableText('Share this code with ${d['email']}:\n\n${d['invite_code']}',style:const TextStyle(fontSize:22,fontWeight:FontWeight.w800)),
          actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Done'))],
        ));
        NexusRefresh.familyChanged();
        load();
      }
    } catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
  }

  Future<void> _inviteMember(Map<String,dynamic> m) async {
    final email=TextEditingController(text:'${m['login_email']??''}');
    String role='adult';
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(
      builder:(c,setLocal)=>AlertDialog(
        title:Text('Invite ${m['name']} to Nexus'),
        content:SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('This login will be linked to the existing family profile. No second family-tree person will be created.'),
          const SizedBox(height:12),
          TextField(controller:email,decoration:InputDecoration(labelText:'Email address')),
          const SizedBox(height:12),
          DropdownButtonFormField<String>(
            initialValue:role,
            decoration:InputDecoration(labelText:'App role'),
            items:const [
              DropdownMenuItem(value:'adult',child:Text('Member')),
              DropdownMenuItem(value:'viewer',child:Text('View only')),
              DropdownMenuItem(value:'admin',child:Text('Admin')),
            ],
            onChanged:(v)=>setLocal(()=>role=v??'adult'),
          ),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Create invite')),
        ],
      ),
    ));
    if(ok!=true || email.text.trim().isEmpty)return;
    try{
      final r=await Api.post('/family/dependents/${m['id']}/invite',{'email':email.text.trim(),'role':role=='member'?'adult':role});
      if(!mounted)return;
      final code='${r['invite_code']??''}';
      await showDialog(context:context,builder:(c)=>AlertDialog(
        title:const Text('Invitation ready'),
        content:SelectableText(code.isEmpty
          ?'The existing account was linked to this family member.'
          :'Invite ${email.text.trim()} using code: $code'),
        actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Done'))],
      ));
      await load();
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }
  }

  Future<void> _linkExisting(Map<String,dynamic> m) async {
    try{
      final candidates=await Api.get('/family/link-candidates') as List;
      if(!mounted)return;
      if(candidates.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No unlinked login accounts found in this family.')));
        return;
      }
      int? selected=candidates.first['id'];
      final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(
        builder:(c,setLocal)=>AlertDialog(
          title:Text('Link login to ${m['name']}'),
          content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,children:[
            const Text('Use this to merge a duplicate login identity with this family profile. Financial history stays with the login account.'),
            const SizedBox(height:12),
            DropdownButtonFormField<int>(
              initialValue:selected,
              decoration:InputDecoration(labelText:'Existing login account'),
              items:candidates.map<DropdownMenuItem<int>>((x)=>DropdownMenuItem(
                value:x['id'],child:Text('${x['name']} • ${x['email']}'))).toList(),
              onChanged:(v)=>setLocal(()=>selected=v),
            ),
          ])),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Link & merge')),
          ],
        ),
      ));
      if(ok==true && selected!=null){
        await Api.post('/family/dependents/${m['id']}/link-account',{'user_id':selected});
        await load();
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Account linked. Duplicate family identity removed.')));
      }
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }
  }

  Future<void> _unlinkAccount(Map<String,dynamic> m) async {
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const Text('Unlink app login?'),
      content:Text('${m['name']} will remain in the family tree, but the app login will no longer be attached to this profile.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Unlink')),
      ],
    ));
    if(ok==true){
      await Api.post('/family/dependents/${m['id']}/unlink-account',{});
      await load();
    }
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Family Members',style:TextStyle(fontWeight:FontWeight.w800))),
    bottomNavigationBar: const AppBottomNav(selectedIndex: 4),
    body:loading?const Center(child:CircularProgressIndicator()):Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:820),
      child:ListView(padding:const EdgeInsets.fromLTRB(18,10,18,80),children:[
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(me?['family_name']??'Your family',
              style:const TextStyle(fontSize:24,fontWeight:FontWeight.w900,color:ink)),
            const SizedBox(height:3),
            Text('${members.length} member${members.length==1?'':'s'}',
              style:const TextStyle(color:Color(0xFF687386))),
          ])),
          if(me?['is_admin']==true)FilledButton.icon(
            onPressed:()async{
              final controller=TextEditingController();
              String inviteRole='adult';
              final ok=await showDialog<bool>(
                context:c,builder:(d)=>StatefulBuilder(builder:(d,setLocal)=>AlertDialog(
                  title:const Text('Invite family member'),
                  content:SizedBox(width:420,child:Column(
                    mainAxisSize:MainAxisSize.min,children:[
                      TextField(
                        controller:controller,
                        keyboardType:TextInputType.emailAddress,
                        decoration:InputDecoration(labelText:'Email address')),
                      const SizedBox(height:10),
                      DropdownButtonFormField<String>(
                        initialValue:inviteRole,
                        decoration:InputDecoration(labelText:'Role'),
                        items:const[
                          DropdownMenuItem(value:'adult',child:Text('Member')),
                          DropdownMenuItem(value:'viewer',child:Text('Viewer')),
                          DropdownMenuItem(value:'admin',child:Text('Family Admin')),
                        ],
                        onChanged:(v)=>setLocal(()=>inviteRole=v??'adult')),
                    ])),
                  actions:[
                    TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
                    FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Create invite')),
                  ],
                )));
              if(ok==true && controller.text.trim().isNotEmpty){
                email.text=controller.text.trim();
                role=inviteRole;
                await invite();
              }
            },
            icon:const Icon(Icons.person_add_alt_1_rounded,size:18),
            label:const Text('Invite')),
        ]),
        if(me?['is_admin']==true && invites.isNotEmpty)...[
          const SizedBox(height:10),
          Card(child:ExpansionTile(
            leading:const Icon(Icons.mark_email_unread_outlined,color:nexusBlue),
            title:Text('${invites.length} pending invitation${invites.length==1?'':'s'}',
              style:const TextStyle(fontWeight:FontWeight.w800)),
            children:invites.take(10).map<Widget>((x)=>ListTile(
              dense:true,
              title:Text('${x['email']}'),
              subtitle:Text('${x['role']} • ${x['status']??'pending'}'),
              trailing:SelectableText('${x['invite_code']??''}',
                style:const TextStyle(fontWeight:FontWeight.w800)),
            )).toList(),
          )),
        ],
        const SizedBox(height:14),
        ...members.map((m)=>Card(child:Padding(
          padding:const EdgeInsets.all(13),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
              CircleAvatar(
                radius:22,
                backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,
                child:Text('${m['name']}'[0].toUpperCase(),
                  style:const TextStyle(fontWeight:FontWeight.w900))),
              const SizedBox(width:11),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('${m['name']}',
                  maxLines:2,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
                const SizedBox(height:2),
                Text(
                  '${m['relationship']} • ${m['age']??'DOB not set'}'
                  '${m['gender'].toString().isEmpty?'':' • ${m['gender']}'}'
                  '${m['occupation_type'].toString().isEmpty?'':' • ${m['occupation_type']}'}',
                  style:const TextStyle(fontSize:11.5,color:Color(0xFF687386),height:1.35)),
                if(m['login_email'].toString().isNotEmpty)Text(
                  '${m['login_email']}',
                  maxLines:1,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(fontSize:10.5,color:Color(0xFF7C8696))),
              ])),
              Icon(
                m['health_insurance_status']=='Covered'
                  ?Icons.health_and_safety_rounded:Icons.shield_outlined,
                color:m['health_insurance_status']=='Covered'
                  ?Colors.green:const Color(0xFF9AA4B2)),
            ]),
            const SizedBox(height:9),
            Wrap(spacing:6,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[
              Chip(
                avatar:Icon(
                  m['login_status']=='active'
                    ?Icons.verified_user_rounded:Icons.person_outline_rounded,size:14),
                label:Text(
                  m['login_status']=='active'?'App access':'No login',
                  style:const TextStyle(fontSize:10)),
                visualDensity:VisualDensity.compact),
              if(me?['is_admin']==true && m['account_type']=='family_member' && m['login_status']!='active')
                FilledButton.tonalIcon(
                  icon:const Icon(Icons.person_add_alt_1_rounded,size:17),
                  label:const Text('Invite',style:TextStyle(fontSize:10.5)),
                  onPressed:()=>_inviteMember(Map<String,dynamic>.from(m))),
              if(me?['is_admin']==true && m['account_type']=='family_member' && m['login_status']!='active')
                IconButton.filledTonal(
                  icon:const Icon(Icons.link_rounded,size:19),
                  tooltip:'Link existing login',
                  onPressed:()=>_linkExisting(Map<String,dynamic>.from(m))),
              if(me?['is_admin']==true && m['account_type']=='family_member' && m['login_status']=='active')
                IconButton.filledTonal(
                  icon:const Icon(Icons.link_off_rounded,size:19),
                  tooltip:'Unlink login',
                  onPressed:()=>_unlinkAccount(Map<String,dynamic>.from(m))),
              if(me?['is_admin']==true)IconButton.filledTonal(
                icon:const Icon(Icons.edit_outlined,size:19),tooltip:'Edit',
                onPressed:()=>Navigator.push(c,MaterialPageRoute(
                  builder:(_)=>FamilyMemberEditPage(
                    initial:Map<String,dynamic>.from(m)))).then((_)=>load())),
              if(me?['is_admin']==true && !(m['account_type']=='login' && m['id']==me!['id']))
                IconButton.filledTonal(
                  icon:const Icon(Icons.person_remove_outlined,size:19),
                  tooltip:'Remove',
                  onPressed:()async{
                    final ok=await showDialog<bool>(context:c,builder:(d)=>AlertDialog(
                      title:const Text('Remove family member?'),
                      content:Text(m['account_type']=='login'
                        ?'Remove ${m['name']} from the active family? Historical financial records will be preserved.'
                        :'Remove ${m['name']} from this family?'),
                      actions:[
                        TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
                        FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Remove')),
                      ]))??false;
                    if(ok){
                      if(m['account_type']=='login')await Api.delete('/family/users/${m['id']}/remove');
                      else await Api.delete('/family/dependents/${m['id']}');
                      load();
                    }
                  }),
            ]),
          ]),
        ))),
      ]),
    )),
  );
}



class CashFlowSummaryCard extends StatefulWidget {
  final VoidCallback onOpen;
  const CashFlowSummaryCard({super.key, required this.onOpen});
  @override State<CashFlowSummaryCard> createState()=>_CashFlowSummaryCardState();
}
class _CashFlowSummaryCardState extends State<CashFlowSummaryCard>{
  Map<String,dynamic>? d;
  @override void initState(){super.initState();Api.get('/cash-flow').then((x){if(mounted)setState(()=>d=Map<String,dynamic>.from(x));});}
  @override Widget build(BuildContext c){
    if(d==null)return const Card(child:Padding(padding:EdgeInsets.all(18),child:LinearProgressIndicator()));
    final income=((d!['income'] as num?)??0).toDouble(), exp=((d!['expenses'] as num?)??0).toDouble(), net=((d!['net_cash_flow'] as num?)??0).toDouble();
    return Card(child:InkWell(onTap:widget.onOpen,borderRadius:BorderRadius.circular(16),child:Padding(
      padding:const EdgeInsets.all(12),child:Column(children:[
        Row(children:[
          Expanded(child:_MiniMoney('Income',income,Icons.south_west_rounded)),
          Expanded(child:_MiniMoney('Expenses',exp,Icons.north_east_rounded)),
          Expanded(child:_MiniMoney('Net cash',net,Icons.savings_outlined)),
        ]),
        const SizedBox(height:12),
        Row(children:[
          Expanded(child:Text('Pending commitments ${CurrencyState.symbol}${((d!['pending_commitments'] as num?)??0).toStringAsFixed(0)} • Free cash ${CurrencyState.symbol}${((d!['free_cash_after_commitments'] as num?)??0).toStringAsFixed(0)}',
            style:const TextStyle(color:Color(0xFF687386)))),
          const Icon(Icons.chevron_right_rounded),
        ])
      ]),
    )));
  }
}
class _MiniMoney extends StatelessWidget{
  final String label;final double value;final IconData icon;
  const _MiniMoney(this.label,this.value,this.icon);
  @override Widget build(BuildContext c)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Icon(icon,color:nexusBlue,size:20),const SizedBox(height:5),
    Text(label,style:const TextStyle(fontSize:12,color:Color(0xFF687386))),
    Text('${CurrencyState.symbol}${value.toStringAsFixed(0)}',style:const TextStyle(fontSize:18,fontWeight:FontWeight.w900)),
  ]);
}

class CashFlowPage extends StatefulWidget{
  const CashFlowPage({super.key});
  @override State<CashFlowPage> createState()=>_CashFlowPageState();
}
class _CashFlowPageState extends State<CashFlowPage>{
  Map<String,dynamic>? summary,me;
  List incomes=[],recurring=[],categories=[];
  bool loading=true;
  Future<void> load()async{
    try{
      final v=await Future.wait([Api.get('/cash-flow'),Api.get('/incomes'),Api.get('/recurring-expenses'),Api.get('/categories'),Api.get('/me')]);
      if(mounted)setState((){summary=Map<String,dynamic>.from(v[0]);incomes=v[1];recurring=v[2];categories=v[3];me=Map<String,dynamic>.from(v[4]);loading=false;});
    }catch(e){if(mounted){setState(()=>loading=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}}
  }
  @override void initState(){super.initState();load();}

  Future<void> _markPaid(dynamic r) async {
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(DateTime.now().year - 2),
      lastDate: DateTime.now(),
      helpText: 'Select payment date',
    );
    if (selectedDate == null) return;

    final controller=TextEditingController(text:(r['amount'] as num).toString());
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:Text('Mark ${r['title']} as paid?'),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.calendar_month_rounded),
          title: const Text('Payment date'),
          subtitle: Text(DateFormat('dd MMM yyyy').format(selectedDate)),
        ),
        const SizedBox(height:8),
        TextField(controller:controller,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Paid amount',prefixText:'${CurrencyState.symbol}  ')),
      ]),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Confirm paid')),
      ],
    ));
    if(ok!=true)return;
    final paid=double.tryParse(controller.text.replaceAll(',',''))??((r['amount'] as num).toDouble());
    try{
      await Api.post('/recurring-expenses/${r['id']}/mark-paid',{
        'paid_date':DateFormat('yyyy-MM-dd').format(selectedDate),
        'paid_amount':paid,
        'source':'manual'
      });
      await load();
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
  }

  Future<void> _undoPaid(dynamic r) async {
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const Text('Undo payment?'),
      content:Text('${r['title']} will move back to pending and the linked expense will be removed.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Undo')),
      ],
    ));
    if(ok==true){
      await Api.post('/recurring-payments/${r['payment_id']}/undo',{});
      await load();
    }
  }

  Future<void> _showHistory(dynamic r) async {
    try{
      final rows=await Api.get('/recurring-expenses/${r['id']}/payments');
      if(!mounted)return;
      await showDialog(context:context,builder:(c)=>AlertDialog(
        title:Text('${r['title']} payment history'),
        content:SizedBox(
          width:520,
          child:rows.isEmpty
            ?const Text('No payment history yet.')
            :ListView(
              shrinkWrap:true,
              children:rows.map<Widget>((p)=>ListTile(
                leading:Icon(p['status']=='paid'?Icons.check_circle_outline:Icons.undo_rounded,color:p['status']=='paid'?Colors.green:Colors.orange),
                title:Text('${p['month']} • ${CurrencyState.symbol}${(p['paid_amount'] as num).toStringAsFixed(0)}'),
                subtitle:Text('${_prettyDate(p['paid_date'])} • ${p['source']} • ${p['status']}'),
              )).toList(),
            ),
        ),
        actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Close'))],
      ));
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Cash Flow',style:TextStyle(fontWeight:FontWeight.w800))),
    bottomNavigationBar: const AppBottomNav(selectedIndex: 4),
    floatingActionButton:FloatingActionButton.extended(
      backgroundColor:nexusBlue,foregroundColor:Colors.white,
      onPressed:()=>showModalBottomSheet(context:c,showDragHandle:true,builder:(x)=>SafeArea(child:Wrap(children:[
        ListTile(leading:const Icon(Icons.add_card_rounded),title:const Text('Add income'),onTap:(){Navigator.pop(x);Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddIncomePage())).then((_)=>load());}),
        ListTile(leading:const Icon(Icons.repeat_rounded),title:const Text('Add recurring expense'),onTap:(){Navigator.pop(x);Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddRecurringPage())).then((_)=>load());}),
      ]))),
      icon:const Icon(Icons.add),label:const Text('Add'),
    ),
    body:loading?const Center(child:CircularProgressIndicator()):Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:1000),
      child:ListView(padding:const EdgeInsets.fromLTRB(18,10,18,100),children:[
        const Text('Monthly cash flow',style:TextStyle(fontSize:26,fontWeight:FontWeight.w900,color:ink)),
        const SizedBox(height:12),
        Wrap(spacing:10,runSpacing:10,children:[
          SizedBox(width:220,child:MetricCard('Income','${CurrencyState.symbol}${((summary!['income'] as num?)??0).toStringAsFixed(0)}',Icons.south_west_rounded)),
          SizedBox(width:220,child:MetricCard('Expenses','${CurrencyState.symbol}${((summary!['expenses'] as num?)??0).toStringAsFixed(0)}',Icons.north_east_rounded)),
          SizedBox(width:220,child:MetricCard('Current net cash','${CurrencyState.symbol}${((summary!['net_cash_flow'] as num?)??0).toStringAsFixed(0)}',Icons.savings_outlined)),
          SizedBox(width:220,child:MetricCard('Pending commitments','${CurrencyState.symbol}${((summary!['pending_commitments'] as num?)??0).toStringAsFixed(0)}',Icons.schedule_rounded)),
          SizedBox(width:220,child:MetricCard('Free cash after commitments','${CurrencyState.symbol}${((summary!['free_cash_after_commitments'] as num?)??0).toStringAsFixed(0)}',Icons.account_balance_wallet_outlined)),
          SizedBox(width:220,child:MetricCard('Planned savings rate','${((summary!['planned_savings_rate'] as num?)??0).toStringAsFixed(1)}%',Icons.percent_rounded)),
        ]),
        const SizedBox(height:24),
        const SectionTitle('Recurring commitments'),
        const SizedBox(height:8),
        if(recurring.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No recurring expenses added yet.'))),
        ...recurring.map((r)=>Card(child:ListTile(
          leading:CircleAvatar(
            backgroundColor:r['status']=='paid'?const Color(0xFFE8F5E9):const Color(0xFFEAF2FF),
            foregroundColor:r['status']=='paid'?Colors.green:nexusBlue,
            child:Icon(r['status']=='paid'?Icons.check_rounded:Icons.repeat_rounded),
          ),
          title:Text(r['title'],style:const TextStyle(fontWeight:FontWeight.w800)),
          subtitle:Text('${r['category']} • due day ${r['due_day']} • ${r['payment_mode']} • ${r['member']}\n${r['status'].toString().toUpperCase()}${r['paid_date']!=null?' • paid ${_prettyDate(r['paid_date'])}':''}'),
          isThreeLine:true,
          trailing:Wrap(
            spacing:4,
            crossAxisAlignment:WrapCrossAlignment.center,
            children:[
              Text('${CurrencyState.symbol}${(r['amount'] as num).toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w900)),
              if(me!=null && r['member_id']==me!['id'] && r['status']!='paid')
                FilledButton(
                  onPressed:()=>_markPaid(r),
                  child:const Text('Mark paid'),
                ),
              if(me!=null && r['member_id']==me!['id'] && r['status']=='paid' && r['payment_id']!=null)
                OutlinedButton(
                  onPressed:()=>_undoPaid(r),
                  child:const Text('Undo'),
                ),
              IconButton(
                tooltip:'Payment history',
                icon:const Icon(Icons.history_rounded),
                onPressed:()=>_showHistory(r),
              ),
              if(me!=null&&r['member_id']==me!['id'])
                IconButton(icon:const Icon(Icons.edit_outlined),tooltip:'Edit recurring expense',onPressed:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>AddRecurringPage(initial:Map<String,dynamic>.from(r)))).then((_)=>load())),
              if(me!=null&&r['member_id']==me!['id'])
                IconButton(icon:const Icon(Icons.delete_outline),onPressed:()async{await Api.delete('/recurring-expenses/${r['id']}');load();}),
            ],
          ),
        ))),
        const SizedBox(height:24),
        Card(child:ListTile(
          leading:const CircleAvatar(
            backgroundColor:Color(0xFFEAF2FF),foregroundColor:nexusBlue,
            child:Icon(Icons.account_balance_outlined)),
          title:const Text('Income reconciliation',style:TextStyle(fontWeight:FontWeight.w800)),
          subtitle:const Text('Match bank credits with manual income so the same income is never counted twice.'),
          trailing:const Icon(Icons.chevron_right_rounded),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const IncomeReconciliationPage())).then((_)=>load()),
        )),
        const SizedBox(height:14),
        const SectionTitle('Income history'),
        const SizedBox(height:8),
        if(incomes.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No income recorded yet.'))),
        ...incomes.map((r)=>Card(child:ListTile(
          leading:const CircleAvatar(backgroundColor:Color(0xFFEAF2FF),foregroundColor:nexusBlue,child:Icon(Icons.payments_outlined)),
          title:Text(r['source_name'],style:const TextStyle(fontWeight:FontWeight.w800)),
          subtitle:Text('${r['income_type']} • ${r['member']} • ${_prettyDate(r['income_date'])}'),
          trailing:Row(mainAxisSize:MainAxisSize.min,children:[
            Text('${CurrencyState.symbol}${(r['amount'] as num).toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w900)),
            if(me!=null&&r['member_id']==me!['id'])IconButton(icon:const Icon(Icons.delete_outline),onPressed:()async{await Api.delete('/incomes/${r['id']}');load();}),
          ]),
        ))),
      ]),
    )),
  );
}

class AddIncomePage extends StatefulWidget{
  const AddIncomePage({super.key});
  @override State<AddIncomePage> createState()=>_AddIncomePageState();
}
class _AddIncomePageState extends State<AddIncomePage>{
  final amount=TextEditingController(),source=TextEditingController(),note=TextEditingController();
  DateTime dt=DateTime.now();String type='Salary',payment='Bank Transfer',visibility='family';bool saving=false;
  Future<void> save()async{
    final a=double.tryParse(amount.text.replaceAll(',',''));if(a==null||a<=0||source.text.trim().isEmpty)return;
    setState(()=>saving=true);
    try{await Api.post('/incomes',{'amount':a,'income_date':DateFormat('yyyy-MM-dd').format(dt),'source_name':source.text.trim(),'income_type':type,'payment_mode':payment,'note':note.text.trim(),'visibility':visibility});if(mounted)Navigator.pop(context);}
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(title:const Text('Add Income',style:TextStyle(fontWeight:FontWeight.w800))),body:Center(child:ConstrainedBox(
    constraints:const BoxConstraints(maxWidth:620),child:ListView(padding:const EdgeInsets.all(18),children:[
      TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Amount',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),TextField(controller:source,decoration:InputDecoration(labelText:'Income source',hintText:'Salary, business, rent...')),
      const SizedBox(height:12),DropdownButtonFormField(value:type,decoration:InputDecoration(labelText:'Income type'),items:['Salary','Business Income','Rent Income','Interest Income','Dividend Income','Capital Gains','Investment Redemption','Other Income'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>type=v??'Salary')),
      const SizedBox(height:12),ListTile(contentPadding:EdgeInsets.zero,title:const Text('Income date'),subtitle:Text(DateFormat('dd MMM yyyy').format(dt)),trailing:const Icon(Icons.calendar_month),onTap:()async{final d=await showDatePicker(context:c,initialDate:dt,firstDate:DateTime(2000),lastDate:DateTime.now());if(d!=null)setState(()=>dt=d);}),
      const SizedBox(height:12),TextField(controller:note,decoration:InputDecoration(labelText:'Note (optional)')),
      const SizedBox(height:18),SizedBox(height:52,child:FilledButton(onPressed:saving?null:save,child:Text(saving?'Saving...':'Save Income'))),
    ]),
  )));
}

class AddRecurringPage extends StatefulWidget{
  final Map<String,dynamic>? initial;
  const AddRecurringPage({super.key,this.initial});
  @override State<AddRecurringPage> createState()=>_AddRecurringPageState();
}
class _AddRecurringPageState extends State<AddRecurringPage>{
  final title=TextEditingController(),amount=TextEditingController();List cats=[];int? category;int due=1;String payment='UPI';bool saving=false;
  @override void initState(){super.initState();final old=widget.initial;
    if(old!=null){title.text='${old['title']??''}';amount.text='${old['amount']??0}';due=(old['due_day'] as num?)?.toInt()??1;payment='${old['payment_mode']??'UPI'}';}
    Api.get('/categories').then((x){if(mounted)setState((){cats=x;category=old!=null?(old['category_id'] as num?)?.toInt():(cats.isNotEmpty?cats.first['id']:null);});});}
  Future<void> save()async{
    final a=double.tryParse(amount.text.replaceAll(',',''));if(a==null||a<=0||title.text.trim().isEmpty||category==null)return;
    setState(()=>saving=true);
    try{final body={'category_id':category,'title':title.text.trim(),'amount':a,'frequency':'monthly','due_day':due,'payment_mode':payment,'visibility':'family'};
      if(widget.initial==null)await Api.post('/recurring-expenses',body);else await Api.put('/recurring-expenses/${widget.initial!['id']}',body);
      if(mounted)Navigator.pop(context);}
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(title:Text(widget.initial==null?'Add Recurring Expense':'Edit Recurring Expense',style:const TextStyle(fontWeight:FontWeight.w800))),body:Center(child:ConstrainedBox(
    constraints:const BoxConstraints(maxWidth:620),child:ListView(padding:const EdgeInsets.all(18),children:[
      TextField(controller:title,decoration:InputDecoration(labelText:'Commitment',hintText:'Home EMI, school fee, Netflix...')),
      const SizedBox(height:12),TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Amount',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),DropdownButtonFormField<int>(value:category,decoration:InputDecoration(labelText:'Category'),items:cats.map<DropdownMenuItem<int>>((x)=>DropdownMenuItem(value:x['id'],child:Text(x['name']))).toList(),onChanged:(v)=>setState(()=>category=v)),
      const SizedBox(height:12),DropdownButtonFormField<int>(value:due,decoration:InputDecoration(labelText:'Due day of month'),items:List.generate(31,(i)=>DropdownMenuItem(value:i+1,child:Text('Day ${i+1}'))),onChanged:(v)=>setState(()=>due=v??1)),
      const SizedBox(height:12),DropdownButtonFormField(value:payment,decoration:InputDecoration(labelText:'Payment mode'),items:['UPI','Cash','Credit Card','Bank Debit'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>payment=v??'UPI')),
      const SizedBox(height:18),SizedBox(height:52,child:FilledButton(onPressed:saving?null:save,child:Text(saving?'Saving...':'Save Recurring Expense'))),
    ]),
  )));
}





class _MobileMoneySnapshot extends StatelessWidget{
  final double today,month,budget,budgetPct,safe;
  const _MobileMoneySnapshot({
    required this.today,required this.month,required this.budget,
    required this.budgetPct,required this.safe});
  Widget tile(String label,String value,IconData icon,{String? sub})=>Container(
    padding:const EdgeInsets.symmetric(horizontal:11,vertical:10),
    decoration:BoxDecoration(
      color:Colors.white,
      borderRadius:BorderRadius.circular(16),
      border:Border.all(color:const Color(0xFFE7EBF2))),
    child:Row(children:[
      Container(
        width:34,height:34,
        decoration:BoxDecoration(
          color:const Color(0xFFEAF2FF),borderRadius:BorderRadius.circular(11)),
        child:Icon(icon,color:nexusBlue,size:18)),
      const SizedBox(width:9),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(label,style:const TextStyle(fontSize:9.5,color:Color(0xFF687386),fontWeight:FontWeight.w700)),
        Text(value,maxLines:1,overflow:TextOverflow.ellipsis,
          style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900,color:ink)),
        if(sub!=null)Text(sub,maxLines:1,overflow:TextOverflow.ellipsis,
          style:const TextStyle(fontSize:9,color:Color(0xFF687386))),
      ])),
    ]));
  @override Widget build(BuildContext c)=>LayoutBuilder(builder:(c,b){
    final w=(b.maxWidth-8)/2;
    return Wrap(spacing:8,runSpacing:8,children:[
      SizedBox(width:w,child:tile('Today',CurrencyState.money(today),Icons.today_rounded)),
      SizedBox(width:w,child:tile('This month',CurrencyState.money(month),Icons.calendar_month_rounded)),
      SizedBox(width:w,child:tile('Budget used',budget>0?'${budgetPct.toStringAsFixed(0)}%':'Not set',
        Icons.account_balance_wallet_outlined,
        sub:budget>0?CurrencyState.money(budget):null)),
      SizedBox(width:w,child:tile('Safe to allocate',CurrencyState.money(safe),Icons.savings_outlined)),
    ]);
  });
}

class _MobileHomeLinks extends StatelessWidget{
  final VoidCallback onBudget,onBills,onWealth,onReport;
  const _MobileHomeLinks({
    required this.onBudget,required this.onBills,
    required this.onWealth,required this.onReport});
  Widget item(String text,IconData icon,VoidCallback tap)=>InkWell(
    onTap:tap,borderRadius:BorderRadius.circular(14),
    child:Container(
      padding:const EdgeInsets.symmetric(horizontal:10,vertical:10),
      decoration:BoxDecoration(
        color:const Color(0xFFF8FAFD),
        borderRadius:BorderRadius.circular(14),
        border:Border.all(color:const Color(0xFFE7EBF2))),
      child:Row(children:[
        Icon(icon,color:nexusBlue,size:19),const SizedBox(width:8),
        Expanded(child:Text(text,style:const TextStyle(fontSize:11,fontWeight:FontWeight.w800))),
        const Icon(Icons.chevron_right_rounded,size:18,color:Color(0xFF8A94A5)),
      ])));
  @override Widget build(BuildContext c)=>LayoutBuilder(builder:(c,b){
    final w=(b.maxWidth-8)/2;
    return Wrap(spacing:8,runSpacing:8,children:[
      SizedBox(width:w,child:item('Budget',Icons.account_balance_wallet_outlined,onBudget)),
      SizedBox(width:w,child:item('Bills & EMIs',Icons.event_note_rounded,onBills)),
      SizedBox(width:w,child:item('Investments',Icons.show_chart_rounded,onWealth)),
      SizedBox(width:w,child:item('Monthly report',Icons.description_outlined,onReport)),
    ]);
  });
}

class CompactHomeOverview extends StatelessWidget{
  final double dailyAvg,projected;
  final String topCategory,topPayment;
  final List<Map<String,dynamic>> dailyTrend,categoryMix,memberMix;
  const CompactHomeOverview({
    super.key,
    required this.dailyAvg,
    required this.projected,
    required this.topCategory,
    required this.topPayment,
    required this.dailyTrend,
    required this.categoryMix,
    required this.memberMix,
  });

  Widget memberSpending({bool compact=false}){
    if(memberMix.isEmpty)return const SizedBox.shrink();
    final total=memberMix.fold<double>(
      0,(s,x)=>s+((x['amount'] as num?)??0).toDouble());
    final rows=memberMix.take(compact?3:5).toList();
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const SizedBox(height:9),
      const Divider(height:1),
      const SizedBox(height:8),
      Row(children:[
        const Icon(Icons.groups_2_outlined,size:17,color:nexusBlue),
        const SizedBox(width:6),
        const Expanded(child:Text('Family spending',
          style:TextStyle(fontSize:12.5,fontWeight:FontWeight.w900))),
        Text(CurrencyState.money(total),
          style:const TextStyle(fontSize:10.5,color:Color(0xFF687386))),
      ]),
      const SizedBox(height:6),
      ...rows.map((x){
        final amount=((x['amount'] as num?)??0).toDouble();
        final budget=((x['budget'] as num?)??0).toDouble();
        final used=((x['used_pct'] as num?)??0).toDouble();
        final remaining=((x['remaining'] as num?)??0).toDouble();
        return Padding(
          padding:const EdgeInsets.only(bottom:5),
          child:Row(children:[
            CircleAvatar(
              radius:12,backgroundColor:const Color(0xFFEAF2FF),
              foregroundColor:nexusBlue,
              child:Text('${x['member']}'.isEmpty?'?':'${x['member']}'[0].toUpperCase(),
                style:const TextStyle(fontSize:9,fontWeight:FontWeight.w900))),
            const SizedBox(width:7),
            Expanded(child:Text('${x['member']}',
              maxLines:1,overflow:TextOverflow.ellipsis,
              style:const TextStyle(fontSize:11,fontWeight:FontWeight.w800))),
            Text(budget>0?'${used.toStringAsFixed(0)}%':'${CurrencyState.money(amount)}',
              style:TextStyle(fontSize:10.5,fontWeight:FontWeight.w900,
                color:remaining<0?Colors.red:ink)),
          ]),
        );
      }),
    ]);
  }

  @override Widget build(BuildContext c)=>Card(
    child:Padding(
      padding:const EdgeInsets.all(12),
      child:LayoutBuilder(builder:(c,k){
        final wide=k.maxWidth>720;
        if(!wide){
          final half=(k.maxWidth-7)/2;
          return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Row(children:[
              Expanded(child:Text('This month',
                style:TextStyle(fontSize:15,fontWeight:FontWeight.w900))),
              Icon(Icons.insights_rounded,color:nexusBlue,size:20),
            ]),
            const SizedBox(height:7),
            Wrap(spacing:7,runSpacing:7,children:[
              SizedBox(width:half,child:_CompactStat('Daily avg',CurrencyState.money(dailyAvg),Icons.speed_rounded)),
              SizedBox(width:half,child:_CompactStat('Projected',CurrencyState.money(projected),Icons.auto_graph_rounded)),
              SizedBox(width:half,child:_CompactStat('Top category',topCategory,Icons.category_outlined)),
              SizedBox(width:half,child:_CompactStat('Top payment',topPayment,Icons.credit_card_outlined)),
            ]),
            const SizedBox(height:7),
            SizedBox(height:108,child:SpendingLineChart(rows:dailyTrend)),
            memberSpending(compact:true),
          ]);
        }
        final stats=Wrap(spacing:8,runSpacing:8,children:[
          _CompactStat('Daily avg',CurrencyState.money(dailyAvg),Icons.speed_rounded),
          _CompactStat('Projected',CurrencyState.money(projected),Icons.auto_graph_rounded),
          _CompactStat('Top category',topCategory,Icons.category_outlined),
          _CompactStat('Top payment',topPayment,Icons.credit_card_outlined),
        ]);
        final charts=Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Expanded(flex:2,child:SizedBox(height:150,child:SpendingLineChart(rows:dailyTrend))),
          const SizedBox(width:10),
          Expanded(child:SizedBox(height:150,child:CategoryPieChart(rows:categoryMix))),
        ]);
        return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Row(children:[
            Text('This month at a glance',style:TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
            Spacer(),Icon(Icons.insights_rounded,color:nexusBlue),
          ]),
          const SizedBox(height:10),stats,const SizedBox(height:10),charts,memberSpending(),
        ]);
      }),
    ),
  );
}
class _CompactStat extends StatelessWidget{
  final String label,value;final IconData icon;
  const _CompactStat(this.label,this.value,this.icon);
  @override Widget build(BuildContext c)=>Container(
    width:double.infinity,padding:const EdgeInsets.symmetric(horizontal:8,vertical:7),
    decoration:BoxDecoration(color:const Color(0xFFF6F8FC),borderRadius:BorderRadius.circular(12)),
    child:Row(children:[
      Icon(icon,size:16,color:nexusBlue),const SizedBox(width:6),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(label,style:const TextStyle(fontSize:9.5,color:Color(0xFF687386))),
        Text(value,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w900)),
      ])),
    ]),
  );
}

class ProfileFamilyPage extends StatefulWidget{
  const ProfileFamilyPage({super.key});
  @override State<ProfileFamilyPage> createState()=>_ProfileFamilyPageState();
}
class _ProfileFamilyPageState extends State<ProfileFamilyPage>{
  Map<String,dynamic>? me;List members=[];bool loading=true;
  Future<void> load()async{
    final v=await Future.wait([Api.get('/me'),Api.get('/family/members')]);
    if(mounted)setState((){me=Map<String,dynamic>.from(v[0]);members=v[1];loading=false;});
  }
  @override void initState(){super.initState();load();}

  Future<void> _inviteMember(Map<String,dynamic> m) async {
    final email=TextEditingController(text:'${m['login_email']??''}');
    String role='adult';
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(
      builder:(c,setLocal)=>AlertDialog(
        title:Text('Invite ${m['name']} to Nexus'),
        content:SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('This login will be linked to the existing family profile. No second family-tree person will be created.'),
          const SizedBox(height:12),
          TextField(controller:email,decoration:InputDecoration(labelText:'Email address')),
          const SizedBox(height:12),
          DropdownButtonFormField<String>(
            initialValue:role,
            decoration:InputDecoration(labelText:'App role'),
            items:const [
              DropdownMenuItem(value:'adult',child:Text('Member')),
              DropdownMenuItem(value:'viewer',child:Text('View only')),
              DropdownMenuItem(value:'admin',child:Text('Admin')),
            ],
            onChanged:(v)=>setLocal(()=>role=v??'adult'),
          ),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Create invite')),
        ],
      ),
    ));
    if(ok!=true || email.text.trim().isEmpty)return;
    try{
      final r=await Api.post('/family/dependents/${m['id']}/invite',{'email':email.text.trim(),'role':role=='member'?'adult':role});
      if(!mounted)return;
      final code='${r['invite_code']??''}';
      await showDialog(context:context,builder:(c)=>AlertDialog(
        title:const Text('Invitation ready'),
        content:SelectableText(code.isEmpty
          ?'The existing account was linked to this family member.'
          :'Invite ${email.text.trim()} using code: $code'),
        actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Done'))],
      ));
      await load();
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }
  }

  Future<void> _linkExisting(Map<String,dynamic> m) async {
    try{
      final candidates=await Api.get('/family/link-candidates') as List;
      if(!mounted)return;
      if(candidates.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No unlinked login accounts found in this family.')));
        return;
      }
      int? selected=candidates.first['id'];
      final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(
        builder:(c,setLocal)=>AlertDialog(
          title:Text('Link login to ${m['name']}'),
          content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,children:[
            const Text('Use this to merge a duplicate login identity with this family profile. Financial history stays with the login account.'),
            const SizedBox(height:12),
            DropdownButtonFormField<int>(
              initialValue:selected,
              decoration:InputDecoration(labelText:'Existing login account'),
              items:candidates.map<DropdownMenuItem<int>>((x)=>DropdownMenuItem(
                value:x['id'],child:Text('${x['name']} • ${x['email']}'))).toList(),
              onChanged:(v)=>setLocal(()=>selected=v),
            ),
          ])),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Link & merge')),
          ],
        ),
      ));
      if(ok==true && selected!=null){
        await Api.post('/family/dependents/${m['id']}/link-account',{'user_id':selected});
        await load();
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Account linked. Duplicate family identity removed.')));
      }
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }
  }

  Future<void> _unlinkAccount(Map<String,dynamic> m) async {
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const Text('Unlink app login?'),
      content:Text('${m['name']} will remain in the family tree, but the app login will no longer be attached to this profile.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Unlink')),
      ],
    ));
    if(ok==true){
      await Api.post('/family/dependents/${m['id']}/unlink-account',{});
      await load();
    }
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Profile & Family',style:TextStyle(fontWeight:FontWeight.w800))),
    bottomNavigationBar:const AppBottomNav(selectedIndex:4),
    body:loading?const Center(child:CircularProgressIndicator()):Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:1000),
      child:ListView(padding:const EdgeInsets.fromLTRB(18,10,18,100),children:[
        Card(child:Padding(padding:const EdgeInsets.all(18),child:Row(children:[
          CircleAvatar(radius:34,backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,
            child:Text('${me!['name']}'[0].toUpperCase(),style:const TextStyle(fontSize:26,fontWeight:FontWeight.w900))),
          const SizedBox(width:14),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('${me!['name']}',style:const TextStyle(fontSize:22,fontWeight:FontWeight.w900)),
            Text('${me!['relationship']} • ${me!['age']??'Age not set'} • ${me!['occupation_type'].toString().isEmpty?'Occupation not set':me!['occupation_type']}',
              style:const TextStyle(color:Color(0xFF687386))),
            const SizedBox(height:4),
            Text('Health cover: ${me!['health_insurance_status']}',style:const TextStyle(color:Color(0xFF687386))),
          ])),
          FilledButton.icon(icon:const Icon(Icons.edit_outlined),label:const Text('Edit profile'),
            onPressed:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>EditProfilePage(initial:me!))).then((_)=>load())),
        ]))),
        const SizedBox(height:20),
        LayoutBuilder(builder:(context,box){
          final mobile=box.maxWidth<600;
          if(mobile){
            return Card(child:Padding(
              padding:const EdgeInsets.all(13),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[
                  const Icon(Icons.account_tree_outlined,color:nexusBlue),
                  const SizedBox(width:8),
                  const Expanded(child:Text('Family',
                    style:TextStyle(fontSize:16,fontWeight:FontWeight.w900))),
                  if(me?['is_admin']==true)TextButton.icon(
                    onPressed:()=>Navigator.push(
                      c,MaterialPageRoute(builder:(_)=>const FamilyMemberEditPage())).then((_)=>load()),
                    icon:const Icon(Icons.person_add_alt_1_rounded,size:17),
                    label:const Text('Add')),
                ]),
                const SizedBox(height:6),
                ...members.take(6).map((m)=>Padding(
                  padding:const EdgeInsets.symmetric(vertical:5),
                  child:Row(children:[
                    CircleAvatar(
                      radius:15,
                      backgroundColor:const Color(0xFFEAF2FF),
                      foregroundColor:nexusBlue,
                      child:Text(
                        '${m['name']}'.isEmpty?'?':'${m['name']}'[0].toUpperCase(),
                        style:const TextStyle(fontSize:10,fontWeight:FontWeight.w900))),
                    const SizedBox(width:9),
                    Expanded(child:Text('${m['name']}',
                      maxLines:1,overflow:TextOverflow.ellipsis,
                      style:const TextStyle(fontWeight:FontWeight.w800))),
                    Text('${m['relationship']}',
                      style:const TextStyle(fontSize:10.5,color:Color(0xFF687386))),
                  ]),
                )),
                const SizedBox(height:4),
                Align(
                  alignment:Alignment.centerRight,
                  child:TextButton.icon(
                    onPressed:()=>Navigator.push(
                      c,MaterialPageRoute(builder:(_)=>const FamilyMembersPage())),
                    icon:const Icon(Icons.arrow_forward_rounded,size:17),
                    label:const Text('Manage family'))),
              ]),
            ));
          }
          return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[
              const Expanded(child:SectionTitle('Family tree')),
              if(me?['is_admin']==true)FilledButton.icon(
                onPressed:()=>Navigator.push(
                  c,MaterialPageRoute(builder:(_)=>const FamilyMemberEditPage())).then((_)=>load()),
                icon:const Icon(Icons.person_add_alt_1_rounded),
                label:const Text('Add member')),
            ]),
            const SizedBox(height:6),
            const Text(
              'Add the person once. App login is optional and can be invited or linked later.',
              style:TextStyle(color:Color(0xFF687386))),
            const SizedBox(height:10),
            FamilyTreeView(members:members),
          ]);
        }),
        const SizedBox(height:20),
        const SectionTitle('Family members'),
        const SizedBox(height:8),
        ...members.map((m)=>Card(child:ListTile(
          leading:CircleAvatar(backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,
            child:Text('${m['name']}'[0].toUpperCase(),style:const TextStyle(fontWeight:FontWeight.w900))),
          title:Text(m['name'],style:const TextStyle(fontWeight:FontWeight.w800)),
          subtitle:Text('${m['relationship']} • ${m['age']??'DOB not set'}${m['gender'].toString().isEmpty?'':' • ${m['gender']}'}${m['occupation_type'].toString().isEmpty?'':' • ${m['occupation_type']}'}'),
          trailing:Row(mainAxisSize:MainAxisSize.min,children:[
            Icon(m['health_insurance_status']=='Covered'?Icons.health_and_safety_rounded:Icons.shield_outlined,
              color:m['health_insurance_status']=='Covered'?Colors.green:const Color(0xFF9AA4B2)),
            if(me?['is_admin']==true) IconButton(icon:const Icon(Icons.edit_outlined),tooltip:'Edit',
              onPressed:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>FamilyMemberEditPage(initial:Map<String,dynamic>.from(m)))).then((_)=>load())),
            if(me?['is_admin']==true && !(m['account_type']=='login' && m['id']==me!['id'])) IconButton(icon:const Icon(Icons.person_remove_outlined),tooltip:'Remove',
              onPressed:()async{final ok=await showDialog<bool>(context:c,builder:(d)=>AlertDialog(title:const Text('Remove family member?'),
                content:Text(m['account_type']=='login'
                  ?'Remove ${m['name']} from the active family? Their historical financial records will be preserved.'
                  :'Remove ${m['name']} from this family?'),
                actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
                FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Remove'))]))??false;
                if(ok){
                  if(m['account_type']=='login') await Api.delete('/family/users/${m['id']}/remove');
                  else await Api.delete('/family/dependents/${m['id']}');
                  load();
                }}),
          ]),
        ))),
      ]),
    )),
  );
}


class FamilyMemberEditPage extends StatefulWidget{
  final Map<String,dynamic>? initial; const FamilyMemberEditPage({super.key,this.initial});
  @override State<FamilyMemberEditPage> createState()=>_FamilyMemberEditPageState();
}
class _FamilyMemberEditPageState extends State<FamilyMemberEditPage>{
  late TextEditingController name,detail;DateTime? dob;String gender='',rel='Family Member',occ='',health='Not specified';bool saving=false;
  static const rels=['Family Member','Spouse','Son','Daughter','Father','Mother','Father-in-law','Mother-in-law','Brother','Sister','Grandparent','Grandchild','Other'];
  @override void initState(){super.initState();final x=widget.initial??{};name=TextEditingController(text:'${x['name']??''}');detail=TextEditingController(text:'${x['occupation_detail']??''}');
    gender='${x['gender']??''}';rel='${x['relationship']??'Family Member'}';if(!rels.contains(rel))rel='Family Member';occ='${x['occupation_type']??''}';health='${x['health_insurance_status']??'Not specified'}';if(x['dob']!=null)dob=DateTime.tryParse('${x['dob']}');}
  Future<void> save()async{if(name.text.trim().isEmpty)return;setState(()=>saving=true);
    final b={'name':name.text.trim(),'gender':gender,'dob':dob==null?null:DateFormat('yyyy-MM-dd').format(dob!),'relationship':rel,'occupation_type':occ,
      'occupation_detail':detail.text.trim(),'health_insurance_status':health,'health_insurer':'','health_cover_amount':0,'health_renewal_date':null,'parent_member_key':'','spouse_member_key':''};
    try{
      if(widget.initial==null){
        await Api.post('/family/dependents',b);
      }else if(widget.initial!['account_type']=='login'){
        await Api.put('/family/users/${widget.initial!['id']}/profile',{
          'name':b['name'],'gender':b['gender'],'dob':b['dob'],'relationship':b['relationship'],
          'occupation_type':b['occupation_type'],'occupation_detail':b['occupation_detail'],
          'health_insurance_status':b['health_insurance_status'],'health_insurer':'',
          'health_cover_amount':0,'health_renewal_date':null,'photo_path':'',
          'parent_user_id':null,'spouse_user_id':null
        });
      }else{
        await Api.put('/family/dependents/${widget.initial!['id']}',b);
      }
      if(mounted)Navigator.pop(context);
    }
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}finally{if(mounted)setState(()=>saving=false);}}
  @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(title:Text(widget.initial==null?'Add Family Member':'Edit Family Member')),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),child:ListView(padding:const EdgeInsets.all(18),children:[
      TextField(controller:name,decoration:InputDecoration(labelText:'Full name')),const SizedBox(height:12),
      DropdownButtonFormField<String>(initialValue:gender.isEmpty?null:gender,decoration:InputDecoration(labelText:'Gender'),items:['Male','Female','Other','Prefer not to say'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>gender=v??'')),
      const SizedBox(height:12),ListTile(title:const Text('Date of birth'),subtitle:Text(dob==null?'Select DOB':DateFormat('dd MMM yyyy').format(dob!)),trailing:const Icon(Icons.calendar_month_rounded),onTap:()async{final d=await showDatePicker(context:c,initialDate:dob??DateTime(2000),firstDate:DateTime(1920),lastDate:DateTime.now());if(d!=null)setState(()=>dob=d);}),
      const SizedBox(height:12),DropdownButtonFormField<String>(initialValue:rel,decoration:InputDecoration(labelText:'Relationship'),items:rels.map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>rel=v??'Family Member')),
      const SizedBox(height:12),DropdownButtonFormField<String>(initialValue:occ.isEmpty?null:occ,decoration:InputDecoration(labelText:'Occupation'),items:['Salaried','Business','Professional','Student','Homemaker','Retired','Other'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>occ=v??'')),
      const SizedBox(height:12),TextField(controller:detail,decoration:InputDecoration(labelText:'Employer / business / school / college (optional)')),
      const SizedBox(height:12),DropdownButtonFormField<String>(initialValue:health,decoration:InputDecoration(labelText:'Health insurance'),items:['Covered','Not covered','Not specified'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>health=v??'Not specified')),
      const SizedBox(height:20),SizedBox(height:50,child:FilledButton(onPressed:saving?null:save,child:Text(saving?'Saving...':'Save Member')))
    ]))));
}

class FamilyTreeView extends StatelessWidget{
  final List members;
  const FamilyTreeView({super.key,required this.members});

  Widget node(dynamic m,{bool primary=false}){
    return Container(
      width:primary?190:160,
      padding:const EdgeInsets.symmetric(horizontal:12,vertical:10),
      decoration:BoxDecoration(
        color:primary?const Color(0xFFF1F6FF):Colors.white,
        border:Border.all(color:primary?nexusBlue:const Color(0xFFDDE4EF),width:primary?1.5:1),
        borderRadius:BorderRadius.circular(16),
        boxShadow:const [BoxShadow(blurRadius:8,offset:Offset(0,2),color:Color(0x0D000000))],
      ),
      child:Column(mainAxisSize:MainAxisSize.min,children:[
        CircleAvatar(
          radius:primary?27:23,
          backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,
          child:Text('${m['name']}'[0].toUpperCase(),style:TextStyle(fontSize:primary?20:17,fontWeight:FontWeight.w900)),
        ),
        const SizedBox(height:6),
        Text('${m['name']}',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w900)),
        Text('${m['relationship']}',style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
        Text(m['age']==null?'DOB needed':'Age ${m['age']}',style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
      ]),
    );
  }

  Widget connector({double height=28})=>Container(width:2,height:height,color:const Color(0xFFCCD7E6));

  @override Widget build(BuildContext c){
    if(members.isEmpty)return const Card(child:Padding(padding:EdgeInsets.all(20),child:Text('Add family members to build the tree.')));

    final list=members.map((e)=>Map<String,dynamic>.from(e)).toList();
    Map<String,dynamic>? root;
    for(final m in list){if(m['relationship']=='Self'){root=m;break;}}
    if(root==null){
      final admins=list.where((m)=>m['is_admin']==true).toList();
      if(admins.isNotEmpty)root=admins.first;
    }
    root ??= list.first;

    final rootKey='${root['member_key']}';
    final parents=list.where((m)=>['Father','Mother','Father-in-law','Mother-in-law'].contains(m['relationship'])).toList();
    final spouses=list.where((m)=>m['relationship']=='Spouse' || m['spouse_member_key']==rootKey).toList();
    final children=list.where((m)=>['Son','Daughter'].contains(m['relationship']) &&
      ('${m['parent_member_key']}'==rootKey || '${m['parent_member_key']}'.isEmpty)).toList();
    final others=list.where((m)=>m['member_key']!=rootKey && !parents.contains(m) && !spouses.contains(m) && !children.contains(m)).toList();

    return Card(child:Padding(
      padding:const EdgeInsets.all(18),
      child:SingleChildScrollView(
        scrollDirection:Axis.horizontal,
        child:ConstrainedBox(
          constraints:const BoxConstraints(minWidth:760),
          child:Column(mainAxisSize:MainAxisSize.min,children:[
            if(parents.isNotEmpty)...[
              Wrap(alignment:WrapAlignment.center,spacing:12,runSpacing:10,children:parents.map((m)=>node(m)).toList()),
              connector(),
            ],
            Row(mainAxisAlignment:MainAxisAlignment.center,mainAxisSize:MainAxisSize.min,children:[
              node(root,primary:true),
              if(spouses.isNotEmpty)...[
                Container(width:36,height:2,color:const Color(0xFFCCD7E6)),
                ...spouses.map((m)=>Padding(padding:const EdgeInsets.only(right:10),child:node(m,primary:true))),
              ],
            ]),
            if(children.isNotEmpty)...[
              connector(),
              Container(height:2,width:(children.length*175).clamp(120,700).toDouble(),color:const Color(0xFFCCD7E6)),
              const SizedBox(height:8),
              Wrap(alignment:WrapAlignment.center,spacing:14,runSpacing:12,children:children.map((m)=>node(m)).toList()),
            ],
            if(others.isNotEmpty)...[
              const SizedBox(height:20),
              const Text('Extended family',style:TextStyle(fontSize:12,fontWeight:FontWeight.w800,color:Color(0xFF687386))),
              const SizedBox(height:8),
              Wrap(alignment:WrapAlignment.center,spacing:12,runSpacing:10,children:others.map((m)=>node(m)).toList()),
            ],
          ]),
        ),
      ),
    ));
  }
}

class EditProfilePage extends StatefulWidget{
  final Map<String,dynamic> initial;
  const EditProfilePage({super.key,required this.initial});
  @override State<EditProfilePage> createState()=>_EditProfilePageState();
}
class _EditProfilePageState extends State<EditProfilePage>{
  late TextEditingController name,detail,insurer,cover,photo;
  DateTime? dob,renewal;String gender='',relationship='Family Member',occupation='',health='Not specified';bool saving=false;
  @override void initState(){super.initState();final x=widget.initial;
    name=TextEditingController(text:'${x['name']??''}');detail=TextEditingController(text:'${x['occupation_detail']??''}');
    insurer=TextEditingController(text:'${x['health_insurer']??''}');cover=TextEditingController(text:'${x['health_cover_amount']??0}');
    photo=TextEditingController(text:'${x['photo_path']??''}');
    gender='${x['gender']??''}';relationship='${x['relationship']??'Family Member'}';occupation='${x['occupation_type']??''}';health='${x['health_insurance_status']??'Not specified'}';
    if(x['dob']!=null)dob=DateTime.tryParse('${x['dob']}');if(x['health_renewal_date']!=null)renewal=DateTime.tryParse('${x['health_renewal_date']}');
  }
  Future<void> save()async{
    setState(()=>saving=true);
    try{
      await Api.put('/profile',{
        'name':name.text.trim(),'gender':gender,'dob':dob==null?null:DateFormat('yyyy-MM-dd').format(dob!),
        'relationship':relationship,'occupation_type':occupation,'occupation_detail':detail.text.trim(),
        'health_insurance_status':health,'health_insurer':insurer.text.trim(),
        'health_cover_amount':double.tryParse(cover.text.replaceAll(',',''))??0,
        'health_renewal_date':renewal==null?null:DateFormat('yyyy-MM-dd').format(renewal!),
        'photo_path':photo.text.trim(),'parent_user_id':null,'spouse_user_id':null
      });
      if(mounted)Navigator.pop(context);
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Edit Profile',style:TextStyle(fontWeight:FontWeight.w800))),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),child:ListView(padding:const EdgeInsets.all(18),children:[
      TextField(controller:name,decoration:InputDecoration(labelText:'Full name')),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:gender.isEmpty?null:gender,decoration:InputDecoration(labelText:'Gender'),items:['Male','Female','Other','Prefer not to say'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>gender=v??'')),
      const SizedBox(height:12),ListTile(contentPadding:EdgeInsets.zero,title:const Text('Date of birth'),subtitle:Text(dob==null?'Select DOB':DateFormat('dd MMM yyyy').format(dob!)),trailing:const Icon(Icons.calendar_month_rounded),onTap:()async{final d=await showDatePicker(context:c,initialDate:dob??DateTime(1990),firstDate:DateTime(1920),lastDate:DateTime.now());if(d!=null)setState(()=>dob=d);}),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:relationship,decoration:InputDecoration(labelText:'Relationship in family'),items:['Family Member','Self','Spouse','Son','Daughter','Father','Mother','Father-in-law','Mother-in-law','Brother','Sister','Grandparent','Grandchild','Other'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>relationship=v??'Family Member')),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:occupation.isEmpty?null:occupation,decoration:InputDecoration(labelText:'Occupation'),items:['Salaried','Business','Professional','Student','Homemaker','Retired','Other'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>occupation=v??'')),
      const SizedBox(height:12),TextField(controller:detail,decoration:InputDecoration(labelText:'Employer / business / occupation detail (optional)')),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:health,decoration:InputDecoration(labelText:'Health insurance coverage'),items:['Covered','Not covered','Not specified'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>health=v??'Not specified')),
      if(health=='Covered')...[
        const SizedBox(height:12),TextField(controller:insurer,decoration:InputDecoration(labelText:'Health insurer')),
        const SizedBox(height:12),TextField(controller:cover,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Health cover amount',prefixText:'${CurrencyState.symbol}  ')),
        const SizedBox(height:12),ListTile(contentPadding:EdgeInsets.zero,title:const Text('Insurance renewal date'),subtitle:Text(renewal==null?'Select renewal date':DateFormat('dd MMM yyyy').format(renewal!)),trailing:const Icon(Icons.event_repeat_rounded),onTap:()async{final d=await showDatePicker(context:c,initialDate:renewal??DateTime.now(),firstDate:DateTime.now().subtract(const Duration(days:365)),lastDate:DateTime(DateTime.now().year+10));if(d!=null)setState(()=>renewal=d);}),
      ],
      const SizedBox(height:12),TextField(controller:photo,decoration:InputDecoration(labelText:'Profile photo path / URL',helperText:'Temporary web-stage field; native photo picker comes in mobile build')),
      const SizedBox(height:20),SizedBox(height:52,child:FilledButton(onPressed:saving?null:save,child:Text(saving?'Saving...':'Save Profile'))),
    ]))),
  );
}

class FinancialCalendarSummaryCard extends StatefulWidget {
  final VoidCallback onOpen;
  const FinancialCalendarSummaryCard({super.key,required this.onOpen});
  @override State<FinancialCalendarSummaryCard> createState()=>_FinancialCalendarSummaryCardState();
}
class _FinancialCalendarSummaryCardState extends State<FinancialCalendarSummaryCard>{
  Map<String,dynamic>? d;
  @override void initState(){super.initState();Api.get('/financial-calendar').then((x){if(mounted)setState(()=>d=Map<String,dynamic>.from(x));});}
  @override Widget build(BuildContext c){
    if(d==null)return const Card(child:Padding(padding:EdgeInsets.all(18),child:LinearProgressIndicator()));
    final upcoming=(d!['upcoming'] as List);
    final total=((d!['total_upcoming'] as num?)??0).toDouble();
    return Card(child:InkWell(
      onTap:widget.onOpen,
      borderRadius:BorderRadius.circular(16),
      child:Padding(
        padding:const EdgeInsets.all(12),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            Expanded(child:_MiniMoney('Upcoming total',total,Icons.event_note_rounded)),
            Expanded(child:_MiniMoney('Items',upcoming.length.toDouble(),Icons.notifications_active_outlined)),
          ]),
          const SizedBox(height:10),
          if(upcoming.isNotEmpty)...upcoming.take(3).map((x)=>Padding(
            padding:const EdgeInsets.symmetric(vertical:3),
            child:Row(children:[
              Expanded(child:Text('${x['title']} • ${x['due_date']}',overflow:TextOverflow.ellipsis)),
              Text('${CurrencyState.symbol}${((x['amount'] as num?)??0).toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w800)),
            ]),
          )),
          const SizedBox(height:8),
          const Row(children:[
            Expanded(child:Text('View credit cards, loans and bill calendar',style:TextStyle(color:Color(0xFF687386)))),
            Icon(Icons.chevron_right_rounded),
          ]),
        ]),
      ),
    ));
  }
}

class FinancialHubPage extends StatefulWidget{
  const FinancialHubPage({super.key});
  @override State<FinancialHubPage> createState()=>_FinancialHubPageState();
}
class _FinancialHubPageState extends State<FinancialHubPage>{
  List cards=[],loans=[],bills=[],calendarItems=[];
  Map<String,dynamic>? me;
  bool loading=true;

  Future<void> load()async{
    try{
      final v=await Future.wait([
        Api.get('/credit-cards'),
        Api.get('/loans'),
        Api.get('/financial-bills'),
        Api.get('/financial-calendar'),
        Api.get('/me')
      ]);
      if(mounted)setState((){
        cards=v[0];loans=v[1];bills=v[2];
        calendarItems=(v[3]['upcoming'] as List);
        me=Map<String,dynamic>.from(v[4]);loading=false;
      });
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }
  @override void initState(){super.initState();load();}

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Cards, Loans & Bills',style:TextStyle(fontWeight:FontWeight.w800))),
    bottomNavigationBar:const AppBottomNav(selectedIndex:4),
    floatingActionButton:FloatingActionButton.extended(
      backgroundColor:nexusBlue,foregroundColor:Colors.white,
      icon:const Icon(Icons.add),
      label:const Text('Add'),
      onPressed:()=>showModalBottomSheet(
        context:c,showDragHandle:true,
        builder:(x)=>SafeArea(child:Wrap(children:[
          ListTile(leading:const Icon(Icons.credit_card_rounded),title:const Text('Credit card'),onTap:(){Navigator.pop(x);Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddCreditCardPage())).then((_)=>load());}),
          ListTile(leading:const Icon(Icons.account_balance_rounded),title:const Text('Loan / EMI'),onTap:(){Navigator.pop(x);Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddLoanPage())).then((_)=>load());}),
          ListTile(leading:const Icon(Icons.event_note_rounded),title:const Text('Bill / annual commitment'),onTap:(){Navigator.pop(x);Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddFinancialBillPage())).then((_)=>load());}),
        ])),
      ),
    ),
    body:loading?const Center(child:CircularProgressIndicator()):Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:1100),
      child:ListView(padding:const EdgeInsets.fromLTRB(18,10,18,110),children:[
        const Text('Financial obligations',style:TextStyle(fontSize:26,fontWeight:FontWeight.w900,color:ink)),
        const SizedBox(height:4),
        const Text('Cards, EMIs and scheduled bills in one place',style:TextStyle(color:Color(0xFF687386))),
        const SizedBox(height:22),

        const SectionTitle('Upcoming calendar'),
        const SizedBox(height:8),
        if(calendarItems.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No upcoming obligations.'))),
        ...calendarItems.take(12).map((x)=>Card(child:ListTile(
          leading:CircleAvatar(backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,child:Icon(_calendarKindIcon(x['kind']))),
          title:Text(x['title'],style:const TextStyle(fontWeight:FontWeight.w800)),
          subtitle:Text('${x['kind']} • ${x['member']} • due ${x['due_date']} • ${x['status']}'),
          trailing:Text('${CurrencyState.symbol}${((x['amount'] as num?)??0).toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w900)),
        ))),

        const SizedBox(height:22),
        const SectionTitle('Credit cards'),
        const SizedBox(height:8),
        if(cards.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No credit cards added yet.'))),
        ...cards.map((r)=>Card(child:Padding(
          padding:const EdgeInsets.all(14),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const CircleAvatar(
                backgroundColor:Color(0xFFEAF2FF),
                foregroundColor:nexusBlue,
                child:Icon(Icons.credit_card_rounded)),
              const SizedBox(width:10),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('${r['card_name']}',
                  maxLines:1,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
                Text(
                  '${r['bank_name']} ${r['last4'].toString().isEmpty?'':'•••• ${r['last4']}'} • ${r['member']}',
                  maxLines:2,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
              ])),
              const SizedBox(width:8),
              Text(CurrencyState.money(r['current_outstanding']),
                style:const TextStyle(fontSize:15,fontWeight:FontWeight.w900)),
            ]),
            const SizedBox(height:10),
            LinearProgressIndicator(
              value:(((r['utilization_pct'] as num?)??0).toDouble()/100).clamp(0.0,1.0),
              minHeight:7,backgroundColor:const Color(0xFFE8EDF5),
              borderRadius:BorderRadius.circular(8)),
            const SizedBox(height:8),
            Wrap(spacing:8,runSpacing:6,children:[
              _FinancePill('Limit',CurrencyState.money(r['credit_limit'])),
              _FinancePill('Available',CurrencyState.money(r['available_limit'])),
              _FinancePill('Used','${(r['utilization_pct'] as num).toStringAsFixed(1)}%'),
              _FinancePill('Minimum',CurrencyState.money(r['minimum_due'])),
              _FinancePill('Statement',CurrencyState.money(r['statement_due'])),
              _FinancePill('Due','Day ${r['due_day']}'),
            ]),
            const SizedBox(height:9),
            Row(children:[
              Expanded(child:Text(
                'Plan: ${r['payment_plan']=='minimum'?'Minimum':(r['payment_plan']=='custom'?'Custom':'Full statement')}',
                style:const TextStyle(fontSize:11,color:Color(0xFF687386)))),
              Text('Commit ${CurrencyState.money(r['planned_payment'])}',
                style:const TextStyle(fontSize:11.5,fontWeight:FontWeight.w900,color:nexusBlue)),
            ]),
            if(me!=null&&r['member_id']==me!['id'])...[
              const SizedBox(height:6),
              Row(mainAxisAlignment:MainAxisAlignment.end,children:[
                IconButton(
                  icon:const Icon(Icons.edit_outlined),tooltip:'Edit card',
                  onPressed:()=>Navigator.push(c,MaterialPageRoute(
                    builder:(_)=>AddCreditCardPage(initial:Map<String,dynamic>.from(r)))).then((_)=>load())),
                IconButton(
                  icon:const Icon(Icons.delete_outline),tooltip:'Delete card',
                  onPressed:()async{await Api.delete('/credit-cards/${r['id']}');load();}),
              ]),
            ],
          ]),
        ))),

        const SizedBox(height:22),
        const SectionTitle('Loans & EMIs'),
        const SizedBox(height:8),
        if(loans.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No loans added yet.'))),
        ...loans.map((r)=>Card(child:Padding(
          padding:const EdgeInsets.all(14),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const CircleAvatar(
                backgroundColor:Color(0xFFEAF2FF),foregroundColor:nexusBlue,
                child:Icon(Icons.account_balance_rounded)),
              const SizedBox(width:10),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('${r['loan_name']}',
                  maxLines:2,overflow:TextOverflow.ellipsis,
                  style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
                Text('${r['lender']} • ${r['loan_type']}',
                  style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
              ])),
              const SizedBox(width:8),
              Text(CurrencyState.money(r['outstanding_principal']),
                style:const TextStyle(fontSize:14,fontWeight:FontWeight.w900)),
            ]),
            const SizedBox(height:10),
            Wrap(spacing:8,runSpacing:6,children:[
              _FinancePill('EMI',CurrencyState.money(r['emi_amount'])),
              _FinancePill('Rate','${(r['interest_rate'] as num).toStringAsFixed(2)}%'),
              _FinancePill('Remaining','${r['remaining_months']} mo'),
              _FinancePill('EMI day','${r['emi_day']}'),
            ]),
            if(me!=null&&r['member_id']==me!['id'])...[
              const SizedBox(height:6),
              Row(mainAxisAlignment:MainAxisAlignment.end,children:[
                IconButton(
                  icon:const Icon(Icons.edit_outlined),tooltip:'Edit loan',
                  onPressed:()=>Navigator.push(c,MaterialPageRoute(
                    builder:(_)=>AddLoanPage(initial:Map<String,dynamic>.from(r)))).then((_)=>load())),
                IconButton(
                  icon:const Icon(Icons.delete_outline),tooltip:'Delete loan',
                  onPressed:()async{await Api.delete('/loans/${r['id']}');load();}),
              ]),
            ],
          ]),
        ))),

        const SizedBox(height:22),
        const SectionTitle('Bills & periodic commitments'),
        const SizedBox(height:8),
        if(bills.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No bills added yet.'))),
        ...bills.map((r)=>Card(child:ListTile(
          leading:CircleAvatar(
            backgroundColor:r['status']=='paid'?const Color(0xFFE8F5E9):const Color(0xFFEAF2FF),
            foregroundColor:r['status']=='paid'?Colors.green:nexusBlue,
            child:Icon(r['status']=='paid'?Icons.check_rounded:Icons.event_note_rounded),
          ),
          title:Text(r['title'],style:const TextStyle(fontWeight:FontWeight.w900)),
          subtitle:Text('${r['bill_type']} • ${r['frequency']} • due ${_prettyDate(r['due_date'])} • ${r['payment_mode']}\n${r['member']} • ${r['status']}'),
          isThreeLine:true,
          trailing:Wrap(crossAxisAlignment:WrapCrossAlignment.center,children:[
            Text('${CurrencyState.symbol}${(r['amount'] as num).toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w900)),
            if(me!=null&&r['member_id']==me!['id']&&r['status']!='paid')
              FilledButton(onPressed:()async{await Api.post('/financial-bills/${r['id']}/mark-paid',{});load();},child:const Text('Paid')),
            if(me!=null&&r['member_id']==me!['id'])
              IconButton(icon:const Icon(Icons.edit_outlined),tooltip:'Edit bill',onPressed:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>AddFinancialBillPage(initial:Map<String,dynamic>.from(r)))).then((_)=>load())),
            if(me!=null&&r['member_id']==me!['id'])
              IconButton(icon:const Icon(Icons.delete_outline),onPressed:()async{await Api.delete('/financial-bills/${r['id']}');load();}),
          ]),
        ))),
      ]),
    )),
  );
}

class _FinancePill extends StatelessWidget{
  final String label,value;
  const _FinancePill(this.label,this.value);
  @override Widget build(BuildContext c)=>Container(
    padding:const EdgeInsets.symmetric(horizontal:9,vertical:6),
    decoration:BoxDecoration(
      color:const Color(0xFFF6F8FC),
      borderRadius:BorderRadius.circular(10),
      border:Border.all(color:const Color(0xFFE4E9F1))),
    child:RichText(text:TextSpan(
      style:const TextStyle(fontSize:10.5,color:Color(0xFF687386)),
      children:[
        TextSpan(text:'$label  '),
        TextSpan(text:value,style:const TextStyle(
          color:ink,fontWeight:FontWeight.w900)),
      ])));
}

class AddCreditCardPage extends StatefulWidget{
  final Map<String,dynamic>? initial;
  const AddCreditCardPage({super.key,this.initial});
  @override State<AddCreditCardPage> createState()=>_AddCreditCardPageState();
}
class _AddCreditCardPageState extends State<AddCreditCardPage>{
  final name=TextEditingController(),bank=TextEditingController(),last4=TextEditingController(),limit=TextEditingController(),outstanding=TextEditingController(),minimum=TextEditingController(),statement=TextEditingController(),customPlan=TextEditingController();
  int billingDay=1,dueDay=20;String paymentPlan='full';bool saving=false;
  @override void initState(){super.initState();final x=widget.initial;if(x!=null){
    name.text='${x['card_name']??''}';bank.text='${x['bank_name']??''}';last4.text='${x['last4']??''}';
    limit.text='${x['credit_limit']??0}';outstanding.text='${x['current_outstanding']??0}';minimum.text='${x['minimum_due']??0}';
    statement.text='${x['statement_due']??0}';customPlan.text='${x['custom_planned_payment']??0}';
    paymentPlan='${x['payment_plan']??'full'}';
    billingDay=(x['billing_day'] as num?)?.toInt()??1;dueDay=(x['due_day'] as num?)?.toInt()??20;
  }}
  Future<void> save()async{
    final l=double.tryParse(limit.text.replaceAll(',',''))??0;
    final o=double.tryParse(outstanding.text.replaceAll(',',''))??0;
    final m=double.tryParse(minimum.text.replaceAll(',',''))??0;
    final s=double.tryParse(statement.text.replaceAll(',',''))??0;
    final cp=double.tryParse(customPlan.text.replaceAll(',',''))??0;
    if(name.text.trim().isEmpty)return;
    setState(()=>saving=true);
    try{
      final body={
        'card_name':name.text.trim(),'bank_name':bank.text.trim(),'last4':last4.text.trim(),
        'credit_limit':l,'current_outstanding':o,'billing_day':billingDay,'due_day':dueDay,
        'minimum_due':m,'statement_due':s,'payment_plan':paymentPlan,
        'custom_planned_payment':paymentPlan=='custom'?cp:0,'visibility':'family'
      };
      if(widget.initial==null)await Api.post('/credit-cards',body);
      else await Api.put('/credit-cards/${widget.initial!['id']}',body);
      if(mounted)Navigator.pop(context);
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:Text(widget.initial==null?'Add Credit Card':'Edit Credit Card',style:const TextStyle(fontWeight:FontWeight.w800))),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),child:ListView(padding:const EdgeInsets.all(18),children:[
      TextField(controller:name,decoration:InputDecoration(labelText:'Card name',hintText:'HDFC Regalia, Amazon ICICI...')),
      const SizedBox(height:12),TextField(controller:bank,decoration:InputDecoration(labelText:'Bank / issuer')),
      const SizedBox(height:12),TextField(controller:last4,maxLength:4,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'Last 4 digits (optional)')),
      const SizedBox(height:12),TextField(controller:limit,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Credit limit',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),TextField(controller:outstanding,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Current outstanding',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),TextField(controller:minimum,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Minimum due',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),TextField(controller:statement,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Current statement amount due',prefixText:'${CurrencyState.symbol}  ',helperText:'This is the bill amount due this cycle; total outstanding remains a liability only.')),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(
        initialValue:paymentPlan,
        decoration:InputDecoration(labelText:'Planned payment this cycle'),
        items:const [
          DropdownMenuItem(value:'full',child:Text('Pay full statement amount')),
          DropdownMenuItem(value:'minimum',child:Text('Pay minimum amount due')),
          DropdownMenuItem(value:'custom',child:Text('Pay another amount')),
        ],
        onChanged:(v)=>setState(()=>paymentPlan=v??'full'),
      ),
      if(paymentPlan=='custom')...[
        const SizedBox(height:12),
        TextField(controller:customPlan,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Planned payment amount',prefixText:'${CurrencyState.symbol}  ')),
      ],
      const SizedBox(height:12),DropdownButtonFormField<int>(value:billingDay,decoration:InputDecoration(labelText:'Billing day'),items:List.generate(31,(i)=>DropdownMenuItem(value:i+1,child:Text('Day ${i+1}'))),onChanged:(v)=>setState(()=>billingDay=v??1)),
      const SizedBox(height:12),DropdownButtonFormField<int>(value:dueDay,decoration:InputDecoration(labelText:'Due day'),items:List.generate(31,(i)=>DropdownMenuItem(value:i+1,child:Text('Day ${i+1}'))),onChanged:(v)=>setState(()=>dueDay=v??20)),
      const SizedBox(height:18),SizedBox(height:52,child:FilledButton(onPressed:saving?null:save,child:Text(saving?'Saving...':'Save Card'))),
    ]))),
  );
}

class AddLoanPage extends StatefulWidget{
  final Map<String,dynamic>? initial;
  const AddLoanPage({super.key,this.initial});
  @override State<AddLoanPage> createState()=>_AddLoanPageState();
}
class _AddLoanPageState extends State<AddLoanPage>{
  final name=TextEditingController(),lender=TextEditingController(),outstanding=TextEditingController(),emi=TextEditingController(),rate=TextEditingController(),months=TextEditingController();
  String type='Home Loan';int emiDay=1;bool saving=false;
  @override void initState(){super.initState();final x=widget.initial;if(x!=null){
    name.text='${x['loan_name']??''}';lender.text='${x['lender']??''}';type='${x['loan_type']??'Home Loan'}';
    outstanding.text='${x['outstanding_principal']??0}';emi.text='${x['emi_amount']??0}';rate.text='${x['interest_rate']??0}';
    months.text='${x['remaining_months']??0}';emiDay=(x['emi_day'] as num?)?.toInt()??1;
  }}
  Future<void> save()async{
    if(name.text.trim().isEmpty)return;
    setState(()=>saving=true);
    try{
      final body={
        'loan_name':name.text.trim(),'lender':lender.text.trim(),'loan_type':type,
        'outstanding_principal':double.tryParse(outstanding.text.replaceAll(',',''))??0,
        'emi_amount':double.tryParse(emi.text.replaceAll(',',''))??0,
        'interest_rate':double.tryParse(rate.text)??0,
        'remaining_months':int.tryParse(months.text)??0,'emi_day':emiDay,'visibility':'family'
      };
      if(widget.initial==null)await Api.post('/loans',body);
      else await Api.put('/loans/${widget.initial!['id']}',body);
      if(mounted)Navigator.pop(context);
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:Text(widget.initial==null?'Add Loan':'Edit Loan',style:const TextStyle(fontWeight:FontWeight.w800))),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),child:ListView(padding:const EdgeInsets.all(18),children:[
      TextField(controller:name,decoration:InputDecoration(labelText:'Loan name')),
      const SizedBox(height:12),TextField(controller:lender,decoration:InputDecoration(labelText:'Lender / bank')),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:type,decoration:InputDecoration(labelText:'Loan type'),items:['Home Loan','Car Loan','Personal Loan','Education Loan','Business Loan','Other'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>type=v??'Home Loan')),
      const SizedBox(height:12),TextField(controller:outstanding,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Outstanding principal',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),TextField(controller:emi,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Monthly EMI',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),TextField(controller:rate,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Interest rate %')),
      const SizedBox(height:12),TextField(controller:months,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'Remaining months')),
      const SizedBox(height:12),DropdownButtonFormField<int>(value:emiDay,decoration:InputDecoration(labelText:'EMI debit day'),items:List.generate(31,(i)=>DropdownMenuItem(value:i+1,child:Text('Day ${i+1}'))),onChanged:(v)=>setState(()=>emiDay=v??1)),
      const SizedBox(height:18),SizedBox(height:52,child:FilledButton(onPressed:saving?null:save,child:Text(saving?'Saving...':'Save Loan'))),
    ]))),
  );
}

class AddFinancialBillPage extends StatefulWidget{
  final Map<String,dynamic>? initial;
  const AddFinancialBillPage({super.key,this.initial});
  @override State<AddFinancialBillPage> createState()=>_AddFinancialBillPageState();
}
class _AddFinancialBillPageState extends State<AddFinancialBillPage>{
  final title=TextEditingController(),amount=TextEditingController();
  DateTime due=DateTime.now();String type='Insurance',frequency='annual',payment='Bank Debit';bool saving=false;
  @override void initState(){super.initState();final x=widget.initial;if(x!=null){
    title.text='${x['title']??''}';amount.text='${x['amount']??0}';type='${x['bill_type']??'Insurance'}';
    frequency='${x['frequency']??'annual'}';payment='${x['payment_mode']??'Bank Debit'}';
    due=DateTime.tryParse('${x['due_date']}')??DateTime.now();
  }}
  Future<void> save()async{
    final a=double.tryParse(amount.text.replaceAll(',',''))??0;
    if(title.text.trim().isEmpty||a<=0)return;
    setState(()=>saving=true);
    try{
      final body={
        'title':title.text.trim(),'bill_type':type,'amount':a,
        'due_date':DateFormat('yyyy-MM-dd').format(due),'frequency':frequency,
        'payment_mode':payment,'visibility':'family'
      };
      if(widget.initial==null)await Api.post('/financial-bills',body);
      else await Api.put('/financial-bills/${widget.initial!['id']}',body);
      if(mounted)Navigator.pop(context);
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:Text(widget.initial==null?'Add Bill / Commitment':'Edit Bill / Commitment',style:const TextStyle(fontWeight:FontWeight.w800))),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),child:ListView(padding:const EdgeInsets.all(18),children:[
      TextField(controller:title,decoration:InputDecoration(labelText:'Bill / commitment',hintText:'Insurance premium, school fee...')),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:type,decoration:InputDecoration(labelText:'Type'),items:['Insurance','School Fee','Property Tax','Vehicle Insurance','Subscription','Maintenance','Tax','Other'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>type=v??'Insurance')),
      const SizedBox(height:12),TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Amount',prefixText:'${CurrencyState.symbol}  ')),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:frequency,decoration:InputDecoration(labelText:'Frequency'),items:const[
        DropdownMenuItem(value:'one_time',child:Text('One time')),
        DropdownMenuItem(value:'monthly',child:Text('Monthly')),
        DropdownMenuItem(value:'quarterly',child:Text('Quarterly')),
        DropdownMenuItem(value:'half_yearly',child:Text('Half yearly')),
        DropdownMenuItem(value:'annual',child:Text('Annual')),
      ],onChanged:(v)=>setState(()=>frequency=v??'annual')),
      const SizedBox(height:12),ListTile(contentPadding:EdgeInsets.zero,title:const Text('Due date'),subtitle:Text(DateFormat('dd MMM yyyy').format(due)),trailing:const Icon(Icons.calendar_month_rounded),onTap:()async{final d=await showDatePicker(context:c,initialDate:due,firstDate:DateTime.now().subtract(const Duration(days:365)),lastDate:DateTime(DateTime.now().year+10));if(d!=null)setState(()=>due=d);}),
      const SizedBox(height:12),DropdownButtonFormField<String>(value:payment,decoration:InputDecoration(labelText:'Payment mode'),items:['Bank Debit','Credit Card','UPI','Cash'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(v)=>setState(()=>payment=v??'Bank Debit')),
      const SizedBox(height:18),SizedBox(height:52,child:FilledButton(onPressed:saving?null:save,child:Text(saving?'Saving...':'Save Bill'))),
    ]))),
  );
}

IconData _calendarKindIcon(String? kind){
  switch(kind){
    case 'credit_card': return Icons.credit_card_rounded;
    case 'loan': return Icons.account_balance_rounded;
    case 'recurring': return Icons.repeat_rounded;
    default: return Icons.event_note_rounded;
  }
}

class WealthSummaryCard extends StatefulWidget {
  final VoidCallback onOpen;
  const WealthSummaryCard({super.key, required this.onOpen});
  @override State<WealthSummaryCard> createState()=>_WealthSummaryCardState();
}
class _WealthSummaryCardState extends State<WealthSummaryCard>{
  Map<String,dynamic>? d;
  @override void initState(){super.initState();Api.get('/wealth-summary').then((x){if(mounted)setState(()=>d=Map<String,dynamic>.from(x));});}
  @override Widget build(BuildContext c){
    if(d==null)return const Card(child:Padding(padding:EdgeInsets.all(18),child:LinearProgressIndicator()));
    final invested=((d!['invested_amount'] as num?)??0).toDouble();
    final current=((d!['current_value'] as num?)??0).toDouble();
    final gain=((d!['gain_loss'] as num?)??0).toDouble();
    final sip=((d!['monthly_sip_commitment'] as num?)??0).toDouble();
    return Card(child:InkWell(
      onTap:widget.onOpen,
      borderRadius:BorderRadius.circular(16),
      child:Padding(
        padding:const EdgeInsets.all(12),
        child:Column(children:[
          Row(children:[
            Expanded(child:_MiniMoney('Invested',invested,Icons.account_balance_outlined)),
            Expanded(child:_MiniMoney('Current value',current,Icons.trending_up_rounded)),
            Expanded(child:_MiniMoney('Gain / loss',gain,Icons.query_stats_rounded)),
            Expanded(child:_MiniMoney('Monthly SIP',sip,Icons.autorenew_rounded)),
          ]),
          const SizedBox(height:10),
          const Row(children:[
            Expanded(child:Text('Track family investments and recurring SIP commitments',style:TextStyle(color:Color(0xFF687386)))),
            Icon(Icons.chevron_right_rounded),
          ])
        ]),
      ),
    ));
  }
}

class InvestmentsPage extends StatefulWidget {
  const InvestmentsPage({super.key});
  @override State<InvestmentsPage> createState()=>_InvestmentsPageState();
}
class _InvestmentsPageState extends State<InvestmentsPage>{
  Map<String,dynamic>? summary,allocation;
  List rows=[];
  bool loading=true,saving=false;

  final investmentHeads=[
    'Fixed Deposit','Mutual Fund','Gold','PPF / EPF','Bond',
    'Stock','SIP','Crypto','Real Estate','Other'
  ];
  final selected=<String>['Fixed Deposit','Mutual Fund','Gold','Other'];
  final amounts=List.generate(4,(_)=>TextEditingController());

  String money(dynamic x)=>CurrencyState.money(x);

  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final month=DateFormat('yyyy-MM').format(DateTime.now());
      final v=await Future.wait([
        Api.get('/investments'),
        Api.get('/wealth-summary'),
        Api.get('/simple-allocation-summary?month=$month'),
      ]);
      if(!mounted)return;
      final invRows=List<Map<String,dynamic>>.from(
        (((Map<String,dynamic>.from(v[2])['investment_rows'] as List?)??[])
          .map((e)=>Map<String,dynamic>.from(e))));
      setState((){
        rows=v[0];
        summary=Map<String,dynamic>.from(v[1]);
        allocation=Map<String,dynamic>.from(v[2]);

        // Default to the family's most-used asset heads; fall back to FD/MF/Gold/Other.
        final mix=List<Map<String,dynamic>>.from(
          (((summary!['asset_mix'] as List?)??[])
            .map((e)=>Map<String,dynamic>.from(e))));
        final defaults=<String>[];
        for(final x in mix){
          final head='${x['asset_type']}';
          if(investmentHeads.contains(head) && !defaults.contains(head))defaults.add(head);
          if(defaults.length==3)break;
        }
        for(final x in ['Fixed Deposit','Mutual Fund','Gold']){
          if(defaults.length<3 && !defaults.contains(x))defaults.add(x);
        }
        while(defaults.length<3)defaults.add('Other');
        selected[0]=defaults[0];selected[1]=defaults[1];selected[2]=defaults[2];selected[3]='Other';

        for(final c in amounts)c.text='';
        if(invRows.isNotEmpty){
          for(int i=0;i<invRows.length && i<4;i++){
            final head='${invRows[i]['head']}';
            selected[i]=investmentHeads.contains(head)?head:'Other';
            amounts[i].text='${((invRows[i]['amount'] as num?)??0).toStringAsFixed(0)}';
          }
        }else{
          final prior=((allocation!['investment_total'] as num?)??0).toDouble();
          if(prior>0){
            selected[0]='Other';
            amounts[0].text=prior.toStringAsFixed(0);
          }
        }
        loading=false;
      });
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }
  @override void initState(){super.initState();load();}

  double amountAt(int i)=>double.tryParse(amounts[i].text.replaceAll(',','').trim())??0;
  double get total=>List.generate(4,(i)=>amountAt(i)).fold(0,(a,b)=>a+b);

  Future<void> saveAllocation()async{
    if(allocation==null)return;
    final available=((allocation!['available_for_investments'] as num?)??0).toDouble();
    if(total>available+0.01){
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Investment allocation exceeds available fund by ${CurrencyState.symbol}${(total-available).toStringAsFixed(0)}')));
      return;
    }
    final used=<String>{};
    final payload=<Map<String,dynamic>>[];
    for(int i=0;i<4;i++){
      final amount=amountAt(i);
      if(amount<=0)continue;
      if(used.contains(selected[i])){
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text('${selected[i]} is selected twice. Use one line per investment head.')));
        return;
      }
      used.add(selected[i]);
      payload.add({'head':selected[i],'amount':amount});
    }

    setState(()=>saving=true);
    try{
      final month=DateFormat('yyyy-MM').format(DateTime.now());
      final r=await Api.post('/simple-investment-allocation',{
        'month':month,'rows':payload
      });
      await load();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text(
          'Investments saved • ${CurrencyState.symbol}${((r['unallocated'] as num?)??0).toStringAsFixed(0)} remains unallocated')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>saving=false);
    }
  }

  @override Widget build(BuildContext c){
    final available=((allocation?['available_for_investments'] as num?)??0).toDouble();
    final balance=max(available-total,0.0);
    return Scaffold(
      appBar:AppBar(
        title:const Text('Investments',style:TextStyle(fontWeight:FontWeight.w900)),
        actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh_rounded))]),
      bottomNavigationBar:const AppBottomNav(selectedIndex:4),
      body:loading?const Center(child:CircularProgressIndicator()):
      Center(child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:900),
        child:ListView(padding:const EdgeInsets.fromLTRB(18,10,18,100),children:[
          const Text('Allocate investment surplus',
            style:TextStyle(fontSize:24,fontWeight:FontWeight.w900,color:ink)),
          const SizedBox(height:3),
          const Text(
            'Split this month’s investment fund in one step. Detailed folio/broker information is not required for monthly allocation.',
            style:TextStyle(color:Color(0xFF687386))),
          const SizedBox(height:12),

          Card(child:Padding(
            padding:const EdgeInsets.all(14),
            child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Row(children:[
                Expanded(child:_MiniMoney(
                  'Available to invest',available,Icons.account_balance_wallet_outlined)),
                const SizedBox(width:8),
                Expanded(child:_MiniMoney(
                  'Allocated now',total,Icons.show_chart_rounded)),
                const SizedBox(width:8),
                Expanded(child:_MiniMoney(
                  'Balance',balance,Icons.savings_outlined)),
              ]),
              const SizedBox(height:12),
              const Divider(),
              const SizedBox(height:4),
              ...List.generate(4,(i)=>Padding(
                padding:const EdgeInsets.only(bottom:8),
                child:Row(children:[
                  Expanded(flex:3,child:DropdownButtonFormField<String>(
                    initialValue:selected[i],
                    isExpanded:true,
                    decoration:InputDecoration(
                      isDense:true,labelText:'Investment ${i+1}'),
                    items:investmentHeads.map((x)=>DropdownMenuItem(
                      value:x,child:Text(x))).toList(),
                    onChanged:(v)=>setState(()=>selected[i]=v??'Other'))),
                  const SizedBox(width:10),
                  Expanded(flex:2,child:TextField(
                    controller:amounts[i],
                    keyboardType:const TextInputType.numberWithOptions(decimal:true),
                    onChanged:(_)=>setState((){}),
                    decoration:InputDecoration(
                      isDense:true,labelText:'Amount',prefixText:'${CurrencyState.symbol}  '))),
                ]),
              )),
              const Divider(),
              Row(children:[
                Expanded(child:Text(
                  'Total ${CurrencyState.symbol}${total.toStringAsFixed(0)}  •  Balance ${CurrencyState.symbol}${balance.toStringAsFixed(0)}',
                  style:const TextStyle(fontWeight:FontWeight.w900))),
                FilledButton.icon(
                  onPressed:saving?null:saveAllocation,
                  icon:const Icon(Icons.check_rounded),
                  label:Text(saving?'Saving...':'Save investments')),
              ]),
            ]),
          )),

          const SizedBox(height:12),
          Card(child:ExpansionTile(
            leading:const Icon(Icons.analytics_outlined,color:nexusBlue),
            title:const Text('Current portfolio',
              style:TextStyle(fontWeight:FontWeight.w900)),
            subtitle:Text(
              '${money(summary!['current_value'])} current value • '
              '${money(summary!['gain_loss'])} gain/loss'),
            childrenPadding:const EdgeInsets.fromLTRB(12,0,12,12),
            children:[
              Row(children:[
                Expanded(child:_MiniMoney(
                  'Invested',((summary!['invested_amount'] as num?)??0).toDouble(),
                  Icons.account_balance_outlined)),
                const SizedBox(width:8),
                Expanded(child:_MiniMoney(
                  'Current',((summary!['current_value'] as num?)??0).toDouble(),
                  Icons.show_chart_rounded)),
                const SizedBox(width:8),
                Expanded(child:_MiniMoney(
                  'Monthly SIP',((summary!['monthly_sip_commitment'] as num?)??0).toDouble(),
                  Icons.autorenew_rounded)),
              ]),
              const SizedBox(height:8),
              if(((summary!['asset_mix'] as List?)??[]).isNotEmpty)
                Align(alignment:Alignment.centerLeft,child:Wrap(
                  spacing:6,runSpacing:6,
                  children:List<Map<String,dynamic>>.from(
                    ((summary!['asset_mix'] as List).map((e)=>Map<String,dynamic>.from(e)))
                  ).map((x)=>Chip(
                    visualDensity:VisualDensity.compact,
                    label:Text('${x['asset_type']} ${money(x['current_value'])}'))).toList())),
            ],
          )),
        ]),
      )),
    );
  }
}

class AddInvestmentPage extends StatefulWidget {
  final Map<String,dynamic>? initial;
  const AddInvestmentPage({super.key,this.initial});
  @override State<AddInvestmentPage> createState()=>_AddInvestmentPageState();
}
class _AddInvestmentPageState extends State<AddInvestmentPage>{
  final name=TextEditingController(),invested=TextEditingController(),current=TextEditingController(),
    monthly=TextEditingController(),ref=TextEditingController(),institution=TextEditingController(),
    units=TextEditingController(),note=TextEditingController();
  String asset='Mutual Fund',contribution='lumpsum',visibility='family',risk='medium';
  DateTime? investmentDate,maturityDate;
  bool saving=false;
  final types=['Mutual Fund','SIP','Stock','Crypto','Fixed Deposit','Gold','PPF / EPF','Bond','Real Estate','Other'];

  @override void initState(){
    super.initState();
    final x=widget.initial;
    if(x!=null){
      name.text='${x['name']??''}';invested.text='${x['invested_amount']??0}';
      current.text='${x['current_value']??0}';monthly.text='${x['monthly_contribution']??0}';
      ref.text='${x['account_ref']??''}';institution.text='${x['institution']??''}';
      units.text='${x['units']??0}';note.text='${x['note']??''}';
      asset='${x['asset_type']??'Mutual Fund'}';contribution='${x['contribution_type']??'lumpsum'}';
      visibility='${x['visibility']??'family'}';risk='${x['risk_level']??'medium'}';
      investmentDate=x['investment_date']==null?null:DateTime.tryParse('${x['investment_date']}');
      maturityDate=x['maturity_date']==null?null:DateTime.tryParse('${x['maturity_date']}');
    }
  }

  Future<void> save()async{
    final ia=double.tryParse(invested.text.replaceAll(',',''))??0;
    final cv=double.tryParse(current.text.replaceAll(',',''))??ia;
    final mc=double.tryParse(monthly.text.replaceAll(',',''))??0;
    final u=double.tryParse(units.text.replaceAll(',',''))??0;
    if(name.text.trim().isEmpty)return;
    setState(()=>saving=true);
    try{
      final body={
        'asset_type':asset,'name':name.text.trim(),'invested_amount':ia,'current_value':cv,
        'contribution_type':contribution,'monthly_contribution':contribution=='sip'?mc:0,
        'account_ref':ref.text.trim(),'institution':institution.text.trim(),
        'risk_level':risk,
        'investment_date':investmentDate==null?null:DateFormat('yyyy-MM-dd').format(investmentDate!),
        'maturity_date':maturityDate==null?null:DateFormat('yyyy-MM-dd').format(maturityDate!),
        'units':u,'status':'active','source':'manual',
        'note':note.text.trim(),'visibility':visibility
      };
      if(widget.initial==null)await Api.post('/investments',body);
      else await Api.put('/investments/${widget.initial!['id']}',body);
      if(mounted)Navigator.pop(context);
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>saving=false);
    }
  }

  Future<DateTime?> pickDate(DateTime? initial)async=>showDatePicker(
    context:context,
    initialDate:initial??DateTime.now(),
    firstDate:DateTime(1990),
    lastDate:DateTime(DateTime.now().year+40));

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:Text(widget.initial==null?'Add Investment':'Edit Investment',
      style:const TextStyle(fontWeight:FontWeight.w800))),
    body:Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:700),
      child:ListView(padding:const EdgeInsets.all(18),children:[
        DropdownButtonFormField<String>(
          initialValue:asset,decoration:InputDecoration(labelText:'Investment type'),
          items:types.map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),
          onChanged:(v)=>setState(()=>asset=v??'Mutual Fund')),
        const SizedBox(height:12),
        TextField(controller:name,decoration:InputDecoration(labelText:'Scheme / asset name')),
        const SizedBox(height:12),
        TextField(controller:institution,decoration:InputDecoration(labelText:'AMC / bank / broker / institution')),
        const SizedBox(height:12),
        DropdownButtonFormField<String>(
          initialValue:risk,decoration:InputDecoration(labelText:'Risk level'),
          items:const[
            DropdownMenuItem(value:'low',child:Text('Low')),
            DropdownMenuItem(value:'medium',child:Text('Medium')),
            DropdownMenuItem(value:'high',child:Text('High')),
          ],onChanged:(v)=>setState(()=>risk=v??'medium')),
        const SizedBox(height:12),
        Row(children:[
          Expanded(child:TextField(
            controller:invested,keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Amount invested',prefixText:'${CurrencyState.symbol}  '))),
          const SizedBox(width:10),
          Expanded(child:TextField(
            controller:current,keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Current value',prefixText:'${CurrencyState.symbol}  '))),
        ]),
        const SizedBox(height:12),
        TextField(controller:units,keyboardType:const TextInputType.numberWithOptions(decimal:true),
          decoration:InputDecoration(labelText:'Units / quantity (optional)')),
        const SizedBox(height:12),
        DropdownButtonFormField<String>(
          initialValue:contribution,decoration:InputDecoration(labelText:'Contribution style'),
          items:const[
            DropdownMenuItem(value:'lumpsum',child:Text('Lump sum / holding')),
            DropdownMenuItem(value:'sip',child:Text('Recurring SIP / contribution')),
          ],onChanged:(v)=>setState(()=>contribution=v??'lumpsum')),
        if(contribution=='sip')...[
          const SizedBox(height:12),
          TextField(controller:monthly,keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Monthly SIP / contribution',prefixText:'${CurrencyState.symbol}  ')),
        ],
        const SizedBox(height:12),
        Row(children:[
          Expanded(child:ListTile(
            contentPadding:EdgeInsets.zero,
            title:const Text('Investment date'),
            subtitle:Text(investmentDate==null?'Not set':DateFormat('dd MMM yyyy').format(investmentDate!)),
            trailing:const Icon(Icons.calendar_month_outlined),
            onTap:()async{final x=await pickDate(investmentDate);if(x!=null)setState(()=>investmentDate=x);})),
          const SizedBox(width:10),
          Expanded(child:ListTile(
            contentPadding:EdgeInsets.zero,
            title:const Text('Maturity / target exit'),
            subtitle:Text(maturityDate==null?'Not set':DateFormat('dd MMM yyyy').format(maturityDate!)),
            trailing:const Icon(Icons.event_available_outlined),
            onTap:()async{final x=await pickDate(maturityDate);if(x!=null)setState(()=>maturityDate=x);})),
        ]),
        const SizedBox(height:8),
        TextField(controller:ref,decoration:InputDecoration(labelText:'Folio / account / broker reference')),
        const SizedBox(height:12),
        TextField(controller:note,maxLines:2,decoration:InputDecoration(labelText:'Notes')),
        const SizedBox(height:18),
        SizedBox(height:52,child:FilledButton(
          onPressed:saving?null:save,
          child:Text(saving?'Saving...':widget.initial==null?'Save Investment':'Update Investment'))),
      ]),
    )),
  );
}

IconData _assetIcon(String? type){
  final x=(type??'').toLowerCase();
  if(x.contains('mutual')||x.contains('sip'))return Icons.donut_small_rounded;
  if(x.contains('stock'))return Icons.candlestick_chart_rounded;
  if(x.contains('crypto'))return Icons.currency_bitcoin_rounded;
  if(x.contains('gold'))return Icons.workspace_premium_rounded;
  if(x.contains('real estate'))return Icons.home_work_outlined;
  if(x.contains('deposit')||x.contains('bond')||x.contains('ppf')||x.contains('epf'))return Icons.account_balance_rounded;
  return Icons.savings_outlined;
}


enum NexusPlan { free, plus, ai }

class PlanState {
  static NexusPlan current=NexusPlan.free;
  static String get label=>current==NexusPlan.free?'FREE':current==NexusPlan.plus?'PLUS':'AI';
  static bool allows(NexusPlan needed)=>current.index>=needed.index;
  static void fromServer(dynamic value){
    final x='${value??'free'}'.toLowerCase();
    current=x=='ai'?NexusPlan.ai:x=='plus'?NexusPlan.plus:NexusPlan.free;
  }
}

class PlansPage extends StatefulWidget{
  final NexusPlan? highlight;
  const PlansPage({super.key,this.highlight});
  @override State<PlansPage> createState()=>_PlansPageState();
}
class _PlansPageState extends State<PlansPage>{
  bool annual=true;

  Map<String,Map<String,String>> get pricing=>{
    'INR':{
      'plus_month':'₹149','plus_year':'₹999',
      'ai_month':'₹249','ai_year':'₹1,499',
    },
    'USD':{
      'plus_month':'\$2.99','plus_year':'\$19.99',
      'ai_month':'\$4.99','ai_year':'\$29.99',
    },
    'GBP':{
      'plus_month':'£2.49','plus_year':'£16.99',
      'ai_month':'£3.99','ai_year':'£24.99',
    },
    'EUR':{
      'plus_month':'€2.99','plus_year':'€19.99',
      'ai_month':'€4.99','ai_year':'€29.99',
    },
    'AED':{
      'plus_month':'AED 9.99','plus_year':'AED 69.99',
      'ai_month':'AED 17.99','ai_year':'AED 109.99',
    },
  };

  Map<String,String> get market=>pricing[CurrencyState.code]??pricing['USD']!;

  Future<void> subscribe(NexusPlan plan)async{
    final planName=plan==NexusPlan.plus?'Nexus Plus':'Nexus AI';
    final price=annual
      ?market[plan==NexusPlan.plus?'plus_year':'ai_year']
      :market[plan==NexusPlan.plus?'plus_month':'ai_month'];
    await showDialog(context:context,builder:(d)=>AlertDialog(
      title:Text('Subscribe to $planName'),
      content:Text(
        '$price ${annual?'per year':'per month'}\n\n'
        'The Plans page is ready for subscription checkout. '
        'Store/payment-gateway billing will be connected in the commercial billing stage; '
        'this pilot build does not create a charge.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(d),child:const Text('Close')),
      ],
    ));
  }

  Widget feature(String text,{bool included=true})=>Padding(
    padding:const EdgeInsets.symmetric(vertical:4),
    child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Icon(included?Icons.check_circle_rounded:Icons.remove_circle_outline,
        size:17,color:included?Colors.green:const Color(0xFF9AA3B2)),
      const SizedBox(width:7),
      Expanded(child:Text(text,style:TextStyle(
        fontSize:11.5,color:included?ink:const Color(0xFF8791A2)))),
    ]),
  );

  Widget planCard({
    required String name,
    required String price,
    required String period,
    required String subtitle,
    required List<Widget> features,
    required NexusPlan plan,
    bool recommended=false,
  }){
    final current=PlanState.current==plan;
    return Container(
      width:290,
      decoration:BoxDecoration(
        color:Colors.white,
        borderRadius:BorderRadius.circular(20),
        border:Border.all(
          color:(recommended || widget.highlight==plan)?nexusBlue:const Color(0xFFE1E6EE),
          width:(recommended || widget.highlight==plan)?1.8:1)),
      child:Padding(
        padding:const EdgeInsets.all(18),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            Expanded(child:Text(name,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w900))),
            if(current)const Chip(label:Text('CURRENT')),
            if(!current && recommended)const Chip(label:Text('POPULAR')),
          ]),
          const SizedBox(height:4),
          Text(subtitle,style:const TextStyle(fontSize:11,color:Color(0xFF687386),height:1.4)),
          const SizedBox(height:14),
          Text(price,style:const TextStyle(fontSize:27,fontWeight:FontWeight.w900,color:ink)),
          Text(period,style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
          const Divider(height:24),
          ...features,
          const Spacer(),
          const SizedBox(height:14),
          SizedBox(width:double.infinity,child:plan==NexusPlan.free
            ?OutlinedButton(onPressed:null,child:const Text('Always free'))
            :FilledButton(
              onPressed:current?null:()=>subscribe(plan),
              child:Text(current?'Current plan':'Subscribe'))),
        ]),
      ),
    );
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Nexus Plans',style:TextStyle(fontWeight:FontWeight.w900))),
    body:Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:1050),
      child:ListView(padding:const EdgeInsets.fromLTRB(18,12,18,80),children:[
        const Text('Choose how much Nexus does for you',
          textAlign:TextAlign.center,
          style:TextStyle(fontSize:27,fontWeight:FontWeight.w900,color:ink)),
        const SizedBox(height:5),
        Text(
          'Pricing for ${CurrencyState.code}. Free stays free. Change family currency on Home to view another supported market.',
          textAlign:TextAlign.center,
          style:const TextStyle(color:Color(0xFF687386))),
        const SizedBox(height:14),
        Center(child:SegmentedButton<bool>(
          segments:const[
            ButtonSegment(value:false,label:Text('Monthly')),
            ButtonSegment(value:true,label:Text('Annual • save more')),
          ],
          selected:{annual},
          onSelectionChanged:(x)=>setState(()=>annual=x.first))),
        const SizedBox(height:18),
        LayoutBuilder(builder:(c,box){
          final cards=[
            planCard(
              name:'Free',price:'Free',period:'forever',
              subtitle:'Simple household expense tracking.',
              plan:NexusPlan.free,
              features:[
                feature('Manual expense tracking'),
                feature('Expense history and filters'),
                feature('Family overview'),
                feature('Recurring bills and basic commitments'),
                feature('Premium planning tools',included:false),
              ]),
            planCard(
              name:'Plus',
              price:annual?market['plus_year']!:market['plus_month']!,
              period:annual?'per year':'per month',
              subtitle:'Planning and control for the whole family.',
              plan:NexusPlan.plus,recommended:true,
              features:[
                feature('Everything in Free'),
                feature('Budgets and budget control'),
                feature('Family financial goals'),
                feature('Bank statement reconciliation'),
                feature('Investment allocation and portfolio'),
                feature('Expense analysis + PDF reports'),
                feature('Monthly financial analysis'),
              ]),
            planCard(
              name:'AI',
              price:annual?market['ai_year']!:market['ai_month']!,
              period:annual?'per year':'per month',
              subtitle:'Nexus intelligence and proactive financial guidance.',
              plan:NexusPlan.ai,
              features:[
                feature('Everything in Plus'),
                feature('Nexus financial intelligence'),
                feature('AI alerts and recommendations'),
                feature('One-click monthly PDF report'),
                feature('Tax provision guidance'),
                feature('Surplus allocation guidance'),
                feature('Future Nexus AI ecosystem features'),
              ]),
          ];
          if(box.maxWidth<920){
            return Column(children:[
              ...cards.map((x)=>Padding(
                padding:const EdgeInsets.only(bottom:12),
                child:SizedBox(height:510,child:x)))
            ]);
          }
          return SizedBox(height:535,child:Row(
            crossAxisAlignment:CrossAxisAlignment.stretch,
            mainAxisAlignment:MainAxisAlignment.center,
            children:[
              for(int i=0;i<cards.length;i++)...[
                if(i>0)const SizedBox(width:12),
                Expanded(child:cards[i]),
              ]
            ]));
        }),
        const SizedBox(height:16),
        const Text(
          'Prices shown are launch-market prices for the selected family currency. '
          'Taxes, app-store fees and local billing rules can be applied when commercial checkout is connected.',
          textAlign:TextAlign.center,
          style:TextStyle(fontSize:10.5,color:Color(0xFF7B8494))),
      ]),
    )),
  );
}

class PremiumPreviewPage extends StatelessWidget{
  final String title,description;
  final NexusPlan requiredPlan;
  const PremiumPreviewPage({super.key,required this.title,required this.description,required this.requiredPlan});
  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:Text(title,style:const TextStyle(fontWeight:FontWeight.w800))),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:560),child:Padding(
      padding:const EdgeInsets.all(24),
      child:Column(mainAxisSize:MainAxisSize.min,children:[
        Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(
          color:const Color(0xFFEAF2FF),borderRadius:BorderRadius.circular(24)),
          child:Icon(requiredPlan==NexusPlan.ai?Icons.auto_awesome_rounded:Icons.lock_outline_rounded,size:42,color:nexusBlue)),
        const SizedBox(height:18),
        Text(title,textAlign:TextAlign.center,style:const TextStyle(fontSize:24,fontWeight:FontWeight.w900)),
        const SizedBox(height:10),
        Text(description,textAlign:TextAlign.center,style:const TextStyle(fontSize:15,color:Color(0xFF687386),height:1.5)),
        const SizedBox(height:18),
        Chip(label:Text(requiredPlan==NexusPlan.ai?'✨ Nexus AI':'🔒 Nexus Plus')),
        const SizedBox(height:18),
        FilledButton.icon(
          onPressed:()=>Navigator.pushReplacement(
            c,MaterialPageRoute(builder:(_)=>PlansPage(highlight:requiredPlan))),
          icon:const Icon(Icons.workspace_premium_rounded),
          label:const Text('View plans')),
        const SizedBox(height:8),
        TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Not now')),
      ]),
    ))),
  );
}

class IntelligencePage extends StatefulWidget{
  const IntelligencePage({super.key});
  @override State<IntelligencePage> createState()=>_IntelligencePageState();
}
class _IntelligencePageState extends State<IntelligencePage>{
  Map<String,dynamic>? data,me;
  String? error;
  final ScrollController _intelligenceScroll=ScrollController();

  void _intelligenceScrollBy(double delta){
    if(!_intelligenceScroll.hasClients)return;
    final target=(_intelligenceScroll.offset+delta)
      .clamp(0.0,_intelligenceScroll.position.maxScrollExtent).toDouble();
    _intelligenceScroll.animateTo(target,duration:const Duration(milliseconds:160),curve:Curves.easeOut);
  }

  bool _intelligenceKeyHandler(KeyEvent event){
    if(event is! KeyDownEvent)return false;
    if(event.logicalKey==LogicalKeyboardKey.arrowDown){_intelligenceScrollBy(95);return true;}
    if(event.logicalKey==LogicalKeyboardKey.arrowUp){_intelligenceScrollBy(-95);return true;}
    if(event.logicalKey==LogicalKeyboardKey.pageDown){_intelligenceScrollBy(520);return true;}
    if(event.logicalKey==LogicalKeyboardKey.pageUp){_intelligenceScrollBy(-520);return true;}
    if(event.logicalKey==LogicalKeyboardKey.home && _intelligenceScroll.hasClients){
      _intelligenceScroll.animateTo(0,duration:const Duration(milliseconds:180),curve:Curves.easeOut);return true;
    }
    if(event.logicalKey==LogicalKeyboardKey.end && _intelligenceScroll.hasClients){
      _intelligenceScroll.animateTo(_intelligenceScroll.position.maxScrollExtent,duration:const Duration(milliseconds:180),curve:Curves.easeOut);return true;
    }
    return false;
  }

  @override void dispose(){
    HardwareKeyboard.instance.removeHandler(_intelligenceKeyHandler);
    _intelligenceScroll.dispose();
    super.dispose();
  }
  @override void initState(){
    super.initState();
    HardwareKeyboard.instance.addHandler(_intelligenceKeyHandler);
    load();
  }

  Future<void> load()async{
    try{
      final v=await Future.wait([Api.get('/intelligence'),Api.get('/me')]);
      if(mounted)setState((){
        data=Map<String,dynamic>.from(v[0]);
        me=Map<String,dynamic>.from(v[1]);
        error=null;
      });
    }catch(e){
      if(mounted)setState(()=>error='$e');
    }
  }

  Widget locked(String title,String text,NexusPlan plan)=>Card(child:ListTile(
    leading:Icon(plan==NexusPlan.ai?Icons.auto_awesome_rounded:Icons.lock_outline_rounded,color:nexusBlue),
    title:Text(title,style:const TextStyle(fontWeight:FontWeight.w800)),
    subtitle:Text(text),
    trailing:Text(plan==NexusPlan.ai?'✨ AI':'🔒 PLUS',style:const TextStyle(fontWeight:FontWeight.w800,color:nexusBlue)),
    onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>PremiumPreviewPage(title:title,description:text,requiredPlan:plan))),
  ));

  Future<void> markRecurringPaid(Map<String,dynamic> alert)async{
    DateTime paidDate=DateTime.now();
    final amount=TextEditingController(text:'${((alert['amount'] as num?)??0).toStringAsFixed(0)}');
    String mode='${alert['payment_mode']??'Bank Debit'}';
    const modes=['Bank Debit','UPI','Credit Card','Cash','Bank Transfer'];

    final ok=await showDialog<bool>(
      context:context,
      builder:(d)=>StatefulBuilder(builder:(d,setLocal)=>AlertDialog(
        title:Text('Mark ${alert['title']} paid'),
        content:SizedBox(
          width:430,
          child:Column(mainAxisSize:MainAxisSize.min,children:[
            TextField(
              controller:amount,
              keyboardType:const TextInputType.numberWithOptions(decimal:true),
              decoration:InputDecoration(labelText:'Actual amount paid',prefixText:'${CurrencyState.symbol}  '),
            ),
            const SizedBox(height:12),
            ListTile(
              contentPadding:EdgeInsets.zero,
              title:const Text('Payment date'),
              subtitle:Text(DateFormat('dd MMM yyyy').format(paidDate)),
              trailing:const Icon(Icons.calendar_month_rounded),
              onTap:()async{
                final x=await showDatePicker(
                  context:d,
                  initialDate:paidDate,
                  firstDate:DateTime(DateTime.now().year-1),
                  lastDate:DateTime.now().add(const Duration(days:31)),
                );
                if(x!=null)setLocal(()=>paidDate=x);
              },
            ),
            const SizedBox(height:8),
            DropdownButtonFormField<String>(
              initialValue:modes.contains(mode)?mode:'Bank Debit',
              decoration:InputDecoration(labelText:'Payment mode'),
              items:modes.map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),
              onChanged:(v)=>setLocal(()=>mode=v??'Bank Debit'),
            ),
          ]),
        ),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Confirm paid')),
        ],
      )),
    );

    if(ok!=true)return;
    final paidAmount=double.tryParse(amount.text.replaceAll(',','').trim());
    if(paidAmount==null || paidAmount<=0){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Enter a valid paid amount')));
      return;
    }

    try{
      await Api.post('/recurring-expenses/${alert['source_id']}/mark-paid',{
        'paid_date':DateFormat('yyyy-MM-dd').format(paidDate),
        'paid_amount':paidAmount,
        'payment_mode':mode,
        'source':'manual_alert',
      });
      await load();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Payment recorded and expense created')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }
  }

  void openAlert(Map<String,dynamic> x){
    final type='${x['type']}';
    final kind='${x['source_kind']??''}';
    Widget page;
    if(type=='budget' || type=='member_budget'){
      page=const BudgetsPage();
    }else if(type=='cash_flow'){
      page=const MonthlyReportPage();
    }else if(kind=='credit_card' || kind=='loan' || kind=='bill'){
      page=const FinancialHubPage();
    }else{
      page=const MonthlyReportPage();
    }
    Navigator.push(context,MaterialPageRoute(builder:(_)=>page)).then((_)=>load());
  }

  Widget actionableAlerts(){
    final alerts=List<Map<String,dynamic>>.from(
      ((data?['alerts'] as List?)??[]).map((e)=>Map<String,dynamic>.from(e)));
    if(alerts.isEmpty)return const SizedBox.shrink();

    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const SizedBox(height:14),
      const Row(children:[
        Icon(Icons.task_alt_rounded,color:nexusBlue,size:19),
        SizedBox(width:7),
        Text('Actions',style:TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
      ]),
      const SizedBox(height:7),
      ...alerts.take(8).map((x){
        final recurring='${x['source_kind']??''}'=='recurring';
        final own=(x['member_id'] as num?)?.toInt()==(me?['id'] as num?)?.toInt();
        final canMark=recurring && own && x['source_id']!=null;
        final severity='${x['severity']}';
        final tone=severity=='critical'?Colors.red:(severity=='warning'?Colors.orange:nexusBlue);
        return Card(child:Padding(
          padding:const EdgeInsets.all(12),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Icon(
                '${x['type']}'=='payment'?Icons.notifications_active_outlined:
                ('${x['type']}'.contains('budget')?Icons.speed_rounded:Icons.account_balance_wallet_outlined),
                color:tone,size:20),
              const SizedBox(width:9),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('${x['title']}',style:const TextStyle(fontWeight:FontWeight.w800)),
                const SizedBox(height:2),
                Text('${x['message']}',style:const TextStyle(fontSize:12,color:Color(0xFF687386))),
              ])),
            ]),
            const SizedBox(height:8),
            Row(mainAxisAlignment:MainAxisAlignment.end,children:[
              OutlinedButton.icon(
                onPressed:()=>openAlert(x),
                icon:const Icon(Icons.open_in_new_rounded,size:16),
                label:const Text('View'),
              ),
              if(canMark)...[
                const SizedBox(width:8),
                FilledButton.icon(
                  onPressed:()=>markRecurringPaid(x),
                  icon:const Icon(Icons.check_rounded,size:17),
                  label:const Text('Mark paid'),
                ),
              ],
            ]),
          ]),
        ));
      }),
    ]);
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(
      title:const Text('Intelligence',style:TextStyle(fontWeight:FontWeight.w900)),
      actions:[
        IconButton(onPressed:()=>_intelligenceScrollBy(-520),tooltip:'Page up',icon:const Icon(Icons.keyboard_arrow_up_rounded)),
        IconButton(onPressed:()=>_intelligenceScrollBy(520),tooltip:'Page down',icon:const Icon(Icons.keyboard_arrow_down_rounded)),
      ],
    ),
    bottomNavigationBar:const AppBottomNav(selectedIndex:3),
    body:error!=null
      ?Center(child:Text(error!))
      :data==null || me==null
        ?const Center(child:CircularProgressIndicator())
        :Scrollbar(
          controller:_intelligenceScroll,
          thumbVisibility:true,
          child:RefreshIndicator(onRefresh:load,child:ListView(
            controller:_intelligenceScroll,
            keyboardDismissBehavior:ScrollViewKeyboardDismissBehavior.onDrag,
            padding:const EdgeInsets.fromLTRB(18,18,26,100),
            children:[
          IntelligenceAlertsCard(data:data!),
          actionableAlerts(),
          const SizedBox(height:10),
          locked('Cash-flow forecast','Forecast available cash after income, EMIs, recurring commitments, family budgets and planned card payments.',NexusPlan.ai),
          locked('Family spending intelligence','Understand member spending patterns, budget pressure and changes that need attention.',NexusPlan.ai),
          locked('Debt & card optimiser','Analyse statement dues and payment plans to understand their impact on household cash flow.',NexusPlan.ai),
          PlanState.allows(NexusPlan.plus)
            ?Card(child:ListTile(
                leading:const Icon(Icons.flag_outlined,color:nexusBlue),
                title:const Text('Goals intelligence',style:TextStyle(fontWeight:FontWeight.w800)),
                subtitle:const Text('See required monthly savings and whether each family goal is on track.'),
                trailing:const Icon(Icons.chevron_right_rounded),
                onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const GoalsPage())),
              ))
            :locked('Goals intelligence','See whether current saving behaviour is sufficient to reach family goals.',NexusPlan.plus),
        ]))),
  );
}

Future<void> showQuickAdd(BuildContext c) async{
  await showModalBottomSheet(context:c,showDragHandle:true,builder:(sheet)=>SafeArea(child:Padding(
    padding:const EdgeInsets.fromLTRB(16,0,16,16),
    child:Column(mainAxisSize:MainAxisSize.min,children:[
      const ListTile(title:Text('Add to Nexus',style:TextStyle(fontSize:18,fontWeight:FontWeight.w900))),
      ListTile(
        leading:const Icon(Icons.remove_circle_outline_rounded,color:nexusBlue),
        title:const Text('Expense'),
        onTap:()async{
          Navigator.pop(sheet);
          await Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddExpensePage()));
        }),
      ListTile(leading:const Icon(Icons.add_card_rounded,color:nexusBlue),title:const Text('Income'),onTap:(){Navigator.pop(sheet);Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddIncomePage()));}),
      ListTile(leading:const Icon(Icons.event_note_rounded,color:nexusBlue),title:const Text('Upcoming payment'),onTap:(){Navigator.pop(sheet);Navigator.push(c,MaterialPageRoute(builder:(_)=>const AddRecurringPage()));}),
      ListTile(leading:const Icon(Icons.swap_horiz_rounded,color:nexusBlue),title:const Text('Transfer'),subtitle:const Text('Coming in the account layer'),onTap:(){Navigator.pop(sheet);Navigator.push(c,MaterialPageRoute(builder:(_)=>const PremiumPreviewPage(title:'Transfers',description:'Transfers between family accounts will be available with the Nexus account layer and will not be counted as spending.',requiredPlan:NexusPlan.plus)));}),
    ]),
  )));
}

class AppBottomNav extends StatelessWidget {
  final int selectedIndex;
  const AppBottomNav({super.key,required this.selectedIndex});
  void go(BuildContext c,int i){
    if(i==2){showQuickAdd(c);return;}
    if(i==selectedIndex)return;
    final Widget page=i==0?const DashboardPage():i==1?const ExpensesPage():i==3?const IntelligencePage():const MorePage();
    Navigator.pushReplacement(c,MaterialPageRoute(builder:(_)=>page));
  }
  @override Widget build(BuildContext c)=>Container(
    decoration:const BoxDecoration(
      color:Colors.white,
      boxShadow:[BoxShadow(color:Color(0x12000000),blurRadius:18,offset:Offset(0,-4))]),
    child:SafeArea(
      top:false,
      child:NavigationBar(
        selectedIndex:selectedIndex,
        onDestinationSelected:(i)=>go(c,i),
        destinations:const[
      NavigationDestination(icon:Icon(Icons.home_outlined),selectedIcon:Icon(Icons.home_rounded),label:'Home'),
      NavigationDestination(icon:Icon(Icons.receipt_long_outlined),selectedIcon:Icon(Icons.receipt_long_rounded),label:'Expenses'),
      NavigationDestination(icon:Icon(Icons.add_circle_outline_rounded),selectedIcon:Icon(Icons.add_circle_rounded),label:'Add'),
      NavigationDestination(icon:Icon(Icons.auto_awesome_outlined),selectedIcon:Icon(Icons.auto_awesome_rounded),label:'Intelligence'),
      NavigationDestination(icon:Icon(Icons.grid_view_rounded),label:'More'),
        ],
      ),
    ),
  );
}


class SmsTransactionsPage extends StatefulWidget{
  const SmsTransactionsPage({super.key});
  @override State<SmsTransactionsPage> createState()=>_SmsTransactionsPageState();
}
class _SmsTransactionsPageState extends State<SmsTransactionsPage>{
  List rows=[],categories=[],accountRules=[];
  bool loading=true,scanning=false,reanalyzing=false;
  String status='needs_review';

  @override void initState(){super.initState();load();}

  Future<void> load()async{
    if(!PlanState.allows(NexusPlan.plus)){
      if(mounted)setState(()=>loading=false);
      return;
    }
    try{
      final v=await Future.wait([
        Api.get('/sms-transactions?status=$status&limit=300'),
        Api.get('/categories'),
        Api.get('/transaction-intelligence/accounts')
      ]);
      if(mounted)setState((){
        rows=List.from(v[0]);
        categories=List.from(v[1]);
        accountRules=List.from(v[2]);
        loading=false;
      });
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));
      }
    }
  }

  Future<bool> _disclosure()async{
    return await showDialog<bool>(context:context,builder:(d)=>AlertDialog(
      title:const Text('Use financial SMS for automatic tracking?'),
      content:const Text(
        'Nexus will scan SMS on this Android phone only to identify likely bank and card '
        'debit/credit transactions. Personal SMS content is not uploaded. Only extracted '
        'transaction fields such as amount, date, debit/credit direction, bank sender, '
        'account hint and transaction reference are sent to your Nexus account.\n\n'
        'You can continue using Bank Recon without SMS access.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Not now')),
        FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Continue')),
      ],
    ))??false;
  }

  Future<void> scan()async{
    if(!PlanState.allows(NexusPlan.plus)){
      await Navigator.push(context,MaterialPageRoute(
        builder:(_)=>const PlansPage(highlight:NexusPlan.plus)));
      return;
    }
    if(!await _disclosure())return;
    setState(()=>scanning=true);
    try{
      final items=await LocalFileBridge.scanFinancialSms(days:14);
      if(items.isEmpty){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('No financial debit/credit SMS found in the last 14 days.')));
      }else{
        final r=await Api.post('/sms-transactions/import',{'items':items});
        await load();
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text(
            '${r['imported']} new SMS transactions found • ${r['duplicates']} already known')));
      }
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text('$e')));
    }finally{
      if(mounted)setState(()=>scanning=false);
    }
  }

  String _label(String x)=>switch(x){
    'expense'=>'Expense',
    'income'=>'Income',
    'transfer'=>'Transfer',
    'loan'=>'Loan received',
    'loan_payment'=>'Loan / EMI payment',
    'refund'=>'Refund',
    'investment'=>'Investment',
    'ignore'=>'Ignore',
    _=>'Needs review'
  };

  String _scopeFor(dynamic hint){
    final h='${hint??''}';
    for(final x in accountRules){
      if('${x['last4']}'==h)return '${x['scope']??'personal'}';
    }
    return 'personal';
  }

  Future<void> setAccountScope(String last4)async{
    if(last4.isEmpty)return;
    String scope=_scopeFor(last4);
    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:Text('Account ••$last4'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('Tell Nexus how transactions from this account should affect your personal Family OS.'),
          const SizedBox(height:12),
          RadioListTile<String>(
            value:'personal',groupValue:scope,
            title:const Text('Personal'),
            subtitle:const Text('Include in personal/family tracking'),
            onChanged:(v)=>setLocal(()=>scope=v!)),
          RadioListTile<String>(
            value:'business',groupValue:scope,
            title:const Text('Business'),
            subtitle:const Text('Automatically keep transactions outside personal budgets'),
            onChanged:(v)=>setLocal(()=>scope=v!)),
          RadioListTile<String>(
            value:'own_transfer',groupValue:scope,
            title:const Text('Own transfer account'),
            subtitle:const Text('Treat movements to/from this account as transfers'),
            onChanged:(v)=>setLocal(()=>scope=v!)),
        ]),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Save')),
        ])));
    if(ok!=true)return;
    await Api.post('/transaction-intelligence/rules',{
      'rule_type':'account','pattern':last4,'account_scope':scope,
      'classification':scope=='business'?'ignore':scope=='own_transfer'?'transfer':'',
      'category_id':null
    });
    await reanalyse(showMessage:false);
  }

  Future<void> reanalyse({bool showMessage=true})async{
    if(reanalyzing)return;
    setState(()=>reanalyzing=true);
    try{
      final r=await Api.post('/transaction-intelligence/reanalyse',{});
      await load();
      if(showMessage&&mounted)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text(
          'Re-analysed ${r['reanalyzed']} transactions • ${r['changed']} improved')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));
    }finally{
      if(mounted)setState(()=>reanalyzing=false);
    }
  }

  Future<void> classify(Map<String,dynamic> row,{String? initial})async{
    String cls=initial??'${row['classification']??'unknown'}';
    if(cls=='unknown')cls=row['direction']=='debit'?'expense':'income';
    int? categoryId;
    final other=categories.cast<Map>().where(
      (x)=>'${x['name']}'.toLowerCase()=='other').toList();
    if(other.isNotEmpty)categoryId=(other.first['id'] as num).toInt();

    final ok=await showDialog<bool>(
      context:context,builder:(d)=>StatefulBuilder(builder:(d,setLocal)=>AlertDialog(
        title:const Text('Confirm transaction'),
        content:SizedBox(width:460,child:Column(
          mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(
            '${row['direction']=='debit'?'Debit':'Credit'} • ${CurrencyState.money(row['amount'])}',
            style:const TextStyle(fontSize:20,fontWeight:FontWeight.w900)),
          const SizedBox(height:4),
          Text('${row['merchant_hint']??row['sender']??''}',
            maxLines:2,overflow:TextOverflow.ellipsis,
            style:const TextStyle(color:Color(0xFF687386))),
          const SizedBox(height:14),
          const Text('Treat as',
            style:TextStyle(fontSize:11,fontWeight:FontWeight.w800,color:Color(0xFF687386))),
          const SizedBox(height:7),
          Wrap(spacing:6,runSpacing:6,children:[
            for(final x in const[
              ('expense','Expense',Icons.remove_circle_outline_rounded),
              ('income','Income',Icons.add_circle_outline_rounded),
              ('transfer','Transfer',Icons.swap_horiz_rounded),
              ('loan','Loan received',Icons.account_balance_rounded),
              ('loan_payment','Loan / EMI',Icons.payments_outlined),
              ('refund','Refund',Icons.replay_rounded),
              ('investment','Investment',Icons.trending_up_rounded),
              ('ignore','Ignore',Icons.block_rounded),
            ])
              ChoiceChip(
                selected:cls==x.$1,
                avatar:Icon(x.$3,size:15),
                label:Text(x.$2,style:const TextStyle(fontSize:10.5)),
                onSelected:(_)=>setLocal(()=>cls=x.$1)),
          ]),
          if(cls=='expense')...[
            const SizedBox(height:10),
            DropdownButtonFormField<int?>(
              initialValue:categoryId,
              isExpanded:true,
              decoration:InputDecoration(labelText:'Expense category'),
              items:categories.map<DropdownMenuItem<int?>>((x)=>DropdownMenuItem<int?>(
                value:(x['id'] as num).toInt(),
                child:Text('${x['name']}',overflow:TextOverflow.ellipsis))).toList(),
              onChanged:(v)=>setLocal(()=>categoryId=v)),
          ],
          const SizedBox(height:10),
          Text(
            cls=='expense'||cls=='income'
              ?'Confirming will add this to Nexus now. Bank Recon can later match the statement entry instead of creating a duplicate.'
              :'This classification will be remembered for reconciliation. It will not be counted as ordinary income/expense.',
            style:const TextStyle(fontSize:10.5,color:Color(0xFF687386),height:1.35)),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Confirm')),
        ],
      )));
    if(ok!=true)return;
    await Api.post('/sms-transactions/${row['id']}/classify',{
      'classification':cls,
      'category_id':cls=='expense'?categoryId:null,
      'create_record':true
    });
    if(cls=='expense')NexusRefresh.expenseChanged();
    await load();
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(
      title:const Text('SMS Transaction Capture',
        style:TextStyle(fontWeight:FontWeight.w900)),
      actions:[
        IconButton(
          onPressed:scanning?null:scan,
          tooltip:'Scan recent financial SMS',
          icon:scanning
            ?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2))
            :const Icon(Icons.sms_outlined)),
      ]),
    bottomNavigationBar:const AppBottomNav(selectedIndex:4),
    body:!PlanState.allows(NexusPlan.plus)
      ?Center(child:Padding(
        padding:const EdgeInsets.all(24),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Icon(Icons.sms_outlined,size:52,color:nexusBlue),
          const SizedBox(height:12),
          const Text('Automatic transaction capture',
            style:TextStyle(fontSize:20,fontWeight:FontWeight.w900)),
          const SizedBox(height:7),
          const Text(
            'Nexus Plus can detect likely bank/card debit and credit SMS and prepare them for reconciliation.',
            textAlign:TextAlign.center,
            style:TextStyle(color:Color(0xFF687386))),
          const SizedBox(height:16),
          FilledButton(
            onPressed:()=>Navigator.push(context,MaterialPageRoute(
              builder:(_)=>const PlansPage(highlight:NexusPlan.plus))),
            child:const Text('View Nexus Plus')),
        ]),
      ))
      :loading
        ?const Center(child:CircularProgressIndicator())
        :ListView(
          padding:const EdgeInsets.fromLTRB(16,10,16,100),
          children:[
            Card(child:Padding(
              padding:const EdgeInsets.all(14),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[
                  const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Text('Automatic capture',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
                    Text('Phone scan → Nexus review → Bank Recon verification',
                      style:TextStyle(fontSize:10.5,color:Color(0xFF687386))),
                  ])),
                  FilledButton.icon(
                    onPressed:scanning?null:scan,
                    icon:const Icon(Icons.sync_rounded,size:17),
                    label:Text(scanning?'Scanning...':'Scan')),
                ]),
                const SizedBox(height:10),
                const Text(
                  'Only structured financial transaction fields are sent to Nexus; your general SMS inbox is not uploaded.',
                  style:TextStyle(fontSize:10.5,color:Color(0xFF687386))),
              ]),
            )),
            const SizedBox(height:10),
            if(accountRules.isNotEmpty)Card(child:Padding(
              padding:const EdgeInsets.all(13),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[
                  const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Text('Account intelligence',style:TextStyle(fontSize:15,fontWeight:FontWeight.w900)),
                    Text('Personal / Business / Own transfer',
                      style:TextStyle(fontSize:10,color:Color(0xFF687386))),
                  ])),
                  TextButton.icon(
                    onPressed:reanalyzing?null:()=>reanalyse(),
                    icon:reanalyzing
                      ?const SizedBox(width:15,height:15,child:CircularProgressIndicator(strokeWidth:2))
                      :const Icon(Icons.auto_fix_high_rounded,size:17),
                    label:const Text('Re-analyse')),
                ]),
                const SizedBox(height:6),
                Wrap(spacing:7,runSpacing:7,children:accountRules.map<Widget>((a){
                  final scope='${a['scope']??'personal'}';
                  final last4='${a['last4']??''}';
                  return ActionChip(
                    avatar:Icon(
                      scope=='business'?Icons.business_center_outlined:
                      scope=='own_transfer'?Icons.swap_horiz_rounded:
                      Icons.person_outline_rounded,size:16),
                    label:Text(
                      '••$last4 · ${scope=='business'?'Business':scope=='own_transfer'?'Transfer':'Personal'}',
                      style:const TextStyle(fontSize:10.5,fontWeight:FontWeight.w700)),
                    onPressed:()=>setAccountScope(last4));
                }).toList()),
              ]),
            )),
            if(accountRules.isNotEmpty)const SizedBox(height:10),
            SegmentedButton<String>(
              segments:const[
                ButtonSegment(value:'needs_review',label:Text('Review')),
                ButtonSegment(value:'matched',label:Text('Matched')),
                ButtonSegment(value:'classified',label:Text('Done')),
                ButtonSegment(value:'all',label:Text('All')),
              ],
              selected:{status},
              onSelectionChanged:(x){setState(()=>status=x.first);load();}),
            const SizedBox(height:10),
            if(rows.isEmpty)const Card(child:Padding(
              padding:EdgeInsets.all(20),
              child:Text('No SMS transactions in this view. Tap Scan to check the last 14 days.'))),
            ...rows.map((raw){
              final r=Map<String,dynamic>.from(raw);
              final debit=r['direction']=='debit';
              final conf=((r['confidence'] as num?)??0).toDouble()*100;
              return Card(child:Padding(
                padding:const EdgeInsets.all(12),
                child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Row(children:[
                    CircleAvatar(
                      backgroundColor:debit?const Color(0xFFFFF1F0):const Color(0xFFEAF8EF),
                      foregroundColor:debit?Colors.red:Colors.green,
                      child:Icon(debit?Icons.south_east_rounded:Icons.north_west_rounded)),
                    const SizedBox(width:10),
                    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                      Text('${r['merchant_hint']??r['sender']??'Bank transaction'}',
                        maxLines:1,overflow:TextOverflow.ellipsis,
                        style:const TextStyle(fontWeight:FontWeight.w900)),
                      Text(
                        '${r['sender']??''}'
                        '${(r['account_hint']??'').toString().isEmpty?'':' • A/c ••${r['account_hint']}'}'
                        ' • ${DateFormat('dd MMM, h:mm a').format(DateTime.parse('${r['sms_date']}'))}',
                        maxLines:1,overflow:TextOverflow.ellipsis,
                        style:const TextStyle(fontSize:10,color:Color(0xFF687386))),
                      if((r['account_hint']??'').toString().isNotEmpty)Padding(
                        padding:const EdgeInsets.only(top:3),
                        child:InkWell(
                          onTap:()=>setAccountScope('${r['account_hint']}'),
                          child:Text(
                            _scopeFor(r['account_hint'])=='business'
                              ?'Business account • excluded from personal tracking'
                              :_scopeFor(r['account_hint'])=='own_transfer'
                                ?'Own transfer account'
                                :'Personal account',
                            style:TextStyle(
                              fontSize:9.5,fontWeight:FontWeight.w800,
                              color:_scopeFor(r['account_hint'])=='business'
                                ?const Color(0xFFB25719):nexusBlue)))),

                    ])),
                    Text('${debit?'-':'+'}${CurrencyState.money(r['amount'])}',
                      style:TextStyle(fontSize:15,fontWeight:FontWeight.w900,
                        color:debit?ink:Colors.green.shade700)),
                  ]),
                  const SizedBox(height:8),
                  Row(children:[
                    Expanded(child:Text(
                      'Suggested: ${_label('${r['classification']}')} • ${conf.toStringAsFixed(0)}%',
                      style:const TextStyle(fontSize:10.5,color:Color(0xFF687386)))),
                    if(r['status']=='needs_review' || r['status']=='matched')FilledButton.tonal(
                      onPressed:()=>classify(r),
                      child:Text(r['status']=='matched'?'Check':'Review')),
                    if(r['status']=='matched')Chip(
                      avatar:const Icon(Icons.link_rounded,size:14),
                      label:Text(r['classification']=='transfer'?'Transfer pair':'Matched existing',style:const TextStyle(fontSize:9.5))),
                    if(r['status']!='needs_review' && r['status']!='matched')Chip(
                      label:Text(_label('${r['classification']}'),
                        style:const TextStyle(fontSize:9.5))),
                  ]),
                ]),
              ));
            }),
          ]),
  );
}

class AccountsStatementsPage extends StatefulWidget{
  const AccountsStatementsPage({super.key});
  @override State<AccountsStatementsPage> createState()=>_AccountsStatementsPageState();
}
class _AccountsStatementsPageState extends State<AccountsStatementsPage>{
  List accounts=[],members=[],categories=[],transactions=[],imports=[];
  Map<String,dynamic>? me,summary;
  int? accountId;
  String status='all',flow='all';
  bool loading=true,uploading=false;
  final ScrollController _pageScroll=ScrollController();
  final TextEditingController _minAmount=TextEditingController();
  final TextEditingController _maxAmount=TextEditingController();

  List<Map<String,dynamic>> get accountOwners{
    final byUser=<int,Map<String,dynamic>>{};
    for(final raw in members){
      final m=Map<String,dynamic>.from(raw);
      int? uid;
      if(m['account_type']=='login'){
        uid=(m['id'] as num?)?.toInt();
      }else if(m['account_type']=='family_member' && m['login_status']=='active'){
        uid=(m['linked_user_id'] as num?)?.toInt();
      }
      if(uid!=null)byUser[uid]={...m,'owner_user_id':uid};
    }
    return byUser.values.toList();
  }

  Future<void> load({bool preserveScroll=false,bool showLoader=true})async{
    final oldOffset=preserveScroll && _pageScroll.hasClients?_pageScroll.offset:0.0;
    if(showLoader && mounted)setState(()=>loading=true);
    try{
      final base=await Future.wait([
        Api.get('/financial-accounts'),
        Api.get('/family/members'),
        Api.get('/categories'),
        Api.get('/me'),
      ]);
      accounts=base[0];members=base[1];categories=base[2];me=Map<String,dynamic>.from(base[3]);

      final ids=accounts.map<int>((x)=>(x['id'] as num).toInt()).toSet();
      if(accountId==null || !ids.contains(accountId)){
        accountId=accounts.isNotEmpty?(accounts.first['id'] as num).toInt():null;
      }

      if(accountId!=null){
        final st=status=='all'?'':'&status=$status';
        final fl=flow=='all'?'':'&flow=$flow';
        final minV=double.tryParse(_minAmount.text.replaceAll(',','').trim());
        final maxV=double.tryParse(_maxAmount.text.replaceAll(',','').trim());
        final mn=minV==null?'':'&min_amount=$minV';
        final mx=maxV==null?'':'&max_amount=$maxV';
        final v=await Future.wait([
          Api.get('/statement-transactions?account_id=$accountId$st$fl$mn$mx&limit=1000'),
          Api.get('/statement-imports?account_id=$accountId'),
          Api.get('/statement-reconciliation-summary?account_id=$accountId'),
        ]);
        transactions=v[0];imports=v[1];summary=Map<String,dynamic>.from(v[2]);
      }else{
        transactions=[];imports=[];
        summary={'total':0,'unmatched':0,'matched_existing':0,'created':0,'transfers':0,'transfer_candidates':0,'ignored':0};
      }

      if(mounted){
        setState(()=>loading=false);
        if(preserveScroll){
          WidgetsBinding.instance.addPostFrameCallback((_){
            if(_pageScroll.hasClients){
              final target=oldOffset.clamp(0.0,_pageScroll.position.maxScrollExtent).toDouble();
              _pageScroll.jumpTo(target);
            }
          });
        }
      }
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }

  @override void dispose(){
    _pageScroll.dispose();
    _minAmount.dispose();
    _maxAmount.dispose();
    super.dispose();
  }

  @override void initState(){super.initState();load();}

  Future<void> editAccount({Map<String,dynamic>? initial})async{
    final name=TextEditingController(text:'${initial?['account_name']??''}');
    final bank=TextEditingController(text:'${initial?['institution']??''}');
    final last4=TextEditingController(text:'${initial?['last4']??''}');
    final opening=TextEditingController(text:'${initial?['opening_balance']??0}');
    const types=['Savings','Current','Salary','Joint','Credit Card','Wallet','Other'];
    String type='${initial?['account_type']??'Savings'}';
    if(!types.contains(type))type='Other';

    int? ownerId=(initial?['member_id'] as num?)?.toInt() ?? (me?['id'] as num?)?.toInt();
    final validOwners=accountOwners.map<int>((x)=>(x['owner_user_id'] as num).toInt()).toSet();
    if(ownerId!=null && !validOwners.contains(ownerId))ownerId=validOwners.isNotEmpty?validOwners.first:null;

    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:Text(initial==null?'Add financial account':'Edit account'),
        content:SizedBox(width:480,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          TextField(controller:name,decoration:InputDecoration(labelText:'Account nickname',hintText:'Salary Account / HDFC Savings')),
          const SizedBox(height:10),
          TextField(controller:bank,decoration:InputDecoration(labelText:'Bank / issuer')),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            initialValue:type,decoration:InputDecoration(labelText:'Account type'),
            items:types.map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),
            onChanged:(v)=>setLocal(()=>type=v??'Savings')),
          const SizedBox(height:10),
          if(me?['is_admin']==true)DropdownButtonFormField<int>(
            initialValue:ownerId,decoration:InputDecoration(labelText:'Account owner'),
            items:accountOwners.map((x)=>DropdownMenuItem<int>(
              value:(x['owner_user_id'] as num).toInt(),child:Text('${x['name']}'))).toList(),
            onChanged:(v)=>setLocal(()=>ownerId=v)),
          if(me?['is_admin']==true)const SizedBox(height:10),
          TextField(controller:last4,maxLength:4,keyboardType:TextInputType.number,
            decoration:InputDecoration(labelText:'Last 4 digits (optional)',counterText:'')),
          const SizedBox(height:10),
          TextField(controller:opening,keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Opening balance (optional)',prefixText:'${CurrencyState.symbol}  ')),
          const SizedBox(height:8),
          const Text('For privacy, Nexus only needs an account nickname and optional last 4 digits. Full account numbers are not required.',
            style:TextStyle(fontSize:11,color:Color(0xFF687386))),
        ]))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:Text(initial==null?'Add account':'Save')),
        ],
      ),
    ));
    if(ok!=true || name.text.trim().isEmpty || ownerId==null)return;
    final body={
      'account_name':name.text.trim(),'institution':bank.text.trim(),'account_type':type,
      'last4':last4.text.trim(),'opening_balance':double.tryParse(opening.text.replaceAll(',',''))??0,
      'user_id':ownerId
    };
    if(initial==null)await Api.post('/financial-accounts',body);
    else await Api.put('/financial-accounts/${initial['id']}',body);
    await load(preserveScroll:true,showLoader:false);
  }

  Future<void> uploadStatement()async{
    if(accountId==null)return;
    final file=await LocalFileBridge.pickStatement();
    if(file==null)return;
    setState(()=>uploading=true);
    try{
      final r=await Api.uploadFile('/financial-accounts/$accountId/statement-import',file);
      await load(preserveScroll:true,showLoader:false);
      if(mounted)await showDialog(context:context,builder:(d)=>AlertDialog(
        title:const Text('Statement imported'),
        content:Text(
          '${r['rows_detected']} rows detected\n'
          '${r['imported']} new transactions\n'
          '${r['duplicates']} duplicates skipped\n'
          '${r['matched_existing']} matched existing Nexus records\n\n'
          'Review unmatched transactions before creating expenses or income.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(d),child:const Text('Review'))],
      ));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>uploading=false);
    }
  }

  Future<void> createExpense(Map<String,dynamic> tx)async{
    int? categoryId=categories.isNotEmpty?(categories.first['id'] as num).toInt():null;
    final note=TextEditingController(text:'${tx['description']??''}');
    bool applySimilar=false,sameAmountOnly=true;
    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:const Text('Create expense from bank transaction'),
        content:SizedBox(width:450,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Row(children:[
            Expanded(child:Text('${tx['txn_date']} • ${tx['account_name']}')),
            Text('${CurrencyState.symbol}${((tx['debit'] as num?)??0).toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w900)),
          ]),
          const SizedBox(height:10),
          DropdownButtonFormField<int>(
            initialValue:categoryId,decoration:InputDecoration(labelText:'Expense category'),
            items:categories.map((x)=>DropdownMenuItem<int>(
              value:(x['id'] as num).toInt(),child:Text('${x['name']}'))).toList(),
            onChanged:(v)=>setLocal(()=>categoryId=v)),
          const SizedBox(height:10),
          TextField(controller:note,decoration:InputDecoration(labelText:'Description / note')),
          const SizedBox(height:8),
          CheckboxListTile(
            contentPadding:EdgeInsets.zero,
            value:applySimilar,
            title:const Text('Apply this category to similar unmatched debits'),
            subtitle:const Text('Useful for repeated UPI/merchant payments with the same description.'),
            onChanged:(v)=>setLocal(()=>applySimilar=v??false),
          ),
          if(applySimilar)CheckboxListTile(
            contentPadding:EdgeInsets.zero,
            value:sameAmountOnly,
            title:const Text('Same amount only'),
            subtitle:const Text('Turn off to classify all matching descriptions regardless of amount.'),
            onChanged:(v)=>setLocal(()=>sameAmountOnly=v??true),
          ),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Create expense')),
        ],
      ),
    ));
    if(ok!=true || categoryId==null)return;
    final r=await Api.post('/statement-transactions/${tx['id']}/create-expense',{
      'category_id':categoryId,'note':note.text.trim(),'payment_mode':tx['account_name'],
      'apply_similar':applySimilar,'same_amount_only':sameAmountOnly
    });
    await load(preserveScroll:true,showLoader:false);
    if(mounted && ((r['created_count'] as num?)??1).toInt()>1){
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('${r['created_count']} similar transactions classified together')));
    }
  }

  Future<void> createIncome(Map<String,dynamic> tx)async{
    final source=TextEditingController(text:'${tx['description']??'Bank credit'}');
    String type='Other';
    bool applySimilar=false,sameAmountOnly=true;
    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:const Text('Create income from bank credit'),
        content:SizedBox(width:450,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Row(children:[
            Expanded(child:Text('${tx['txn_date']} • ${tx['account_name']}')),
            Text('${CurrencyState.symbol}${((tx['credit'] as num?)??0).toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w900)),
          ]),
          const SizedBox(height:10),
          TextField(controller:source,decoration:InputDecoration(labelText:'Income source')),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            initialValue:type,decoration:InputDecoration(labelText:'Income type'),
            items:['Salary','Business Income','Interest','Rent','Dividend','Refund','Other']
              .map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),
            onChanged:(v)=>setLocal(()=>type=v??'Other')),
          const SizedBox(height:8),
          CheckboxListTile(
            contentPadding:EdgeInsets.zero,
            value:applySimilar,
            title:const Text('Apply this income type to similar unmatched credits'),
            subtitle:const Text('Classify repeated credits with the same description together.'),
            onChanged:(v)=>setLocal(()=>applySimilar=v??false),
          ),
          if(applySimilar)CheckboxListTile(
            contentPadding:EdgeInsets.zero,
            value:sameAmountOnly,
            title:const Text('Same amount only'),
            onChanged:(v)=>setLocal(()=>sameAmountOnly=v??true),
          ),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Create income')),
        ],
      ),
    ));
    if(ok!=true)return;
    final r=await Api.post('/statement-transactions/${tx['id']}/create-income',{
      'source_name':source.text.trim().isEmpty?'Bank credit':source.text.trim(),
      'income_type':type,'note':'${tx['description']??''}',
      'apply_similar':applySimilar,'same_amount_only':sameAmountOnly
    });
    await load(preserveScroll:true,showLoader:false);
    if(mounted && ((r['created_count'] as num?)??1).toInt()>1){
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('${r['created_count']} similar credits classified together')));
    }
  }

  Future<void> markLoanReceived(Map<String,dynamic> tx)async{
    List loans=[];
    try{loans=await Api.get('/loans');}catch(_){}
    int? loanId;
    bool createNew=loans.isEmpty;
    final name=TextEditingController(text:'${tx['description']??'Bank loan'}');
    final lender=TextEditingController();
    String loanType='Other';
    bool applySimilar=false,sameAmountOnly=true;

    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:const Text('Classify as loan received'),
        content:SizedBox(width:470,child:SingleChildScrollView(child:Column(
          mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(
            '${tx['txn_date']} • + ${CurrencyState.symbol}${((tx['credit'] as num?)??0).toStringAsFixed(0)}',
            style:const TextStyle(fontWeight:FontWeight.w900)),
          const SizedBox(height:6),
          const Text(
            'Loan proceeds increase cash and loan liability. They will NOT be added to income, surplus or tax income.',
            style:TextStyle(fontSize:11,color:Color(0xFF687386))),
          const SizedBox(height:12),
          SegmentedButton<bool>(
            segments:const[
              ButtonSegment(value:false,label:Text('Existing loan')),
              ButtonSegment(value:true,label:Text('New loan')),
            ],
            selected:{createNew},
            onSelectionChanged:(x)=>setLocal(()=>createNew=x.first)),
          const SizedBox(height:10),
          if(!createNew && loans.isNotEmpty)DropdownButtonFormField<int>(
            initialValue:loanId,
            decoration:InputDecoration(labelText:'Loan account'),
            items:loans.map((x)=>DropdownMenuItem<int>(
              value:(x['id'] as num).toInt(),
              child:Text('${x['loan_name']} • ${x['lender']}'))).toList(),
            onChanged:(v)=>setLocal(()=>loanId=v)),
          if(!createNew && loans.isEmpty)const Text('No existing loans. Choose New loan.'),
          if(createNew)...[
            TextField(controller:name,decoration:InputDecoration(labelText:'Loan name')),
            const SizedBox(height:8),
            TextField(controller:lender,decoration:InputDecoration(labelText:'Lender / bank')),
            const SizedBox(height:8),
            DropdownButtonFormField<String>(
              initialValue:loanType,
              decoration:InputDecoration(labelText:'Loan type'),
              items:['Home Loan','Personal Loan','Vehicle Loan','Business Loan','Education Loan','Other']
                .map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),
              onChanged:(v)=>setLocal(()=>loanType=v??'Other')),
          ],
          const SizedBox(height:8),
          CheckboxListTile(
            contentPadding:EdgeInsets.zero,
            value:applySimilar,
            title:const Text('Apply to similar unmatched credits'),
            onChanged:(v)=>setLocal(()=>applySimilar=v??false)),
          if(applySimilar)CheckboxListTile(
            contentPadding:EdgeInsets.zero,
            value:sameAmountOnly,
            title:const Text('Same amount only'),
            onChanged:(v)=>setLocal(()=>sameAmountOnly=v??true)),
        ]))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(
            onPressed:(!createNew && loanId==null)?null:()=>Navigator.pop(d,true),
            child:const Text('Classify loan')),
        ],
      ),
    ));
    if(ok!=true)return;
    final r=await Api.post('/statement-transactions/${tx['id']}/loan-received',{
      'loan_id':createNew?null:loanId,
      'loan_name':name.text.trim().isEmpty?'Bank loan':name.text.trim(),
      'lender':lender.text.trim(),
      'loan_type':loanType,
      'apply_similar':applySimilar,
      'same_amount_only':sameAmountOnly,
    });
    await load(preserveScroll:true,showLoader:false);
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content:Text(
        '${r['classified_count']} credit${r['classified_count']==1?'':'s'} classified as loan • not counted as income')));
  }

  Future<void> bulkIgnoreBelow()async{
    if(accountId==null)return;
    final ctrl=TextEditingController(text:_maxAmount.text.isNotEmpty?_maxAmount.text:'30');
    String selectedFlow=flow=='credit'?'credit':flow=='debit'?'debit':'all';
    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:const Text('Ignore small transactions in bulk'),
        content:SizedBox(width:430,child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('Only currently unmatched transactions will be ignored. Matched/created transactions are never changed.',
            style:TextStyle(color:Color(0xFF687386))),
          const SizedBox(height:12),
          TextField(
            controller:ctrl,
            autofocus:true,
            keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Ignore amounts up to',prefixText:'${CurrencyState.symbol}  '),
          ),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            initialValue:selectedFlow,
            decoration:InputDecoration(labelText:'Apply to'),
            items:const[
              DropdownMenuItem(value:'all',child:Text('Debits + Credits')),
              DropdownMenuItem(value:'debit',child:Text('Debits only')),
              DropdownMenuItem(value:'credit',child:Text('Credits only')),
            ],
            onChanged:(v)=>setLocal(()=>selectedFlow=v??'all'),
          ),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Ignore matching rows')),
        ],
      ),
    ));
    if(ok!=true)return;
    final value=double.tryParse(ctrl.text.replaceAll(',','').trim());
    if(value==null || value<=0)return;
    final r=await Api.post(
      '/statement-transactions/bulk-ignore?account_id=$accountId&max_amount=$value&flow=$selectedFlow',{});
    await load(preserveScroll:true,showLoader:false);
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content:Text('${r['ignored_count']} small transactions ignored')));
  }

  Future<void> markTransfer(Map<String,dynamic> tx)async{
    final others=accounts.where((a)=>a['id']!=tx['account_id']).toList();
    int? counter=others.isNotEmpty?(others.first['id'] as num).toInt():null;
    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:const Text('Mark as transfer / card payment'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('Transfers between your own accounts — including credit-card bill payments — are not expenses or income. Card interest/fees should remain expenses.'),
          const SizedBox(height:10),
          if(others.isNotEmpty)DropdownButtonFormField<int>(
            initialValue:counter,decoration:InputDecoration(labelText:'Other account (optional)'),
            items:others.map((a)=>DropdownMenuItem<int>(
              value:(a['id'] as num).toInt(),child:Text('${a['account_name']}'))).toList(),
            onChanged:(v)=>setLocal(()=>counter=v)),
        ]),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Mark transfer')),
        ],
      ),
    ));
    if(ok!=true)return;
    await Api.post('/statement-transactions/${tx['id']}/mark-transfer${counter==null?'':'?counterparty_account_id=$counter'}',{});
    await load(preserveScroll:true,showLoader:false);
  }

  String statusLabel(String s){
    const map={
      'unmatched':'Needs review','matched_expense':'Matched expense','matched_income':'Matched income',
      'created_expense':'Expense created','created_income':'Income created',
      'transfer_candidate':'Likely transfer','transfer':'Transfer',
      'loan_received':'Loan received','ignored':'Ignored'
    };
    return map[s]??s;
  }

  Color statusTone(String s){
    if(s=='unmatched')return Colors.orange;
    if(s=='transfer' || s=='transfer_candidate')return nexusBlue;
    if(s=='loan_received')return Colors.purple;
    if(s=='ignored')return const Color(0xFF8A94A5);
    return Colors.green;
  }

  Widget _reconMetric(String label,dynamic value,IconData icon){
    return Container(
      width:142,
      padding:const EdgeInsets.symmetric(horizontal:10,vertical:9),
      decoration:BoxDecoration(
        color:const Color(0xFFF6F8FC),
        borderRadius:BorderRadius.circular(12),
        border:Border.all(color:const Color(0xFFE6EAF2)),
      ),
      child:Row(children:[
        Icon(icon,size:17,color:nexusBlue),
        const SizedBox(width:7),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(label,maxLines:1,overflow:TextOverflow.ellipsis,
            style:const TextStyle(fontSize:10,color:Color(0xFF687386))),
          Text('$value',style:const TextStyle(fontSize:15,fontWeight:FontWeight.w900)),
        ])),
      ]),
    );
  }

  Widget summaryCard(){
    final s=summary??{};
    return Card(child:Padding(
      padding:const EdgeInsets.all(10),
      child:Wrap(spacing:7,runSpacing:7,children:[
        _reconMetric('Transactions',s['total']??0,Icons.receipt_long_outlined),
        _reconMetric('Needs review',s['unmatched']??0,Icons.rate_review_outlined),
        _reconMetric('Matched',s['matched_existing']??0,Icons.link_rounded),
        _reconMetric('Created',s['created']??0,Icons.check_circle_outline_rounded),
        _reconMetric('Transfers',s['transfers']??0,Icons.swap_horiz_rounded),
        _reconMetric('Loans',s['loans_received']??0,Icons.account_balance_rounded),
        _reconMetric('Likely transfers',s['transfer_candidates']??0,Icons.compare_arrows_rounded),
      ]),
    ));
  }

  void _scrollBy(double delta){
    if(!_pageScroll.hasClients)return;
    final target=(_pageScroll.offset+delta)
      .clamp(0.0,_pageScroll.position.maxScrollExtent).toDouble();
    _pageScroll.animateTo(target,duration:const Duration(milliseconds:160),curve:Curves.easeOut);
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(
      title:const Text('Accounts & Bank Statements',style:TextStyle(fontWeight:FontWeight.w900)),
      actions:[
        IconButton(
          onPressed:()=>Navigator.push(
            c,MaterialPageRoute(builder:(_)=>const SmsTransactionsPage())),
          tooltip:PlanState.allows(NexusPlan.plus)?'SMS transaction capture':'SMS capture • Plus',
          icon:const Icon(Icons.sms_outlined)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_scrollBy(-520),tooltip:'Page up',icon:const Icon(Icons.keyboard_arrow_up_rounded)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_scrollBy(520),tooltip:'Page down',icon:const Icon(Icons.keyboard_arrow_down_rounded)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:load,tooltip:'Refresh',icon:const Icon(Icons.refresh_rounded)),
      ],
    ),
    bottomNavigationBar:const AppBottomNav(selectedIndex:4),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1050),child:
      loading
        ?const Center(child:CircularProgressIndicator())
        :Focus(
          autofocus:true,
          onKeyEvent:(node,event){
            if(event is KeyDownEvent){
              if(event.logicalKey==LogicalKeyboardKey.arrowDown){_scrollBy(90);return KeyEventResult.handled;}
              if(event.logicalKey==LogicalKeyboardKey.arrowUp){_scrollBy(-90);return KeyEventResult.handled;}
              if(event.logicalKey==LogicalKeyboardKey.pageDown){_scrollBy(520);return KeyEventResult.handled;}
              if(event.logicalKey==LogicalKeyboardKey.pageUp){_scrollBy(-520);return KeyEventResult.handled;}
            }
            return KeyEventResult.ignored;
          },
          child:CallbackShortcuts(
            bindings:{
              const SingleActivator(LogicalKeyboardKey.arrowDown):()=>_scrollBy(90),
              const SingleActivator(LogicalKeyboardKey.arrowUp):()=>_scrollBy(-90),
              const SingleActivator(LogicalKeyboardKey.pageDown):()=>_scrollBy(520),
              const SingleActivator(LogicalKeyboardKey.pageUp):()=>_scrollBy(-520),
            },
            child:Scrollbar(
              controller:_pageScroll,
              thumbVisibility:true,
              child:ListView(
                controller:_pageScroll,
                keyboardDismissBehavior:ScrollViewKeyboardDismissBehavior.onDrag,
                padding:const EdgeInsets.fromLTRB(18,8,26,100),
                children:[
          Row(children:[
            const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('Financial accounts',style:TextStyle(fontSize:19,fontWeight:FontWeight.w900)),
              Text('Add every bank/card account separately. Statements are reconciled account by account.',
                style:TextStyle(fontSize:12,color:Color(0xFF687386))),
            ])),
            FilledButton.icon(onPressed:()=>editAccount(),icon:const Icon(Icons.add_rounded),label:const Text('Add account')),
          ]),
          const SizedBox(height:10),
          if(accounts.isEmpty)
            Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(children:[
              const Icon(Icons.account_balance_outlined,size:38,color:nexusBlue),
              const SizedBox(height:8),
              const Text('Add your first bank or card account',style:TextStyle(fontWeight:FontWeight.w800)),
              const SizedBox(height:4),
              const Text('You can add multiple accounts for every family member.',textAlign:TextAlign.center,
                style:TextStyle(color:Color(0xFF687386))),
            ])))
          else
            Card(child:ExpansionTile(
              initiallyExpanded:false,
              leading:const Icon(Icons.account_balance_rounded,color:nexusBlue),
              title:Text('${accounts.length} accounts',style:const TextStyle(fontWeight:FontWeight.w800)),
              subtitle:const Text('Savings, salary, current, joint, cards or wallets'),
              children:accounts.map((a)=>ListTile(
                leading:Icon(a['account_type']=='Credit Card'?Icons.credit_card_rounded:Icons.account_balance_outlined),
                title:Text('${a['account_name']}',style:const TextStyle(fontWeight:FontWeight.w700)),
                subtitle:Text('${a['institution']} • ${a['account_type']} • ${a['member']}${'${a['last4']}'.isEmpty?'':' • ••••${a['last4']}'}'),
                trailing:Row(mainAxisSize:MainAxisSize.min,children:[
                  if(a['is_active']==false)const Chip(label:Text('Inactive')),
                  IconButton(onPressed:()=>editAccount(initial:Map<String,dynamic>.from(a)),icon:const Icon(Icons.edit_outlined),tooltip:'Edit'),
                  if(a['is_active']!=false)IconButton(
                    onPressed:()async{
                      await Api.delete('/financial-accounts/${a['id']}');load();
                    },icon:const Icon(Icons.archive_outlined),tooltip:'Deactivate'),
                ]),
                onTap:(){setState(()=>accountId=(a['id'] as num).toInt());load();},
              )).toList(),
            )),
          if(accounts.isNotEmpty)...[
            const SizedBox(height:18),
            LayoutBuilder(builder:(context,box){
              final selector=DropdownButtonFormField<int>(
                initialValue:accountId,
                isExpanded:true,
                decoration:InputDecoration(
                  labelText:'Statement account',
                  prefixIcon:Icon(Icons.account_balance_outlined)),
                items:accounts.where((a)=>a['is_active']!=false).map((a)=>DropdownMenuItem<int>(
                  value:(a['id'] as num).toInt(),
                  child:Text('${a['account_name']} • ${a['member']}',
                    maxLines:1,overflow:TextOverflow.ellipsis))).toList(),
                onChanged:(v){setState(()=>accountId=v);load();});
              final upload=FilledButton.icon(
                onPressed:uploading?null:uploadStatement,
                icon:uploading
                  ?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2,color:Colors.white))
                  :const Icon(Icons.upload_file_rounded),
                label:Text(uploading?'Importing...':'Upload statement'));
              if(box.maxWidth<560)return Column(
                crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  selector,const SizedBox(height:9),SizedBox(height:50,child:upload),
                ]);
              return Row(children:[
                Expanded(child:selector),const SizedBox(width:10),
                SizedBox(height:55,child:upload),
              ]);
            }),
            const SizedBox(height:8),
            const Text('Upload the file your bank provides: CSV, XLS, XLSX or text PDF. Nexus identifies the format automatically and checks duplicates, matches and transfers before anything is added.',
              style:TextStyle(fontSize:11,color:Color(0xFF687386))),
            const SizedBox(height:14),
            summaryCard(),
            const SizedBox(height:14),
            Row(children:[
              const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('Reconciliation review',style:TextStyle(fontSize:18,fontWeight:FontWeight.w900)),
                Text('Filter the queue and process similar transactions together.',
                  style:TextStyle(fontSize:11,color:Color(0xFF687386))),
              ])),
              Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
                Text('${transactions.length} shown',
                  style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                Text(
                  'Debits ${CurrencyState.symbol}${transactions.fold<double>(0,(s,x)=>s+(((x['debit'] as num?)??0).toDouble())).toStringAsFixed(0)}  •  Credits ${CurrencyState.symbol}${transactions.fold<double>(0,(s,x)=>s+(((x['credit'] as num?)??0).toDouble())).toStringAsFixed(0)}',
                  style:const TextStyle(fontWeight:FontWeight.w800,fontSize:12),
                ),
              ]),
            ]),
            const SizedBox(height:8),
            Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
              SizedBox(width:185,child:DropdownButtonFormField<String>(
                initialValue:status,
                decoration:InputDecoration(labelText:'Review status',isDense:true),
                items:const[
                  DropdownMenuItem(value:'all',child:Text('All statuses')),
                  DropdownMenuItem(value:'unmatched',child:Text('Needs review')),
                  DropdownMenuItem(value:'matched_expense',child:Text('Matched expense')),
                  DropdownMenuItem(value:'matched_income',child:Text('Matched income')),
                  DropdownMenuItem(value:'created_expense',child:Text('Expense created')),
                  DropdownMenuItem(value:'created_income',child:Text('Income created')),
                  DropdownMenuItem(value:'transfer_candidate',child:Text('Likely transfers')),
                  DropdownMenuItem(value:'transfer',child:Text('Transfers')),
                  DropdownMenuItem(value:'ignored',child:Text('Ignored')),
                ],
                onChanged:(v){
                  setState(()=>status=v??'all');
                  load(preserveScroll:true,showLoader:false);
                },
              )),
              SizedBox(width:165,child:DropdownButtonFormField<String>(
                initialValue:flow,
                decoration:InputDecoration(labelText:'Money flow',isDense:true),
                items:const[
                  DropdownMenuItem(value:'all',child:Text('Debit + Credit')),
                  DropdownMenuItem(value:'debit',child:Text('Debits only')),
                  DropdownMenuItem(value:'credit',child:Text('Credits only')),
                ],
                onChanged:(v){
                  setState(()=>flow=v??'all');
                  load(preserveScroll:true,showLoader:false);
                },
              )),
              SizedBox(width:130,child:TextField(
                controller:_minAmount,
                keyboardType:const TextInputType.numberWithOptions(decimal:true),
                decoration:InputDecoration(labelText:'Min ${CurrencyState.symbol}',isDense:true),
                onSubmitted:(_)=>load(preserveScroll:true,showLoader:false),
              )),
              SizedBox(width:130,child:TextField(
                controller:_maxAmount,
                keyboardType:const TextInputType.numberWithOptions(decimal:true),
                decoration:InputDecoration(labelText:'Max ${CurrencyState.symbol}',isDense:true),
                onSubmitted:(_)=>load(preserveScroll:true,showLoader:false),
              )),
              FilledButton.tonalIcon(
                onPressed:()=>load(preserveScroll:true,showLoader:false),
                icon:const Icon(Icons.filter_alt_outlined,size:16),
                label:const Text('Apply amount'),
              ),
              OutlinedButton.icon(
                onPressed:bulkIgnoreBelow,
                icon:const Icon(Icons.playlist_remove_rounded,size:16),
                label:const Text('Ignore small amounts'),
              ),
              OutlinedButton.icon(
                onPressed:(){
                  setState((){status='unmatched';flow='credit';});
                  load(preserveScroll:true,showLoader:false);
                },
                icon:const Icon(Icons.arrow_downward_rounded,size:16),
                label:const Text('Review income credits'),
              ),
              OutlinedButton.icon(
                onPressed:(){
                  setState((){status='unmatched';flow='debit';});
                  load(preserveScroll:true,showLoader:false);
                },
                icon:const Icon(Icons.arrow_upward_rounded,size:16),
                label:const Text('Review expense debits'),
              ),
              TextButton(
                onPressed:(){
                  setState((){
                    status='all';flow='all';
                    _minAmount.clear();_maxAmount.clear();
                  });
                  load(preserveScroll:true,showLoader:false);
                },
                child:const Text('Clear filters'),
              ),
            ]),
            const SizedBox(height:8),
            if(transactions.isEmpty)
              const Card(child:Padding(padding:EdgeInsets.all(20),child:Text('No transactions in this view. Upload a statement or change the status filter.')))
            else
              ...transactions.map((raw){
                final tx=Map<String,dynamic>.from(raw);
                final s='${tx['status']}';
                final debit=((tx['debit'] as num?)??0).toDouble();
                final credit=((tx['credit'] as num?)??0).toDouble();
                final isUnmatched=s=='unmatched';
                return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
                  Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    CircleAvatar(
                      backgroundColor:statusTone(s).withValues(alpha:.12),
                      foregroundColor:statusTone(s),
                      child:Icon(debit>0?Icons.arrow_upward_rounded:Icons.arrow_downward_rounded)),
                    const SizedBox(width:10),
                    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                      Text('${tx['description']}'.trim().isEmpty?'Bank transaction':'${tx['description']}',
                        maxLines:2,overflow:TextOverflow.ellipsis,
                        style:const TextStyle(fontWeight:FontWeight.w800)),
                      Text('${tx['txn_date']} • ${tx['account_name']}${'${tx['reference']}'.isEmpty?'':' • ${tx['reference']}'}',
                        style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                      const SizedBox(height:4),
                      Row(children:[
                        Chip(label:Text(statusLabel(s)),visualDensity:VisualDensity.compact),
                        if(s=='transfer' && '${tx['counterparty_account']}'.isNotEmpty)...[
                          const SizedBox(width:5),
                          Text('↔ ${tx['counterparty_account']}',style:const TextStyle(fontSize:11,color:nexusBlue)),
                        ],
                      ]),
                    ])),
                    Text(
                      debit>0?'− ${CurrencyState.symbol}${debit.toStringAsFixed(0)}':'+ ${CurrencyState.symbol}${credit.toStringAsFixed(0)}',
                      style:TextStyle(fontWeight:FontWeight.w900,fontSize:16,
                        color:debit>0?ink:Colors.green)),
                  ]),
                  if(isUnmatched || s=='transfer_candidate')...[
                    const SizedBox(height:8),
                    Align(alignment:Alignment.centerRight,child:Wrap(spacing:6,runSpacing:6,children:[
                      if(s=='transfer_candidate')FilledButton.icon(
                        onPressed:()=>markTransfer(tx),
                        icon:const Icon(Icons.swap_horiz_rounded,size:16),
                        label:const Text('Confirm transfer')),

                      if(isUnmatched && debit>0)OutlinedButton.icon(
                        onPressed:()=>createExpense(tx),icon:const Icon(Icons.receipt_long_outlined,size:16),label:const Text('Expense')),
                      if(isUnmatched && credit>0)OutlinedButton.icon(
                        onPressed:()=>createIncome(tx),icon:const Icon(Icons.add_card_rounded,size:16),label:const Text('Income')),
                      if(isUnmatched && credit>0)OutlinedButton.icon(
                        onPressed:()=>markLoanReceived(tx),icon:const Icon(Icons.account_balance_rounded,size:16),label:const Text('Loan')),
                      if(isUnmatched)OutlinedButton.icon(
                        onPressed:()=>markTransfer(tx),icon:const Icon(Icons.swap_horiz_rounded,size:16),label:const Text('Transfer')),
                      TextButton(
                        onPressed:()async{await Api.post('/statement-transactions/${tx['id']}/ignore',{});load(preserveScroll:true,showLoader:false);},
                        child:const Text('Ignore')),
                    ])),
                  ],
                ])));
              }),
            const SizedBox(height:14),
            if(imports.isNotEmpty)Card(child:ExpansionTile(
              leading:const Icon(Icons.history_rounded,color:nexusBlue),
              title:const Text('Import history',style:TextStyle(fontWeight:FontWeight.w800)),
              children:imports.take(20).map((x)=>ListTile(
                dense:true,
                title:Text('${x['file_name']}'),
                subtitle:Text('${x['imported_count']} imported • ${x['duplicate_count']} duplicates • ${x['matched_count']} matched'),
                trailing:Text('${x['created_at']}'.split('T').first),
              )).toList(),
            )),
          ],
                ],
              ),
            ),
          ),
        ),
    )));
}


class GoalsPage extends StatefulWidget{
  const GoalsPage({super.key});
  @override State<GoalsPage> createState()=>_GoalsPageState();
}
class _GoalsPageState extends State<GoalsPage>{
  List goals=[],members=[];
  Map<String,dynamic>? me,summary,allocation;
  final Map<int,TextEditingController> allocationControllers={};
  bool loading=true,savingAllocation=false;

  List<Map<String,dynamic>> get goalOwners{
    final byUser=<int,Map<String,dynamic>>{};
    for(final raw in members){
      final m=Map<String,dynamic>.from(raw);
      int? uid;
      if(m['account_type']=='login'){
        uid=(m['id'] as num?)?.toInt();
      }else if(m['account_type']=='family_member' && m['login_status']=='active'){
        uid=(m['linked_user_id'] as num?)?.toInt();
      }
      if(uid!=null)byUser[uid]={...m,'goal_user_id':uid};
    }
    return byUser.values.toList();
  }

  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final month=DateFormat('yyyy-MM').format(DateTime.now());
      final v=await Future.wait([
        Api.get('/goals'),
        Api.get('/goals-summary'),
        Api.get('/family/members'),
        Api.get('/me'),
        Api.get('/simple-allocation-summary?month=$month'),
      ]);
      if(mounted)setState((){
        goals=v[0];
        summary=Map<String,dynamic>.from(v[1]);
        members=v[2];
        me=Map<String,dynamic>.from(v[3]);
        allocation=Map<String,dynamic>.from(v[4]);
        final savedLines=List<Map<String,dynamic>>.from(
          (((allocation!['goal_allocations'] as List?)??[])
            .map((e)=>Map<String,dynamic>.from(e))));
        allocationControllers.clear();
        for(final raw in goals){
          final g=Map<String,dynamic>.from(raw);
          final gid=(g['id'] as num).toInt();
          final line=savedLines.firstWhere(
            (x)=>(x['goal_id'] as num?)?.toInt()==gid,
            orElse:()=>{'amount':0});
          allocationControllers[gid]=TextEditingController(
            text:((line['amount'] as num?)??0).toDouble()==0
              ?''
              :'${((line['amount'] as num?)??0).toStringAsFixed(0)}');
        }
        loading=false;
      });
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }

  @override void initState(){super.initState();load();}

  double _goalAllocationTotal(){
    return allocationControllers.values.fold<double>(
      0,(sum,c)=>sum+(double.tryParse(c.text.replaceAll(',','').trim())??0));
  }

  Future<void> saveGoalAllocation()async{
    if(allocation==null)return;
    final available=((allocation!['available_for_goals'] as num?)??0).toDouble();
    final total=_goalAllocationTotal();
    if(total>available+0.01){
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Goal allocation exceeds available fund by ${CurrencyState.symbol}${(total-available).toStringAsFixed(0)}')));
      return;
    }
    setState(()=>savingAllocation=true);
    try{
      final month=DateFormat('yyyy-MM').format(DateTime.now());
      final lines=<Map<String,dynamic>>[];
      for(final raw in goals){
        final g=Map<String,dynamic>.from(raw);
        final gid=(g['id'] as num).toInt();
        final amount=double.tryParse(allocationControllers[gid]?.text.replaceAll(',','').trim()??'')??0;
        if(amount>0)lines.add({'goal_id':gid,'amount':amount});
      }
      await Api.post('/simple-goal-allocation',{
        'month':month,'allocations':lines
      });
      await load();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Goal allocation saved')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>savingAllocation=false);
    }
  }

  Future<void> addSaving(Map<String,dynamic> goal)async{
    final amount=TextEditingController();
    final note=TextEditingController();
    DateTime when=DateTime.now();
    String source='Bank Transfer';
    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:Text('Save toward ${goal['title']}'),
        content:SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(
            'Suggested this month: ${CurrencyState.symbol}${((goal['monthly_required'] as num?)??0).toStringAsFixed(0)}',
            style:const TextStyle(fontWeight:FontWeight.w800,color:nexusBlue)),
          const SizedBox(height:10),
          TextField(
            controller:amount,
            autofocus:true,
            keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Amount saved',prefixText:'${CurrencyState.symbol}  ')),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            initialValue:source,
            decoration:InputDecoration(labelText:'Source'),
            items:['Bank Transfer','Savings Account','Investment','Cash','Other']
              .map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),
            onChanged:(v)=>setLocal(()=>source=v??'Bank Transfer')),
          const SizedBox(height:10),
          ListTile(
            contentPadding:EdgeInsets.zero,
            title:const Text('Saving date'),
            subtitle:Text(DateFormat('dd MMM yyyy').format(when)),
            trailing:const Icon(Icons.calendar_month_rounded),
            onTap:()async{
              final x=await showDatePicker(
                context:d,initialDate:when,
                firstDate:DateTime(DateTime.now().year-2),
                lastDate:DateTime.now());
              if(x!=null)setLocal(()=>when=x);
            },
          ),
          TextField(controller:note,decoration:InputDecoration(labelText:'Note (optional)')),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Record saving')),
        ],
      ),
    ));
    if(ok!=true)return;
    final value=double.tryParse(amount.text.replaceAll(',','').trim());
    if(value==null || value<=0)return;
    await Api.post('/goals/${goal['id']}/contributions',{
      'amount':value,
      'contribution_date':DateFormat('yyyy-MM-dd').format(when),
      'source':source,
      'note':note.text.trim()
    });
    await load();
  }

  Future<void> editGoal({Map<String,dynamic>? initial})async{
    final title=TextEditingController(text:'${initial?['title']??''}');
    final target=TextEditingController(text:initial==null?'':'${initial['target_amount']}');
    final saved=TextEditingController(text:initial==null?'0':'${initial['current_saved']}');
    final note=TextEditingController(text:'${initial?['note']??''}');
    const types=['Emergency Fund','Education','Home','Vehicle','Travel','Retirement','Medical','Wedding','Investment','Other'];
    String type='${initial?['goal_type']??'Emergency Fund'}';
    if(!types.contains(type))type='Other';
    String priority='${initial?['priority']??'medium'}';
    DateTime? targetDate=initial?['target_date']==null?null:DateTime.tryParse('${initial?['target_date']}');
    int? ownerId=(initial?['member_id'] as num?)?.toInt() ?? (me?['id'] as num?)?.toInt();
    final ownerIds=goalOwners.map<int>((x)=>(x['goal_user_id'] as num).toInt()).toSet();
    if(ownerId!=null && !ownerIds.contains(ownerId))ownerId=ownerIds.isNotEmpty?ownerIds.first:null;

    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal)=>AlertDialog(
        title:Text(initial==null?'Add family goal':'Edit goal'),
        content:SizedBox(width:500,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          TextField(controller:title,autofocus:true,decoration:InputDecoration(labelText:'Goal name',hintText:'Emergency fund / Anjali education')),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(
            initialValue:type,decoration:InputDecoration(labelText:'Goal type'),
            items:types.map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),
            onChanged:(v)=>setLocal(()=>type=v??'Other')),
          const SizedBox(height:10),
          if(me?['is_admin']==true)DropdownButtonFormField<int>(
            initialValue:ownerId,decoration:InputDecoration(labelText:'Goal owner'),
            items:goalOwners.map((x)=>DropdownMenuItem<int>(
              value:(x['goal_user_id'] as num).toInt(),child:Text('${x['name']}'))).toList(),
            onChanged:(v)=>setLocal(()=>ownerId=v)),
          if(me?['is_admin']==true)const SizedBox(height:10),
          TextField(controller:target,keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Target amount',prefixText:'${CurrencyState.symbol}  ')),
          const SizedBox(height:10),
          TextField(controller:saved,keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:'Already saved',prefixText:'${CurrencyState.symbol}  ')),
          const SizedBox(height:10),
          ListTile(
            contentPadding:EdgeInsets.zero,
            title:const Text('Target date'),
            subtitle:Text(targetDate==null?'No target date':DateFormat('dd MMM yyyy').format(targetDate!)),
            trailing:const Icon(Icons.calendar_month_rounded),
            onTap:()async{
              final d2=await showDatePicker(
                context:d,
                initialDate:targetDate??DateTime.now().add(const Duration(days:365)),
                firstDate:DateTime.now(),
                lastDate:DateTime(DateTime.now().year+30),
              );
              if(d2!=null)setLocal(()=>targetDate=d2);
            },
          ),
          const SizedBox(height:8),
          DropdownButtonFormField<String>(
            initialValue:priority,decoration:InputDecoration(labelText:'Priority'),
            items:const[
              DropdownMenuItem(value:'high',child:Text('High')),
              DropdownMenuItem(value:'medium',child:Text('Medium')),
              DropdownMenuItem(value:'low',child:Text('Low')),
            ],
            onChanged:(v)=>setLocal(()=>priority=v??'medium')),
          const SizedBox(height:10),
          TextField(controller:note,maxLines:2,decoration:InputDecoration(labelText:'Note (optional)')),
        ]))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(d,true),child:Text(initial==null?'Save goal':'Update goal')),
        ],
      ),
    ));

    if(ok!=true || title.text.trim().isEmpty || ownerId==null)return;
    final targetValue=double.tryParse(target.text.replaceAll(',','').trim());
    final savedValue=double.tryParse(saved.text.replaceAll(',','').trim())??0;
    if(targetValue==null || targetValue<=0)return;

    final body={
      'title':title.text.trim(),'goal_type':type,'target_amount':targetValue,
      'current_saved':savedValue,'target_date':targetDate==null?null:DateFormat('yyyy-MM-dd').format(targetDate!),
      'priority':priority,'note':note.text.trim(),'user_id':ownerId
    };
    if(initial==null)await Api.post('/goals',body);
    else await Api.put('/goals/${initial['id']}',body);
    await load();
  }

  Widget metric(String label,String value,IconData icon)=>Container(
    width:double.infinity,padding:const EdgeInsets.all(12),
    decoration:BoxDecoration(color:const Color(0xFFF6F8FC),borderRadius:BorderRadius.circular(12)),
    child:Row(children:[
      Icon(icon,color:nexusBlue,size:18),const SizedBox(width:8),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF687386))),
        Text(value,style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
      ])),
    ]),
  );

  @override Widget build(BuildContext c){
    final s=summary??{};
    return Scaffold(
      appBar:AppBar(
        title:const Text('Goals',style:TextStyle(fontWeight:FontWeight.w900)),
        actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh_rounded),tooltip:'Refresh')],
      ),
      bottomNavigationBar:const AppBottomNav(selectedIndex:4),
      floatingActionButton:FloatingActionButton.extended(
        onPressed:()=>editGoal(),icon:const Icon(Icons.add_rounded),label:const Text('Add goal')),
      body:loading?const Center(child:CircularProgressIndicator()):
      Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1000),child:
        ListView(padding:const EdgeInsets.fromLTRB(18,8,18,110),children:[
          const Text('Family goals',style:TextStyle(fontSize:24,fontWeight:FontWeight.w900)),
          const SizedBox(height:3),
          const Text('Nexus shows the amount still required and the monthly saving needed to stay on track.',
            style:TextStyle(color:Color(0xFF687386))),
          const SizedBox(height:14),
          Card(child:Padding(
            padding:const EdgeInsets.all(12),
            child:LayoutBuilder(builder:(context,box){
              final w=(box.maxWidth-8)/2;
              return Wrap(spacing:8,runSpacing:8,children:[
                SizedBox(width:w,child:metric('Goals','${s['goal_count']??0}',Icons.flag_outlined)),
                SizedBox(width:w,child:metric('Target',CurrencyState.money(s['target_total']),Icons.track_changes_rounded)),
                SizedBox(width:w,child:metric('Saved',CurrencyState.money(s['saved_total']),Icons.savings_outlined)),
                SizedBox(width:w,child:metric('Monthly needed',CurrencyState.money(s['monthly_required_total']),Icons.calendar_month_outlined)),
              ]);
            }),
          )),
          const SizedBox(height:12),
          if(goals.isNotEmpty && allocation!=null)
            Card(child:Padding(
              padding:const EdgeInsets.all(12),
              child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                LayoutBuilder(builder:(context,box){
                  final balance='Balance ${CurrencyState.money(max(
                    ((allocation!['available_for_goals'] as num?)??0).toDouble()-_goalAllocationTotal(),0))}';
                  final heading=Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    const Icon(Icons.account_balance_wallet_outlined,color:nexusBlue),
                    const SizedBox(width:8),
                    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                      const Text('Allocate this month’s goal fund',
                        style:TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
                      Text('Available ${CurrencyState.money(allocation!['available_for_goals'])}',
                        style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                    ])),
                  ]);
                  if(box.maxWidth<520)return Column(
                    crossAxisAlignment:CrossAxisAlignment.start,children:[
                      heading,const SizedBox(height:5),
                      Text(balance,style:const TextStyle(fontWeight:FontWeight.w900,color:nexusBlue)),
                    ]);
                  return Row(children:[
                    Expanded(child:heading),
                    Text(balance,style:const TextStyle(fontWeight:FontWeight.w900,color:nexusBlue)),
                  ]);
                }),
                const SizedBox(height:8),
                ...goals.map((raw){
                  final g=Map<String,dynamic>.from(raw);
                  final gid=(g['id'] as num).toInt();
                  return Padding(
                    padding:const EdgeInsets.only(bottom:10),
                    child:LayoutBuilder(builder:(context,box){
                      final mobile=box.maxWidth<520;
                      final label=Column(
                        crossAxisAlignment:CrossAxisAlignment.start,children:[
                          Text('${g['title']}',style:const TextStyle(fontWeight:FontWeight.w800)),
                          Text('${g['member']} • saved ${CurrencyState.money(g['current_saved'])}',
                            style:const TextStyle(fontSize:10,color:Color(0xFF687386))),
                        ]);
                      final field=TextField(
                        controller:allocationControllers[gid],
                        keyboardType:const TextInputType.numberWithOptions(decimal:true),
                        onChanged:(_)=>setState((){}),
                        decoration:InputDecoration(
                          isDense:true,labelText:'Allocate',prefixText:'${CurrencyState.symbol}  '));
                      if(mobile)return Column(
                        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                          label,const SizedBox(height:7),field,
                        ]);
                      return Row(children:[
                        Expanded(flex:4,child:label),
                        const SizedBox(width:10),
                        SizedBox(width:155,child:field),
                      ]);
                    }),
                  );
                }),
                const Divider(),
                Row(children:[
                  Expanded(child:Text(
                    'Total ${CurrencyState.symbol}${_goalAllocationTotal().toStringAsFixed(0)}',
                    style:const TextStyle(fontWeight:FontWeight.w900))),
                  FilledButton.icon(
                    onPressed:savingAllocation?null:saveGoalAllocation,
                    icon:const Icon(Icons.check_rounded,size:18),
                    label:Text(savingAllocation?'Saving...':'Save allocation')),
                ]),
              ]),
            )),
          if(goals.isNotEmpty)const SizedBox(height:12),
          if(goals.isEmpty)
            const Card(child:Padding(padding:EdgeInsets.all(24),child:Column(children:[
              Icon(Icons.flag_outlined,size:38,color:nexusBlue),
              SizedBox(height:8),
              Text('No goals yet',style:TextStyle(fontWeight:FontWeight.w800)),
              SizedBox(height:4),
              Text('Add an emergency fund, education, home, travel or retirement goal.',
                textAlign:TextAlign.center,style:TextStyle(color:Color(0xFF687386))),
            ])))
          else
            ...goals.map((raw){
              final g=Map<String,dynamic>.from(raw);
              final progress=((g['progress_pct'] as num?)??0).toDouble().clamp(0,100).toDouble();
              final monthly=(g['monthly_required'] as num?)?.toDouble();
              final remaining=((g['remaining'] as num?)??0).toDouble();
              return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[
                  CircleAvatar(backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,
                    child:const Icon(Icons.flag_rounded)),
                  const SizedBox(width:10),
                  Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Text('${g['title']}',style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
                    Text('${g['member']} • ${g['goal_type']} • ${g['priority']} priority',
                      style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                  ])),
                  PopupMenuButton<String>(
                    onSelected:(v)async{
                      if(v=='edit')await editGoal(initial:g);
                      if(v=='delete'){
                        await Api.delete('/goals/${g['id']}');await load();
                      }
                    },
                    itemBuilder:(_)=>const[
                      PopupMenuItem(value:'edit',child:Text('Edit')),
                      PopupMenuItem(value:'delete',child:Text('Remove')),
                    ],
                  ),
                ]),
                const SizedBox(height:12),
                ClipRRect(borderRadius:BorderRadius.circular(8),child:LinearProgressIndicator(
                  value:progress/100,minHeight:9,backgroundColor:const Color(0xFFE8EDF5))),
                const SizedBox(height:7),
                Row(children:[
                  Text('${progress.toStringAsFixed(0)}% saved',style:const TextStyle(fontWeight:FontWeight.w800,fontSize:12)),
                  const Spacer(),
                  Text('${CurrencyState.symbol}${((g['current_saved'] as num?)??0).toStringAsFixed(0)} / ${CurrencyState.symbol}${((g['target_amount'] as num?)??0).toStringAsFixed(0)}',
                    style:const TextStyle(fontWeight:FontWeight.w800,fontSize:12)),
                ]),
                const SizedBox(height:10),
                Wrap(spacing:8,runSpacing:8,children:[
                  Chip(label:Text('${CurrencyState.symbol}${remaining.toStringAsFixed(0)} remaining')),
                  if(g['target_date']!=null)Chip(label:Text('Target ${DateFormat('dd MMM yyyy').format(DateTime.parse('${g['target_date']}'))}')),
                  if(monthly!=null)Chip(label:Text('Need ${CurrencyState.symbol}${monthly.toStringAsFixed(0)}/month')),
                  Chip(label:Text('Saved this month ${CurrencyState.symbol}${((g['saved_this_month'] as num?)??0).toStringAsFixed(0)}')),
                ]),
                if(monthly!=null)...[
                  const SizedBox(height:8),
                  LinearProgressIndicator(
                    value:monthly<=0?1:((((g['saved_this_month'] as num?)??0).toDouble()/monthly).clamp(0,1)),
                    minHeight:7,
                    borderRadius:BorderRadius.circular(8),
                  ),
                  const SizedBox(height:5),
                  Text(
                    ((g['saved_this_month'] as num?)??0).toDouble()>=monthly
                      ?'Monthly saving target achieved'
                      :'${CurrencyState.symbol}${(monthly-((g['saved_this_month'] as num?)??0).toDouble()).clamp(0,double.infinity).toStringAsFixed(0)} still to save this month',
                    style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700,color:Color(0xFF687386))),
                ],
                const SizedBox(height:10),
                Align(
                  alignment:Alignment.centerRight,
                  child:FilledButton.icon(
                    onPressed:()=>addSaving(g),
                    icon:const Icon(Icons.savings_outlined,size:17),
                    label:const Text('Save toward goal'),
                  ),
                ),
                if('${g['note']??''}'.trim().isNotEmpty)...[
                  const SizedBox(height:8),
                  Text('${g['note']}',style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                ],
              ])));
            }),
        ]),
      )),
    );
  }
}


class MonthlyReportPage extends StatefulWidget{
  const MonthlyReportPage({super.key});
  @override State<MonthlyReportPage> createState()=>_MonthlyReportPageState();
}
class _MonthlyReportPageState extends State<MonthlyReportPage>{
  DateTime month=DateTime(DateTime.now().year,DateTime.now().month,1);
  Map<String,dynamic>? summary,me;
  bool loading=true,downloading=false,savingPlan=false;

  String get monthKey=>DateFormat('yyyy-MM').format(month);
  String get monthLabel=>DateFormat('MMMM yyyy').format(month);

  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final v=await Future.wait([
        Api.get('/monthly-financial-summary?month=$monthKey'),
        Api.get('/me'),
      ]);
      if(mounted)setState((){
        summary=Map<String,dynamic>.from(v[0]);
        me=Map<String,dynamic>.from(v[1]);
        loading=false;
      });
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }

  @override void initState(){super.initState();load();}

  void shiftMonth(int delta){
    final next=DateTime(month.year,month.month+delta,1);
    final current=DateTime(DateTime.now().year,DateTime.now().month,1);
    if(next.isAfter(current))return;
    setState(()=>month=next);
    load();
  }

  String money(dynamic v)=>CurrencyState.money(v);

  Widget stat(String label,dynamic value,IconData icon,{String? subtitle}){
    return Container(
      width:double.infinity,
      padding:const EdgeInsets.all(12),
      decoration:BoxDecoration(
        color:const Color(0xFFF6F8FC),
        borderRadius:BorderRadius.circular(12),
        border:Border.all(color:const Color(0xFFE4E9F1)),
      ),
      child:Row(children:[
        Icon(icon,color:nexusBlue,size:19),
        const SizedBox(width:8),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(label,style:const TextStyle(fontSize:10,color:Color(0xFF687386),fontWeight:FontWeight.w700)),
          Text('$value',maxLines:1,overflow:TextOverflow.ellipsis,
            style:const TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
          if(subtitle!=null)Text(subtitle,style:const TextStyle(fontSize:9.5,color:Color(0xFF687386))),
        ])),
      ]),
    );
  }

  Future<void> downloadPdf()async{
    if(!PlanState.allows(NexusPlan.ai)){
      await Navigator.push(context,MaterialPageRoute(builder:(_)=>const PremiumPreviewPage(
        title:'AI Monthly Report Download',
        description:'Upgrade to AI to download the monthly PDF report directly.',
        requiredPlan:NexusPlan.ai)));
      return;
    }
    setState(()=>downloading=true);
    try{
      final bytes=await Api.downloadBytes('/monthly-report.pdf?month=$monthKey&currency_code=${CurrencyState.code}');
      await LocalFileBridge.savePdf('nexus-family-report-$monthKey.pdf',bytes);
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Monthly PDF report saved')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>downloading=false);
    }
  }

  Future<void> savePlan({
    required List<Map<String,dynamic>> goalAllocations,
    required double investments,
    required String status,
  })async{
    setState(()=>savingPlan=true);
    try{
      final r=await Api.post('/surplus-allocation',{
        'month':monthKey,
        'investments':investments,
        'goal_allocations':goalAllocations.map((g)=>{
          'goal_id':g['goal_id'],
          'amount':((g['amount'] as num?)??0).toDouble(),
        }).toList(),
        'status':status,
        'note':''
      });
      await load();
      if(mounted){
        final unallocated=((r['unallocated'] as num?)??0).toDouble();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text(
            status=='skipped'
              ?'Allocation skipped for this month'
              :'Plan saved • ${CurrencyState.symbol}${unallocated.toStringAsFixed(0)} remains unallocated'
          )));
      }
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>savingPlan=false);
    }
  }

  Future<void> approveSuggested()async{
    final a=Map<String,dynamic>.from(summary?['suggested_allocation']??{});
    final goalLines=List<Map<String,dynamic>>.from(
      ((a['goal_allocations'] as List?)??[]).map((e)=>Map<String,dynamic>.from(e)));
    await savePlan(
      goalAllocations:goalLines,
      investments:((a['investments'] as num?)??0).toDouble(),
      status:'approved',
    );
  }

  Future<void> adjustPlan()async{
    final a=Map<String,dynamic>.from(summary?['suggested_allocation']??{});
    final approved=summary?['approved_allocation']==null
      ?null:Map<String,dynamic>.from(summary!['approved_allocation']);
    final safe=((summary?['safe_before_plan'] as num?)??0).toDouble();
    final protectedLiquidity=((summary?['liquidity_buffer'] as num?)??0).toDouble();
    final protectedTax=((summary?['tax_reserve'] as num?)??0).toDouble();

    final sourceGoalLines=approved==null
      ?((a['goal_allocations'] as List?)??[])
      :((approved['goal_allocations'] as List?)??[]);
    final suggestedGoals=List<Map<String,dynamic>>.from(
      sourceGoalLines.map((e)=>Map<String,dynamic>.from(e)));

    // Include active goals even if the engine suggested zero, so the user can manually allocate to any goal.
    final activeGoals=List<Map<String,dynamic>>.from(
      (((summary?['goals'] as List?)??[]).map((e)=>Map<String,dynamic>.from(e))));

    final controllers=<int,TextEditingController>{};
    for(final g in activeGoals){
      final gid=(g['id'] as num).toInt();
      final suggested=suggestedGoals.firstWhere(
        (x)=>(x['goal_id'] as num?)?.toInt()==gid,
        orElse:()=>{'amount':0});
      controllers[gid]=TextEditingController(
        text:'${((suggested['amount'] as num?)??0).toStringAsFixed(0)}');
    }
    final investments=TextEditingController(
      text:'${(((approved?['investments']??a['investments']) as num?)??0).toStringAsFixed(0)}');

    double parse(TextEditingController c)=>double.tryParse(c.text.replaceAll(',','').trim())??0;

    final ok=await showDialog<bool>(context:context,builder:(d)=>StatefulBuilder(
      builder:(d,setLocal){
        final goalTotal=controllers.values.fold<double>(0,(s,c)=>s+parse(c));
        final inv=parse(investments);
        final total=goalTotal+inv;
        final remaining=safe-total;
        return AlertDialog(
          title:const Text('Adjust surplus allocation'),
          content:SizedBox(width:560,child:SingleChildScrollView(child:Column(
            mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('Safe to allocate: ${CurrencyState.symbol}${safe.toStringAsFixed(0)}',
                style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900,color:nexusBlue)),
              const SizedBox(height:5),
              Text(
                'Already protected: ${CurrencyState.symbol}${protectedLiquidity.toStringAsFixed(0)} liquidity'
                '${protectedTax>0?' + ${CurrencyState.symbol}${protectedTax.toStringAsFixed(0)} tax reserve':''}. '
                'These amounts are not counted again below.',
                style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
              const SizedBox(height:12),
              const Text('Allocate to individual goals',
                style:TextStyle(fontWeight:FontWeight.w900)),
              const SizedBox(height:6),
              if(activeGoals.isEmpty)
                const Text('No active goals.',style:TextStyle(color:Color(0xFF687386)))
              else
                ...activeGoals.map((g){
                  final gid=(g['id'] as num).toInt();
                  return Padding(
                    padding:const EdgeInsets.only(bottom:8),
                    child:TextField(
                      controller:controllers[gid],
                      keyboardType:const TextInputType.numberWithOptions(decimal:true),
                      onChanged:(_)=>setLocal((){}),
                      decoration:InputDecoration(
                        labelText:'${g['title']} • ${g['member']}',
                        helperText:'${g['priority']} priority • remaining ${CurrencyState.symbol}${((g['remaining'] as num?)??0).toStringAsFixed(0)}',
                        prefixText:'${CurrencyState.symbol}  ',
                      ),
                    ),
                  );
                }),
              const SizedBox(height:4),
              TextField(
                controller:investments,
                keyboardType:const TextInputType.numberWithOptions(decimal:true),
                onChanged:(_)=>setLocal((){}),
                decoration:InputDecoration(
                  labelText:'Investments',
                  prefixText:'${CurrencyState.symbol}  ',
                ),
              ),
              const SizedBox(height:12),
              Container(
                padding:const EdgeInsets.all(10),
                decoration:BoxDecoration(
                  color:remaining<0?const Color(0xFFFFEBEE):const Color(0xFFF6F8FC),
                  borderRadius:BorderRadius.circular(10)),
                child:Row(children:[
                  Expanded(child:Text(
                    'Allocated ${CurrencyState.symbol}${total.toStringAsFixed(0)}',
                    style:const TextStyle(fontWeight:FontWeight.w800))),
                  Text(
                    remaining>=0
                      ?'Unallocated ${CurrencyState.symbol}${remaining.toStringAsFixed(0)}'
                      :'Over by ${CurrencyState.symbol}${(-remaining).toStringAsFixed(0)}',
                    style:TextStyle(
                      fontWeight:FontWeight.w900,
                      color:remaining<0?Colors.red:nexusBlue)),
                ]),
              ),
            ],
          ))),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
            FilledButton(
              onPressed:remaining<-0.01?null:()=>Navigator.pop(d,true),
              child:const Text('Approve adjusted plan')),
          ],
        );
      },
    ));
    if(ok!=true)return;

    final lines=<Map<String,dynamic>>[];
    for(final g in activeGoals){
      final gid=(g['id'] as num).toInt();
      final amount=parse(controllers[gid]!);
      if(amount>0)lines.add({
        'goal_id':gid,
        'title':g['title'],
        'member':g['member'],
        'priority':g['priority'],
        'amount':amount,
      });
    }
    await savePlan(
      goalAllocations:lines,
      investments:parse(investments),
      status:'adjusted',
    );
  }

  Widget allocationCard(){
    final s=summary!;
    final approved=s['approved_allocation']==null
      ?null:Map<String,dynamic>.from(s['approved_allocation']);
    final goals=((approved?['goals'] as num?)??0).toDouble();
    final investments=((approved?['investments'] as num?)??0).toDouble();
    final balance=((s['safe_to_allocate'] as num?)??0).toDouble();

    return Card(child:Padding(
      padding:const EdgeInsets.all(14),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Row(children:[
          Icon(Icons.account_balance_wallet_outlined,color:nexusBlue),
          SizedBox(width:8),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Allocate this month’s surplus',
              style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
            Text('Choose goals first, then split the remaining investment fund in one screen.',
              style:TextStyle(fontSize:10.5,color:Color(0xFF687386))),
          ])),
        ]),
        const SizedBox(height:12),
        Row(children:[
          Expanded(child:_MiniMoney('Goals',goals,Icons.flag_outlined)),
          const SizedBox(width:8),
          Expanded(child:_MiniMoney('Investments',investments,Icons.show_chart_rounded)),
          const SizedBox(width:8),
          Expanded(child:_MiniMoney('Balance',balance,Icons.savings_outlined)),
        ]),
        const SizedBox(height:10),
        Row(children:[
          Expanded(child:OutlinedButton.icon(
            onPressed:()=>Navigator.push(
              context,MaterialPageRoute(builder:(_)=>const GoalsPage())).then((_)=>load()),
            icon:const Icon(Icons.flag_outlined),
            label:Text(goals>0?'Review goals':'Allocate goals'))),
          const SizedBox(width:8),
          Expanded(child:FilledButton.tonalIcon(
            onPressed:()=>Navigator.push(
              context,MaterialPageRoute(builder:(_)=>const InvestmentsPage())).then((_)=>load()),
            icon:const Icon(Icons.show_chart_rounded),
            label:Text(investments>0?'Review investments':'Allocate investments'))),
        ]),
      ]),
    ));
  }


  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(
      title:const Text('Monthly Report',style:TextStyle(fontWeight:FontWeight.w900)),
      actions:[
        IconButton(
          onPressed:downloadPdf,
          tooltip:'Download PDF',
          icon:downloading
            ?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2))
            :const Icon(Icons.picture_as_pdf_outlined)),
      ],
    ),
    bottomNavigationBar:const AppBottomNav(selectedIndex:4),
    body:loading
      ?const Center(child:CircularProgressIndicator())
      :summary==null
        ?const Center(child:Text('No monthly summary available'))
        :Center(child:ConstrainedBox(
          constraints:const BoxConstraints(maxWidth:950),
          child:ListView(
            padding:const EdgeInsets.fromLTRB(18,8,18,100),
            children:[
              Row(children:[
                IconButton(onPressed:()=>shiftMonth(-1),icon:const Icon(Icons.chevron_left_rounded)),
                Expanded(child:Text(monthLabel,textAlign:TextAlign.center,
                  style:const TextStyle(fontSize:21,fontWeight:FontWeight.w900))),
                IconButton(
                  onPressed:DateTime(month.year,month.month+1,1).isAfter(
                    DateTime(DateTime.now().year,DateTime.now().month,1))
                    ?null:()=>shiftMonth(1),
                  icon:const Icon(Icons.chevron_right_rounded)),
              ]),
              const SizedBox(height:8),

              // Executive summary only: four numbers answer the questions users actually ask.
              Card(child:Padding(
                padding:const EdgeInsets.all(12),
                child:LayoutBuilder(builder:(context,box){
                  final w=(box.maxWidth-8)/2;
                  return Wrap(spacing:8,runSpacing:8,children:[
                    SizedBox(width:w,child:stat('Income',money(summary!['income']),Icons.account_balance_wallet_outlined)),
                    SizedBox(width:w,child:stat(
                      'Spent + committed',
                      money(
                        ((summary!['expenses'] as num?)??0) +
                        ((summary!['pending_commitments'] as num?)??0) +
                        ((summary!['tax_reserve'] as num?)??0)),
                      Icons.receipt_long_outlined)),
                    SizedBox(width:w,child:stat('True surplus',money(summary!['true_surplus']),Icons.savings_outlined)),
                    SizedBox(width:w,child:stat('Free after plan',money(summary!['safe_to_allocate']),Icons.auto_awesome_rounded)),
                  ]);
                }),
              )),
              const SizedBox(height:10),

              allocationCard(),
              const SizedBox(height:10),

              Card(child:ExpansionTile(
                leading:const Icon(Icons.calculate_outlined,color:nexusBlue),
                title:const Text('How this month is calculated',
                  style:TextStyle(fontWeight:FontWeight.w800)),
                subtitle:const Text('Open only when you want the detailed bridge.'),
                childrenPadding:const EdgeInsets.fromLTRB(14,0,14,12),
                children:[
                  _simpleReportRow('Income',money(summary!['income'])),
                  _simpleReportRow('Expenses','− ${money(summary!['expenses'])}'),
                  _simpleReportRow('Pending commitments','− ${money(summary!['pending_commitments'])}'),
                  _simpleReportRow(
                    'Tax provision',
                    summary!['tax_provision_configured']==true
                      ?'− ${money(summary!['tax_reserve'])}'
                      :'Not configured'),
                  const Divider(),
                  _simpleReportRow('True surplus',money(summary!['true_surplus']),bold:true),
                  _simpleReportRow('Liquidity protected','− ${money(summary!['liquidity_buffer'])}'),
                  _simpleReportRow('Available before money plan',money(summary!['safe_before_plan'])),
                  if(((summary!['plan_committed_total'] as num?)??0)>0)
                    _simpleReportRow('Already assigned in money plan','− ${money(summary!['plan_committed_total'])}'),
                  const Divider(),
                  _simpleReportRow('Still unallocated',money(summary!['safe_to_allocate']),bold:true),
                  if(summary!['tax_provision_configured']!=true)
                    Align(
                      alignment:Alignment.centerLeft,
                      child:TextButton.icon(
                        onPressed:()=>Navigator.push(
                          c,MaterialPageRoute(builder:(_)=>const TaxCenterPage())).then((_)=>load()),
                        icon:const Icon(Icons.receipt_long_outlined,size:17),
                        label:const Text('Set tax provision'))),
                ],
              )),

              const SizedBox(height:10),
              Row(children:[
                Expanded(child:Card(child:ExpansionTile(
                  leading:const Icon(Icons.pie_chart_outline_rounded,color:nexusBlue),
                  title:const Text('Spending',style:TextStyle(fontWeight:FontWeight.w800)),
                  subtitle:Text('${(summary!['expense_by_category'] as List?)?.length??0} categories'),
                  children:[
                    ...List<Map<String,dynamic>>.from(
                      ((summary!['expense_by_category'] as List?)??[])
                        .map((e)=>Map<String,dynamic>.from(e))).take(8).map((x)=>ListTile(
                          dense:true,
                          title:Text('${x['category']}'),
                          trailing:Text(money(x['amount']),style:const TextStyle(fontWeight:FontWeight.w800)),
                        )),
                  ],
                ))),
              ]),
              const SizedBox(height:10),
              Card(child:ExpansionTile(
                leading:const Icon(Icons.flag_outlined,color:nexusBlue),
                title:const Text('Goals',style:TextStyle(fontWeight:FontWeight.w800)),
                subtitle:Text('${CurrencyState.money(summary!['goal_allocated_this_month'])} allocated this month'),
                children:[
                  ...List<Map<String,dynamic>>.from(
                    ((summary!['goals'] as List?)??[])
                      .map((e)=>Map<String,dynamic>.from(e))).take(10).map((g)=>ListTile(
                        dense:true,
                        title:Text('${g['title']}'),
                        subtitle:Text('${g['member']} • ${((g['progress_pct'] as num?)??0).toStringAsFixed(0)}% funded'),
                        trailing:Text(
                          CurrencyState.money(g['allocated_this_month']),
                          style:const TextStyle(fontWeight:FontWeight.w800)),
                      )),
                ],
              )),
              const SizedBox(height:12),
              FilledButton.icon(
                onPressed:downloading?null:downloadPdf,
                icon:const Icon(Icons.picture_as_pdf_outlined),
                label:Text(
                  !PlanState.allows(NexusPlan.ai)
                    ?'Subscribe to AI for PDF'
                    :downloading?'Generating...':'Download PDF')),
            ],
          ),
        )),
  );

  Widget _simpleReportRow(String label,String value,{bool bold=false})=>Padding(
    padding:const EdgeInsets.symmetric(vertical:5),
    child:Row(children:[
      Expanded(child:Text(label,style:TextStyle(
        fontWeight:bold?FontWeight.w900:FontWeight.w500))),
      Text(value,style:TextStyle(
        fontWeight:bold?FontWeight.w900:FontWeight.w700,
        color:bold?nexusBlue:ink)),
    ]),
  );

}


class IncomeReconciliationPage extends StatefulWidget{
  const IncomeReconciliationPage({super.key});
  @override State<IncomeReconciliationPage> createState()=>_IncomeReconciliationPageState();
}
class _IncomeReconciliationPageState extends State<IncomeReconciliationPage>{
  Map<String,dynamic>? summary;
  List credits=[];
  bool loading=true;
  String month=DateFormat('yyyy-MM').format(DateTime.now());

  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final v=await Future.wait([
        Api.get('/income-reconciliation-summary?month=$month'),
        Api.get('/statement-transactions?flow=credit&limit=500'),
      ]);
      if(mounted)setState((){
        summary=Map<String,dynamic>.from(v[0]);
        credits=List.from(v[1]).where((x)=>'${x['txn_date']}'.startsWith(month)).toList();
        loading=false;
      });
    }catch(e){
      if(mounted){setState(()=>loading=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    }
  }
  @override void initState(){super.initState();load();}

  String money(dynamic v)=>CurrencyState.money(v);

  Future<void> matchIncome(Map<String,dynamic> tx)async{
    final rows=await Api.get('/statement-transactions/${tx['id']}/income-match-candidates');
    if(!mounted)return;
    if(rows.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No close manual-income match found. Use Add as new income if this is genuine income.')));
      return;
    }
    final selected=await showDialog<Map<String,dynamic>>(context:context,builder:(d)=>AlertDialog(
      title:const Text('Match bank credit to existing income'),
      content:SizedBox(width:560,child:ListView(
        shrinkWrap:true,
        children:rows.map<Widget>((x)=>ListTile(
          leading:Icon(x['exact_amount']==true?Icons.check_circle_outline:Icons.link_outlined,color:nexusBlue),
          title:Text('${x['source_name']} • ${money(x['amount'])}',style:const TextStyle(fontWeight:FontWeight.w800)),
          subtitle:Text('${x['member']} • ${x['income_type']} • ${x['income_date']} • ${x['days_apart']} day(s) apart'),
          onTap:()=>Navigator.pop(d,Map<String,dynamic>.from(x)),
        )).toList(),
      )),
      actions:[TextButton(onPressed:()=>Navigator.pop(d),child:const Text('Cancel'))],
    ));
    if(selected==null)return;
    await Api.post('/statement-transactions/${tx['id']}/match-income/${selected['id']}',{});
    await load();
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Income Reconciliation',style:TextStyle(fontWeight:FontWeight.w900))),
    bottomNavigationBar:const AppBottomNav(selectedIndex:4),
    body:loading?const Center(child:CircularProgressIndicator()):
    Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1000),child:
      ListView(padding:const EdgeInsets.fromLTRB(18,10,18,100),children:[
        const Text('One income, one recognition',style:TextStyle(fontSize:24,fontWeight:FontWeight.w900)),
        const SizedBox(height:4),
        const Text('Bank credits can confirm a manual income entry instead of creating a duplicate.',
          style:TextStyle(color:Color(0xFF687386))),
        const SizedBox(height:12),
        if(summary!=null)Card(child:Padding(padding:const EdgeInsets.all(12),child:Wrap(spacing:8,runSpacing:8,children:[
          Chip(label:Text('Recognized ${money(summary!['recognized_income'])}')),
          Chip(label:Text('Bank credits ${money(summary!['bank_credits'])}')),
          Chip(label:Text('Matched ${money(summary!['matched_existing'])}')),
          Chip(label:Text('Created from bank ${money(summary!['created_from_bank'])}')),
          Chip(label:Text('Excluded ${money(summary!['excluded_credits'])}')),
          Chip(label:Text('Needs review ${money(summary!['unmatched_bank_credits'])}')),
        ]))),
        const SizedBox(height:14),
        const Text('Bank credits',style:TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
        const SizedBox(height:7),
        if(credits.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No imported bank credits for this month.'))),
        ...credits.map((raw){
          final x=Map<String,dynamic>.from(raw);
          final unmatched=x['status']=='unmatched';
          return Card(child:ListTile(
            leading:CircleAvatar(
              backgroundColor:unmatched?const Color(0xFFFFF4E5):const Color(0xFFEAF2FF),
              foregroundColor:unmatched?Colors.orange:nexusBlue,
              child:Icon(unmatched?Icons.help_outline_rounded:Icons.check_rounded)),
            title:Text('${x['description']}',maxLines:1,overflow:TextOverflow.ellipsis,
              style:const TextStyle(fontWeight:FontWeight.w800)),
            subtitle:Text('${x['txn_date']} • ${x['account_name']} • ${x['status']}'),
            trailing:Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:4,children:[
              Text(money(x['credit']),style:const TextStyle(fontWeight:FontWeight.w900)),
              if(unmatched)OutlinedButton.icon(
                onPressed:()=>matchIncome(x),
                icon:const Icon(Icons.link_rounded,size:17),
                label:const Text('Match existing')),
            ]),
          ));
        }),
      ]),
    )),
  );
}

class TaxCenterPage extends StatefulWidget{
  const TaxCenterPage({super.key});
  @override State<TaxCenterPage> createState()=>_TaxCenterPageState();
}
class _TaxCenterPageState extends State<TaxCenterPage>{
  Map<String,dynamic>? data;
  final percent=TextEditingController();
  bool loading=true,saving=false;

  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final x=Map<String,dynamic>.from(await Api.get('/tax-center'));
      if(mounted)setState((){
        data=x;
        percent.text='${x['tax_reserve_percent']??0}';
        loading=false;
      });
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }
  @override void initState(){super.initState();load();}

  Future<void> save()async{
    if(data==null)return;
    final p=double.tryParse(percent.text.replaceAll(',','').trim())??0;
    if(p<0 || p>100){
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Tax provision percentage must be between 0 and 100')));
      return;
    }
    setState(()=>saving=true);
    try{
      await Api.post('/tax-center',{
        'financial_year':data!['financial_year'],
        'tax_regime':'simple_percent',
        'tds_paid':0,
        'advance_tax_paid':0,
        'self_assessment_paid':0,
        'manual_tax_reserve':0,
        'tax_reserve_mode':'percent',
        'tax_reserve_percent':p,
        'taxpayer_type':'salary',
        'note':''
      });
      await load();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Tax provision percentage saved')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>saving=false);
    }
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Tax provision',style:TextStyle(fontWeight:FontWeight.w900))),
    bottomNavigationBar:const AppBottomNav(selectedIndex:4),
    body:loading?const Center(child:CircularProgressIndicator()):
    Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:700),
      child:ListView(padding:const EdgeInsets.fromLTRB(18,12,18,100),children:[
        const Text('Keep tax simple',
          style:TextStyle(fontSize:24,fontWeight:FontWeight.w900,color:ink)),
        const SizedBox(height:4),
        const Text(
          'Choose the percentage of recognized income Nexus should keep aside before calculating monthly surplus.',
          style:TextStyle(color:Color(0xFF687386))),
        const SizedBox(height:14),
        Card(child:Padding(
          padding:const EdgeInsets.all(16),
          child:Column(children:[
            TextField(
              controller:percent,
              keyboardType:const TextInputType.numberWithOptions(decimal:true),
              decoration:InputDecoration(
                labelText:'Tax provision percentage',
                suffixText:'%',
                helperText:'Example: enter 20 to reserve 20% of recognized monthly income.')),
            const SizedBox(height:14),
            Row(children:[
              Expanded(child:_MiniMoney(
                'Income this month',
                ((data!['current_month_income'] as num?)??0).toDouble(),
                Icons.account_balance_wallet_outlined)),
              const SizedBox(width:8),
              Expanded(child:_MiniMoney(
                'Tax this month',
                ((data!['current_month_tax_provision'] as num?)??0).toDouble(),
                Icons.receipt_long_outlined)),
            ]),
            const SizedBox(height:8),
            Row(children:[
              Expanded(child:_MiniMoney(
                'Income this FY',
                ((data!['gross_recorded_income'] as num?)??0).toDouble(),
                Icons.calendar_month_outlined)),
              const SizedBox(width:8),
              Expanded(child:_MiniMoney(
                'Tax provision FY',
                ((data!['financial_year_tax_provision'] as num?)??0).toDouble(),
                Icons.savings_outlined)),
            ]),
            const SizedBox(height:16),
            SizedBox(
              width:double.infinity,height:48,
              child:FilledButton.icon(
                onPressed:saving?null:save,
                icon:const Icon(Icons.check_rounded),
                label:Text(saving?'Saving...':'Save percentage'))),
          ]),
        )),
        const SizedBox(height:10),
        const Card(child:Padding(
          padding:EdgeInsets.all(14),
          child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Icon(Icons.info_outline_rounded,color:nexusBlue),
            SizedBox(width:10),
            Expanded(child:Text(
              'This is a cash-flow provision, not a tax-return calculation. Market-specific tax filing and ITR tools can be offered separately later.',
              style:TextStyle(color:Color(0xFF687386),height:1.4))),
          ]),
        )),
      ]),
    )),
  );
}

class MorePage extends StatefulWidget {
  const MorePage({super.key});
  @override State<MorePage> createState() => _MorePageState();
}
class _MorePageState extends State<MorePage> {
  Map<String,dynamic>? me;
  final ScrollController _moreScroll=ScrollController();

  void _moreScrollBy(double delta){
    if(!_moreScroll.hasClients)return;
    final target=(_moreScroll.offset+delta)
      .clamp(0.0,_moreScroll.position.maxScrollExtent).toDouble();
    _moreScroll.animateTo(target,duration:const Duration(milliseconds:160),curve:Curves.easeOut);
  }

  bool _moreKeyHandler(KeyEvent event){
    if(event is! KeyDownEvent)return false;
    if(event.logicalKey==LogicalKeyboardKey.arrowDown){_moreScrollBy(95);return true;}
    if(event.logicalKey==LogicalKeyboardKey.arrowUp){_moreScrollBy(-95);return true;}
    if(event.logicalKey==LogicalKeyboardKey.pageDown){_moreScrollBy(520);return true;}
    if(event.logicalKey==LogicalKeyboardKey.pageUp){_moreScrollBy(-520);return true;}
    if(event.logicalKey==LogicalKeyboardKey.home && _moreScroll.hasClients){
      _moreScroll.animateTo(0,duration:const Duration(milliseconds:180),curve:Curves.easeOut);return true;
    }
    if(event.logicalKey==LogicalKeyboardKey.end && _moreScroll.hasClients){
      _moreScroll.animateTo(_moreScroll.position.maxScrollExtent,duration:const Duration(milliseconds:180),curve:Curves.easeOut);return true;
    }
    return false;
  }

  @override void dispose(){
    HardwareKeyboard.instance.removeHandler(_moreKeyHandler);
    _moreScroll.dispose();
    super.dispose();
  }
  @override void initState(){
    super.initState();
    HardwareKeyboard.instance.addHandler(_moreKeyHandler);
    Api.get('/me').then((d){if(mounted)setState(()=>me=Map<String,dynamic>.from(d));});
  }
  Future<void> logout() async {
    await NexusAuth.signOut();
    if(mounted) Navigator.pushAndRemoveUntil(context,MaterialPageRoute(builder:(_)=>const LoginPage()),(_)=>false);
  }
  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(
      title:const Text('More',style:TextStyle(fontWeight:FontWeight.w800)),
      actions:[
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_moreScrollBy(-520),tooltip:'Page up',icon:const Icon(Icons.keyboard_arrow_up_rounded)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_moreScrollBy(520),tooltip:'Page down',icon:const Icon(Icons.keyboard_arrow_down_rounded)),
      ],
    ),
    bottomNavigationBar: const AppBottomNav(selectedIndex: 4),
    body:Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:720),
      child:Scrollbar(
        controller:_moreScroll,
        thumbVisibility:MediaQuery.sizeOf(c).width>=700,
        child:ListView(
          controller:_moreScroll,
          keyboardDismissBehavior:ScrollViewKeyboardDismissBehavior.onDrag,
          padding:const EdgeInsets.fromLTRB(18,18,26,100),
          children:[
        if(me!=null) Card(child:ListTile(
          leading:CircleAvatar(backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,child:Text((me!['name'] as String).substring(0,1).toUpperCase())),
          title:Text(me!['name'],style:const TextStyle(fontWeight:FontWeight.w800)),
          subtitle:Text('${me!['email']}\n${me!['family_name']} • ${me!['role']}'),
          isThreeLine:true,
        )),
        Card(child:ListTile(
          leading:const Icon(Icons.groups_rounded,color:nexusBlue),
          title:const Text('Family Members',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:const Text('Members, roles and invitations'),
          trailing:const Icon(Icons.chevron_right_rounded),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const FamilyMembersPage())),
        )),
        Card(child:ListTile(
          leading:const Icon(Icons.account_circle_outlined,color:nexusBlue),
          title:const Text('Profile & Family Tree',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:const Text('Personal profile, family details and life-stage planning'),
          trailing:const Icon(Icons.chevron_right_rounded),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const ProfileFamilyPage())),
        )),
        Card(child:ListTile(
          leading:const Icon(Icons.calendar_month_rounded,color:nexusBlue),
          title:const Text('Cards, Loans & Bills',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:const Text('Credit cards, EMIs, annual bills and due calendar'),
          trailing:const Icon(Icons.chevron_right_rounded),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const FinancialHubPage())),
        )),
        Card(child:ListTile(
          leading:const Icon(Icons.auto_fix_high_rounded,color:nexusBlue),
          title:const Text('Transaction Intelligence',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:const Text('SMS learning, account identity and transaction review'),
          trailing:Text(PlanState.allows(NexusPlan.plus)?'PLUS':'🔒 PLUS'),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>
            PlanState.allows(NexusPlan.plus)
              ?const SmsTransactionsPage()
              :const PlansPage(highlight:NexusPlan.plus))),
        )),
        Card(child:ListTile(
          leading:const Icon(Icons.tune_rounded,color:nexusBlue),
          title:const Text('Setup & preferences',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:const Text('Revisit the Nexus setup wizard'),
          trailing:const Icon(Icons.chevron_right_rounded),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const NexusSetupWizard())),
        )),
        Card(child:ListTile(
          leading:const Icon(Icons.workspace_premium_rounded,color:nexusBlue),
          title:const Text('Plans & Subscription',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:Text('Current plan: ${PlanState.label}'),
          trailing:const Icon(Icons.chevron_right_rounded),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const PlansPage())),
        )),
        Card(child:ListTile(
          leading:const Icon(Icons.picture_as_pdf_outlined,color:nexusBlue),
          title:const Text('Monthly Reports',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:const Text('True surplus, allocation guidance and downloadable PDF'),
          trailing:Text(PlanState.allows(NexusPlan.plus)?'PLUS':'🔒 PLUS'),
          onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>
            PlanState.allows(NexusPlan.plus)
              ?const MonthlyReportPage()
              :const PremiumPreviewPage(
                title:'Monthly Analysis Reports',
                description:'Generate a monthly family financial report with true surplus, goals, commitments and allocation guidance.',
                requiredPlan:NexusPlan.plus))),
        )),
        const SizedBox(height:16),
        OutlinedButton.icon(
          onPressed:logout,
          icon:const Icon(Icons.logout_rounded),
          label:const Text('Logout'),
          style:OutlinedButton.styleFrom(foregroundColor:Colors.red,padding:const EdgeInsets.symmetric(vertical:16)),
        ),
      ])),
    )),
  );
}

class ExpensesPage extends StatefulWidget {
  const ExpensesPage({super.key});
  @override State<ExpensesPage> createState()=>_ExpensesPageState();
}
class _ExpensesPageState extends State<ExpensesPage> {
  List rows=[], members=[], categories=[];
  Map<String,dynamic>? me;
  int? memberId, categoryId;
  String? paymentMode;
  final q=TextEditingController();
  final ScrollController _expenseScroll=ScrollController();
  bool loading=true;
  DateTime? fromDate,toDate;

  double get filteredTotal=>rows.fold<double>(0,(s,r)=>s+(((r['amount'] as num?)??0).toDouble()));
  void _expenseScrollBy(double delta){
    if(!_expenseScroll.hasClients)return;
    final target=(_expenseScroll.offset+delta).clamp(0.0,_expenseScroll.position.maxScrollExtent).toDouble();
    _expenseScroll.animateTo(target,duration:const Duration(milliseconds:180),curve:Curves.easeOut);
  }

  List<Map<String,dynamic>> get expenseOwners {
    final byUserId=<int,Map<String,dynamic>>{};
    for(final raw in members){
      final m=Map<String,dynamic>.from(raw);
      int? userId;
      if(m['account_type']=='login'){
        userId=(m['id'] as num?)?.toInt();
      }else if((m['account_type']=='family_member' || m['account_type']=='dependent') && m['login_status']=='active'){
        userId=(m['linked_user_id'] as num?)?.toInt();
      }
      if(userId!=null){
        byUserId[userId]={
          ...m,
          'expense_user_id':userId,
        };
      }
    }
    return byUserId.values.toList();
  }

  String buildPath(){
    final parts=<String>[];
    if(memberId!=null)parts.add('member_id=$memberId');
    if(categoryId!=null)parts.add('category_id=$categoryId');
    if(paymentMode!=null)parts.add('payment_mode=${Uri.encodeQueryComponent(paymentMode!)}');
    if(fromDate!=null)parts.add('date_from=${DateFormat('yyyy-MM-dd').format(fromDate!)}');
    if(toDate!=null)parts.add('date_to=${DateFormat('yyyy-MM-dd').format(toDate!)}');
    if(q.text.trim().isNotEmpty)parts.add('q=${Uri.encodeQueryComponent(q.text.trim())}');
    return '/expenses${parts.isEmpty?'':'?${parts.join('&')}'}';
  }
  Future<void> load() async {
    setState(()=>loading=true);
    try{
      final values=await Future.wait([Api.get(buildPath()),Api.get('/family/members'),Api.get('/categories'),Api.get('/me')]);
      if(mounted)setState((){
        rows=values[0];members=values[1];categories=values[2];me=Map<String,dynamic>.from(values[3]);
        final validOwnerIds=expenseOwners.map<int>((x)=>(x['expense_user_id'] as num).toInt()).toSet();
        if(memberId!=null && !validOwnerIds.contains(memberId))memberId=null;
        loading=false;
      });
    }catch(e){if(mounted){setState(()=>loading=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}}
  }
  void _onExpenseChanged(){if(mounted)load();}
  @override void initState(){
    super.initState();
    NexusRefresh.expenses.addListener(_onExpenseChanged);
    load();
  }
  @override void dispose(){
    NexusRefresh.expenses.removeListener(_onExpenseChanged);
    q.dispose();
    _expenseScroll.dispose();
    super.dispose();
  }

  Future<DateTime?> pick(DateTime? initial) => showDatePicker(
    context:context,initialDate:initial??DateTime.now(),firstDate:DateTime(2000),lastDate:DateTime.now());

  Future<void> deleteRow(Map<String,dynamic> r) async {
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const Text('Delete expense?'),
      content:Text('${r['category']} • ${CurrencyState.symbol}${(r['amount'] as num).toStringAsFixed(0)}'),
      actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))],
    ));
    if(ok==true){await Api.delete('/expenses/${r['id']}');await load();}
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(
      title:const Text('Expense History',style:TextStyle(fontWeight:FontWeight.w800)),
      actions:[
        IconButton(
          onPressed:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>
            PlanState.allows(NexusPlan.plus)
              ?const ExpenseAnalysisPage()
              :const PlansPage(highlight:NexusPlan.plus))),
          tooltip:PlanState.allows(NexusPlan.plus)?'Expense analysis':'Expense analysis • Plus',
          icon:const Icon(Icons.analytics_outlined)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_expenseScrollBy(-520),tooltip:'Page up',icon:const Icon(Icons.keyboard_arrow_up_rounded)),
        if(MediaQuery.sizeOf(c).width>=700)IconButton(onPressed:()=>_expenseScrollBy(520),tooltip:'Page down',icon:const Icon(Icons.keyboard_arrow_down_rounded)),
      ],
    ),
    bottomNavigationBar: const AppBottomNav(selectedIndex: 1),
    body:Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:1050),
      child:Column(children:[
        Padding(
          padding:const EdgeInsets.fromLTRB(16,8,16,10),
          child:LayoutBuilder(builder:(context,box){
            final mobile=box.maxWidth<600;
            final member=DropdownButtonFormField<int?>(
              initialValue:expenseOwners.any((m)=>m['expense_user_id']==memberId)?memberId:null,
              isExpanded:true,decoration:InputDecoration(labelText:'Member'),
              items:[
                const DropdownMenuItem<int?>(value:null,child:Text('All members')),
                ...expenseOwners.map<DropdownMenuItem<int?>>((m)=>DropdownMenuItem<int?>(
                  value:(m['expense_user_id'] as num).toInt(),
                  child:Text('${m['name']}',overflow:TextOverflow.ellipsis))),
              ],
              onChanged:(v){setState(()=>memberId=v);load();});
            final category=DropdownButtonFormField<int?>(
              value:categoryId,isExpanded:true,decoration:InputDecoration(labelText:'Category'),
              items:[const DropdownMenuItem<int?>(value:null,child:Text('All categories')),
                ...{for(final x in categories) x['id'] as int:x}.values.map<DropdownMenuItem<int?>>(
                  (x)=>DropdownMenuItem<int?>(
                    value:x['id'] as int,child:Text('${x['name']}',overflow:TextOverflow.ellipsis)))],
              onChanged:(v){setState(()=>categoryId=v);load();});
            final payment=DropdownButtonFormField<String?>(
              value:paymentMode,isExpanded:true,decoration:InputDecoration(labelText:'Payment mode'),
              items:const [
                DropdownMenuItem<String?>(value:null,child:Text('All modes')),
                DropdownMenuItem<String?>(value:'UPI',child:Text('UPI')),
                DropdownMenuItem<String?>(value:'Cash',child:Text('Cash')),
                DropdownMenuItem<String?>(value:'Credit Card',child:Text('Credit Card')),
                DropdownMenuItem<String?>(value:'Bank Transfer',child:Text('Bank Transfer')),
              ],
              onChanged:(v){setState(()=>paymentMode=v);load();});
            final dates=Row(children:[
              Expanded(child:OutlinedButton.icon(
                onPressed:()async{final d=await pick(fromDate);if(d!=null){setState(()=>fromDate=d);load();}},
                icon:const Icon(Icons.date_range,size:18),
                label:Text(fromDate==null?'From':DateFormat('dd MMM').format(fromDate!)))),
              const SizedBox(width:8),
              Expanded(child:OutlinedButton.icon(
                onPressed:()async{final d=await pick(toDate);if(d!=null){setState(()=>toDate=d);load();}},
                icon:const Icon(Icons.date_range,size:18),
                label:Text(toDate==null?'To':DateFormat('dd MMM').format(toDate!)))),
              IconButton(
                tooltip:'Clear filters',
                onPressed:(){setState((){memberId=null;categoryId=null;paymentMode=null;fromDate=null;toDate=null;q.clear();});load();},
                icon:const Icon(Icons.filter_alt_off_rounded)),
            ]);
            if(mobile)return Column(children:[
              TextField(
                controller:q,onSubmitted:(_)=>load(),
                decoration:InputDecoration(labelText:'Search',prefixIcon:Icon(Icons.search_rounded))),
              const SizedBox(height:9),
              Row(children:[
                Expanded(child:member),const SizedBox(width:8),Expanded(child:category),
              ]),
              const SizedBox(height:9),
              payment,const SizedBox(height:9),dates,
            ]);
            return Wrap(
              spacing:10,runSpacing:10,crossAxisAlignment:WrapCrossAlignment.center,
              children:[
                SizedBox(width:220,child:TextField(
                  controller:q,onSubmitted:(_)=>load(),
                  decoration:InputDecoration(labelText:'Search',prefixIcon:Icon(Icons.search_rounded)))),
                SizedBox(width:190,child:member),
                SizedBox(width:190,child:category),
                SizedBox(width:180,child:payment),
                SizedBox(width:310,child:dates),
              ]);
          }),
        ),
        if(!loading)Padding(
          padding:const EdgeInsets.fromLTRB(18,0,18,8),
          child:Row(children:[
            Text('${rows.length} expense${rows.length==1?'':'s'}',style:const TextStyle(color:Color(0xFF687386),fontWeight:FontWeight.w600)),
            const Spacer(),
            const Text('Filtered total  ',style:TextStyle(color:Color(0xFF687386))),
            Text('${CurrencyState.symbol}${filteredTotal.toStringAsFixed(0)}',style:const TextStyle(fontSize:18,fontWeight:FontWeight.w900)),
          ]),
        ),
        Expanded(child:loading?const Center(child:CircularProgressIndicator()):rows.isEmpty
          ?const Center(child:Text('No expenses found'))
          :Focus(
            autofocus:true,
            onKeyEvent:(node,event){
              if(event is KeyDownEvent){
                if(event.logicalKey==LogicalKeyboardKey.arrowDown){_expenseScrollBy(90);return KeyEventResult.handled;}
                if(event.logicalKey==LogicalKeyboardKey.arrowUp){_expenseScrollBy(-90);return KeyEventResult.handled;}
                if(event.logicalKey==LogicalKeyboardKey.pageDown){_expenseScrollBy(520);return KeyEventResult.handled;}
                if(event.logicalKey==LogicalKeyboardKey.pageUp){_expenseScrollBy(-520);return KeyEventResult.handled;}
              }
              return KeyEventResult.ignored;
            },
            child:Scrollbar(
              controller:_expenseScroll,
              thumbVisibility:MediaQuery.sizeOf(c).width>=700,
              child:ListView.builder(controller:_expenseScroll,padding:const EdgeInsets.fromLTRB(16,4,16,90),itemCount:rows.length,itemBuilder:(c,i){
            final r=Map<String,dynamic>.from(rows[i]);
            return Card(child:Padding(
              padding:const EdgeInsets.all(12),
              child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                CircleAvatar(
                  backgroundColor:const Color(0xFFEAF2FF),foregroundColor:nexusBlue,
                  child:Icon(_categoryIcon(r['category']))),
                const SizedBox(width:10),
                Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Row(children:[
                    Expanded(child:Text('${r['category']}',
                      style:const TextStyle(fontWeight:FontWeight.w900))),
                    Text(CurrencyState.money(r['amount']),
                      style:const TextStyle(fontWeight:FontWeight.w900)),
                  ]),
                  const SizedBox(height:2),
                  Text('${r['member']} • ${r['payment_mode']} • ${_prettyDate(r['expense_date'])}',
                    style:const TextStyle(fontSize:11,color:Color(0xFF687386))),
                  if((r['note']??'').toString().isNotEmpty)...[
                    const SizedBox(height:3),
                    Text('${r['note']}',
                      maxLines:2,overflow:TextOverflow.ellipsis,
                      style:const TextStyle(fontSize:10.5,color:Color(0xFF687386),height:1.35)),
                  ],
                  if(me != null && r['member_id'] == me!['id'])
                    Row(mainAxisAlignment:MainAxisAlignment.end,children:[
                      IconButton(
                        visualDensity:VisualDensity.compact,
                        icon:const Icon(Icons.edit_outlined,size:19),
                        onPressed:()=>Navigator.push(c,MaterialPageRoute(
                          builder:(_)=>AddExpensePage(existing:r))).then((_)=>load())),
                      IconButton(
                        visualDensity:VisualDensity.compact,
                        icon:const Icon(Icons.delete_outline_rounded,size:19),
                        onPressed:()=>deleteRow(r)),
                    ]),
                ])),
              ]),
            ));
          }))),),
      ]),
    )),
  );
}

class ExpenseAnalysisPage extends StatefulWidget{
  const ExpenseAnalysisPage({super.key});
  @override State<ExpenseAnalysisPage> createState()=>_ExpenseAnalysisPageState();
}
class _ExpenseAnalysisPageState extends State<ExpenseAnalysisPage>{
  DateTime month=DateTime(DateTime.now().year,DateTime.now().month,1);
  Map<String,dynamic>? data;
  bool loading=true,downloading=false;

  String get monthKey=>DateFormat('yyyy-MM').format(month);
  String get monthLabel=>DateFormat('MMMM yyyy').format(month);

  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final x=Map<String,dynamic>.from(
        await Api.get('/expense-analysis?month=$monthKey'));
      if(mounted)setState((){data=x;loading=false;});
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }
  @override void initState(){super.initState();load();}

  void shift(int d){
    final next=DateTime(month.year,month.month+d,1);
    final now=DateTime(DateTime.now().year,DateTime.now().month,1);
    if(next.isAfter(now))return;
    setState(()=>month=next);
    load();
  }

  Future<void> download()async{
    if(!PlanState.allows(NexusPlan.plus)){
      if(mounted)Navigator.push(
        context,MaterialPageRoute(builder:(_)=>const PlansPage(highlight:NexusPlan.plus)));
      return;
    }
    setState(()=>downloading=true);
    try{
      final bytes=await Api.downloadBytes(
        '/expense-analysis.pdf?month=$monthKey&currency_code=${CurrencyState.code}');
      await LocalFileBridge.savePdf('nexus-expense-analysis-$monthKey.pdf',bytes);
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Expense analysis downloaded')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>downloading=false);
    }
  }

  Widget breakdown(
    String title,IconData icon,List rows,String keyName
  )=>Card(child:ExpansionTile(
    leading:Icon(icon,color:nexusBlue),
    title:Text(title,style:const TextStyle(fontWeight:FontWeight.w900)),
    subtitle:Text('${rows.length} item${rows.length==1?'':'s'}'),
    childrenPadding:const EdgeInsets.fromLTRB(12,0,12,10),
    children:rows.take(12).map<Widget>((raw){
      final x=Map<String,dynamic>.from(raw);
      return ListTile(
        dense:true,contentPadding:EdgeInsets.zero,
        title:Text('${x[keyName]}'),
        subtitle:Text('${((x['percent'] as num?)??0).toStringAsFixed(1)}%'),
        trailing:Text(CurrencyState.money(x['amount']),
          style:const TextStyle(fontWeight:FontWeight.w900)));
    }).toList(),
  ));

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(
      title:const Text('Expense Analysis',style:TextStyle(fontWeight:FontWeight.w900)),
      actions:[
        IconButton(
          onPressed:downloading?null:download,
          tooltip:PlanState.allows(NexusPlan.plus)?'Download expense PDF':'Expense PDF • Plus',
          icon:downloading
            ?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2))
            :const Icon(Icons.picture_as_pdf_outlined)),
      ]),
    bottomNavigationBar:const AppBottomNav(selectedIndex:1),
    body:loading?const Center(child:CircularProgressIndicator()):
    data==null?const Center(child:Text('No expense analysis available')):
    Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:900),
      child:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,90),children:[
        Row(children:[
          IconButton(onPressed:()=>shift(-1),icon:const Icon(Icons.chevron_left_rounded)),
          Expanded(child:Text(monthLabel,textAlign:TextAlign.center,
            style:const TextStyle(fontSize:22,fontWeight:FontWeight.w900))),
          IconButton(
            onPressed:DateTime(month.year,month.month+1,1).isAfter(
              DateTime(DateTime.now().year,DateTime.now().month,1))
              ?null:()=>shift(1),
            icon:const Icon(Icons.chevron_right_rounded)),
        ]),
        const SizedBox(height:8),
        Card(child:Padding(
          padding:const EdgeInsets.all(12),
          child:Wrap(spacing:8,runSpacing:8,children:[
            SizedBox(width:190,child:_MiniMoney(
              'Total expenses',
              ((data!['total'] as num?)??0).toDouble(),
              Icons.receipt_long_outlined)),
            SizedBox(width:190,child:_MiniMoney(
              'Daily average',
              ((data!['daily_average'] as num?)??0).toDouble(),
              Icons.speed_rounded)),
            SizedBox(width:190,child:_MiniMoney(
              'Top category',
              ((data!['top_category_amount'] as num?)??0).toDouble(),
              Icons.category_outlined)),
          ]),
        )),
        const SizedBox(height:8),
        Card(child:ListTile(
          leading:const Icon(Icons.insights_rounded,color:nexusBlue),
          title:Text(
            data!['change_pct']==null
              ?'No prior-month comparison'
              :'${((data!['change_pct'] as num?)??0)>=0?'+':''}${((data!['change_pct'] as num?)??0).toStringAsFixed(1)}% vs previous month',
            style:const TextStyle(fontWeight:FontWeight.w900)),
          subtitle:Text(
            '${data!['transaction_count']} transactions'
            '${data!['top_category']==null?'':' • Top: ${data!['top_category']}'}'),
        )),
        const SizedBox(height:8),
        breakdown(
          'By category',Icons.pie_chart_outline_rounded,
          (data!['by_category'] as List?)??[],'category'),
        breakdown(
          'By family member',Icons.groups_outlined,
          (data!['by_member'] as List?)??[],'member'),
        breakdown(
          'By payment mode',Icons.credit_card_outlined,
          (data!['by_payment_mode'] as List?)??[],'payment_mode'),
        const SizedBox(height:10),
        SizedBox(height:48,child:FilledButton.icon(
          onPressed:download,
          icon:const Icon(Icons.picture_as_pdf_outlined),
          label:Text(
            PlanState.allows(NexusPlan.plus)
              ?'Download expense analysis PDF'
              :'Subscribe to Plus for PDF report'))),
      ]),
    )),
  );
}

class BudgetsPage extends StatefulWidget {
  const BudgetsPage({super.key});
  @override State<BudgetsPage> createState()=>_BudgetsPageState();
}

class _BudgetsPageState extends State<BudgetsPage> {
  List budgets=[],members=[],categories=[];
  Map<String,dynamic>? me;
  Map<String,dynamic>? suggestion;
  String month=DateFormat('yyyy-MM').format(DateTime.now()),scope='family';
  int? scopeId;
  String? scopeKey;
  final amount=TextEditingController();
  bool loading=true,confirming=false;

  List<Map<String,dynamic>> get budgetMembers {
    final byUserId=<int,Map<String,dynamic>>{};
    for(final raw in members){
      final m=Map<String,dynamic>.from(raw);
      int? userId;
      if(m['account_type']=='login'){
        userId=(m['id'] as num?)?.toInt();
      }else if(m['account_type']=='family_member' && m['login_status']=='active'){
        userId=(m['linked_user_id'] as num?)?.toInt();
      }
      if(userId!=null){
        byUserId[userId]={...m,'budget_user_id':userId};
      }
    }
    return byUserId.values.toList();
  }

  Future<void> load() async {
    try{
      final v=await Future.wait([
        Api.get('/budgets?month=$month'),
        Api.get('/family/members'),
        Api.get('/categories'),
        Api.get('/me'),
        Api.get('/budget-plan-suggestion'),
      ]);
      if(mounted)setState((){
        budgets=v[0];
        members=v[1];
        categories=v[2];
        me=Map<String,dynamic>.from(v[3]);
        suggestion=Map<String,dynamic>.from(v[4]);
        if(scope=='member' && scopeId!=null &&
            !budgetMembers.any((x)=>x['budget_user_id']==scopeId))scopeId=null;
        loading=false;
      });
    }catch(e){
      if(mounted){
        setState(()=>loading=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
      }
    }
  }

  @override void initState(){super.initState();load();}

  String labelFor(dynamic b){
    if(b['scope_type']=='family')return 'Family budget';
    if(b['scope_type']=='category'){
      final x=categories.where((e)=>e['id']==b['scope_id']).toList();
      return x.isEmpty?'Category':'${x.first['name']}';
    }
    if(b['scope_type']=='payment_mode') return '${b['scope_key']} spend limit';
    final x=budgetMembers.where((e)=>e['budget_user_id']==b['scope_id']).toList();
    return x.isEmpty?'Member':'${x.first['name']}';
  }

  Map<String,dynamic>? suggestionForUser(int userId){
    if(suggestion==null)return null;
    final rows=(suggestion!['member_suggestions'] as List?)??[];
    for(final raw in rows){
      final x=Map<String,dynamic>.from(raw);
      if((x['member_id'] as num?)?.toInt()==userId)return x;
    }
    return null;
  }

  Future<void> approveMemberSuggestion(Map<String,dynamic> member) async {
    final userId=(member['budget_user_id'] as num).toInt();
    final s=suggestionForUser(userId);
    if(s==null)return;
    final total=((s['suggested_budget'] as num?)??0).toDouble();
    if(total<=0)return;
    await Api.post('/budgets',{
      'month':month,'scope_type':'member','scope_id':userId,'scope_key':null,'amount':total
    });
    await load();
  }

  Future<void> setMemberBudget(Map<String,dynamic> member) async {
    final userId=(member['budget_user_id'] as num).toInt();
    final s=suggestionForUser(userId);
    final recurring=((s?['recurring'] as num?)??0).toDouble();
    final suggestedFlexible=((s?['flexible_allowance'] as num?)??0).toDouble();

    final existing=budgets.where(
      (b)=>b['scope_type']=='member' && b['scope_id']==userId).toList();
    final currentTotal=existing.isEmpty?0.0:((existing.first['amount'] as num?)??0).toDouble();
    final currentFlexible=currentTotal>0
      ?(currentTotal-recurring).clamp(0.0,double.infinity).toDouble()
      :suggestedFlexible;

    final ctrl=TextEditingController(text:currentFlexible.toStringAsFixed(0));
    final ok=await showDialog<bool>(
      context:context,
      builder:(d)=>StatefulBuilder(builder:(d,setLocal){
        final flexible=double.tryParse(ctrl.text.replaceAll(',','').trim())??0;
        final total=recurring+flexible;
        return AlertDialog(
          title:Text('${member['name']} budget'),
          content:SizedBox(width:430,child:Column(
            mainAxisSize:MainAxisSize.min,
            crossAxisAlignment:CrossAxisAlignment.start,
            children:[
              const Text('Nexus automatically adds recurring commitments. You only adjust the flexible monthly allowance.',
                style:TextStyle(color:Color(0xFF687386))),
              const SizedBox(height:14),
              Row(children:[
                const Expanded(child:Text('Recurring commitments')),
                Text('${CurrencyState.symbol}${recurring.toStringAsFixed(0)}',style:const TextStyle(fontWeight:FontWeight.w800)),
              ]),
              const SizedBox(height:10),
              TextField(
                controller:ctrl,
                autofocus:true,
                onChanged:(_)=>setLocal((){}),
                keyboardType:const TextInputType.numberWithOptions(decimal:true),
                decoration:InputDecoration(
                  labelText:'Flexible monthly allowance',
                  prefixText:'${CurrencyState.symbol}  ',
                  helperText:'Food, shopping, travel and other non-recurring spending'),
              ),
              const SizedBox(height:14),
              Container(
                padding:const EdgeInsets.all(12),
                decoration:BoxDecoration(
                  color:const Color(0xFFEAF2FF),
                  borderRadius:BorderRadius.circular(12)),
                child:Row(children:[
                  const Expanded(child:Text('Total user budget',style:TextStyle(fontWeight:FontWeight.w800))),
                  Text('${CurrencyState.symbol}${total.toStringAsFixed(0)}',
                    style:const TextStyle(fontSize:18,fontWeight:FontWeight.w900,color:nexusBlue)),
                ]),
              ),
            ],
          )),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Save total budget')),
          ],
        );
      }),
    );
    if(ok!=true)return;
    final flexible=double.tryParse(ctrl.text.replaceAll(',','').trim())??0;
    final total=recurring+flexible;
    if(total<=0)return;
    await Api.post('/budgets',{
      'month':month,'scope_type':'member','scope_id':userId,'scope_key':null,'amount':total
    });
    await load();
  }

  Future<void> save() async {
    final v=double.tryParse(amount.text.replaceAll(',','').trim());
    if(v==null||v<=0)return;
    await Api.post('/budgets',{
      'month':month,
      'scope_type':scope,
      'scope_id':(scope=='category'||scope=='member')?scopeId:null,
      'scope_key':scope=='payment_mode'?scopeKey:null,
      'amount':v
    });
    amount.clear();
    await load();
  }

  Future<void> confirmAutoBudget({double? familyOverride}) async {
    if(suggestion==null)return;

    final cats=<String,double>{};
    for(final raw in ((suggestion!['category_breakup'] as List?)??[])){
      final x=Map<String,dynamic>.from(raw);
      cats['${x['category']}']=((x['suggested_budget'] as num?)??0).toDouble();
    }

    final membersMap=<String,double>{};
    for(final raw in ((suggestion!['member_suggestions'] as List?)??[])){
      final x=Map<String,dynamic>.from(raw);
      final uid=(x['member_id'] as num?)?.toInt();
      final value=((x['suggested_budget'] as num?)??0).toDouble();
      if(uid!=null && value>0)membersMap['$uid']=value;
    }

    final suggested=((suggestion!['suggested_family_budget'] as num?)??0).toDouble();
    final total=familyOverride??suggested;
    if(total<=0)return;

    setState(()=>confirming=true);
    try{
      await Api.post('/budget-plan-confirm',{
        'month':month,
        'family_total':total,
        'category_totals':cats,
        'member_totals':membersMap,
      });
      await load();
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('Nexus budget approved'))
        );
      }
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
    }finally{
      if(mounted)setState(()=>confirming=false);
    }
  }

  Future<void> adjustFamilySuggestion() async {
    if(suggestion==null)return;
    final suggested=((suggestion!['suggested_family_budget'] as num?)??0).toDouble();
    final ctrl=TextEditingController(text:suggested.toStringAsFixed(0));
    final ok=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(
      title:const Text('Adjust overall family budget'),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Nexus has already included recurring commitments. Change only the final overall amount if you want a larger or smaller family buffer.',
          style:TextStyle(color:Color(0xFF687386))),
        const SizedBox(height:14),
        TextField(
          controller:ctrl,autofocus:true,
          keyboardType:const TextInputType.numberWithOptions(decimal:true),
          decoration:InputDecoration(labelText:'Overall family budget',prefixText:'${CurrencyState.symbol}  '),
        ),
      ]),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Approve adjusted budget')),
      ],
    ));
    if(ok!=true)return;
    final value=double.tryParse(ctrl.text.replaceAll(',','').trim());
    if(value==null || value<=0)return;
    await confirmAutoBudget(familyOverride:value);
  }

  Widget _budgetBreakup(){
    if(suggestion==null)return const SizedBox.shrink();

    final recurringTotal=((suggestion!['recurring_total'] as num?)??0).toDouble();
    final flexibleTotal=((suggestion!['other_monthly_total'] as num?)??0).toDouble();
    final suggestedTotal=((suggestion!['suggested_family_budget'] as num?)??0).toDouble();
    final memberRows=((suggestion!['member_suggestions'] as List?)??[]);
    final cats=((suggestion!['category_breakup'] as List?)??[]);
    final recurringItems=((suggestion!['recurring_items'] as List?)??[]);

    final currentFamily=budgets.where((b)=>b['scope_type']=='family').toList();
    final approved=currentFamily.isEmpty?0.0:((currentFamily.first['amount'] as num?)??0).toDouble();

    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const SectionTitle('Nexus recommended budget'),
      const SizedBox(height:8),
      Card(child:Padding(
        padding:const EdgeInsets.all(18),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          LayoutBuilder(builder:(context,box){
            final content=Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text('Recommended family budget',
                style:TextStyle(fontSize:14,fontWeight:FontWeight.w800)),
              Text(CurrencyState.money(suggestedTotal),
                maxLines:1,overflow:TextOverflow.ellipsis,
                style:const TextStyle(fontSize:30,fontWeight:FontWeight.w900,color:ink)),
              const Text('Recurring commitments are already included.',
                style:TextStyle(fontSize:12,color:Color(0xFF687386))),
            ]);
            final iconBox=Container(
              padding:const EdgeInsets.all(10),
              decoration:BoxDecoration(
                color:const Color(0xFFEAF2FF),borderRadius:BorderRadius.circular(12)),
              child:const Icon(Icons.auto_awesome_rounded,color:nexusBlue));
            if(box.maxWidth<520)return Column(
              crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  iconBox,const SizedBox(width:12),Expanded(child:content),
                ]),
                if(approved>0)...[
                  const SizedBox(height:10),
                  Chip(label:Text('Approved ${CurrencyState.money(approved)}')),
                ],
              ]);
            return Row(children:[
              iconBox,const SizedBox(width:12),Expanded(child:content),
              if(approved>0)Chip(label:Text('Approved ${CurrencyState.money(approved)}')),
            ]);
          }),
          const SizedBox(height:14),
          Wrap(spacing:8,runSpacing:8,children:[
            Chip(
              avatar:const Icon(Icons.repeat_rounded,size:16),
              label:Text('Fixed ${CurrencyState.symbol}${recurringTotal.toStringAsFixed(0)}')),
            Chip(
              avatar:const Icon(Icons.shopping_bag_outlined,size:16),
              label:Text('Flexible ${CurrencyState.symbol}${flexibleTotal.toStringAsFixed(0)}')),
            Chip(
              avatar:const Icon(Icons.groups_2_outlined,size:16),
              label:Text('${memberRows.length} user budgets')),
          ]),
          if(me?['is_admin']==true)...[
            const SizedBox(height:16),
            LayoutBuilder(builder:(context,box){
              final approve=FilledButton.icon(
                onPressed:confirming?null:()=>confirmAutoBudget(),
                icon:const Icon(Icons.check_circle_outline_rounded),
                label:Text(confirming?'Applying...':'Approve Nexus Budget'));
              final adjust=OutlinedButton(
                onPressed:confirming?null:adjustFamilySuggestion,
                child:const Text('Adjust'));
              if(box.maxWidth<480)return Column(
                crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  SizedBox(height:48,child:approve),
                  const SizedBox(height:8),
                  SizedBox(height:46,child:adjust),
                ]);
              return Row(children:[
                Expanded(child:approve),const SizedBox(width:10),adjust,
              ]);
            }),
          ],
        ]),
      )),
      const SizedBox(height:8),
      Card(child:ExpansionTile(
        leading:const Icon(Icons.calculate_outlined,color:nexusBlue),
        title:const Text('View how Nexus calculated this',style:TextStyle(fontWeight:FontWeight.w800)),
        subtitle:const Text('Optional details — no review is required to approve'),
        childrenPadding:const EdgeInsets.fromLTRB(16,0,16,14),
        children:[
          ...memberRows.map((raw){
            final x=Map<String,dynamic>.from(raw);
            return ListTile(
              dense:true,
              contentPadding:EdgeInsets.zero,
              title:Text('${x['member']}',style:const TextStyle(fontWeight:FontWeight.w700)),
              subtitle:Text('Recurring ${CurrencyState.symbol}${((x['recurring'] as num?)??0).toStringAsFixed(0)} + flexible ${CurrencyState.symbol}${((x['flexible_allowance'] as num?)??0).toStringAsFixed(0)}'),
              trailing:Text('${CurrencyState.symbol}${((x['suggested_budget'] as num?)??0).toStringAsFixed(0)}',
                style:const TextStyle(fontWeight:FontWeight.w900)),
            );
          }),
          if(memberRows.isEmpty)
            const ListTile(contentPadding:EdgeInsets.zero,title:Text('No user-level spending history yet.')),
          const Divider(),
          Text('${recurringItems.length} recurring commitments and ${cats.length} spending categories were analysed.',
            style:const TextStyle(fontSize:12,color:Color(0xFF687386))),
        ],
      )),
    ]);
  }

  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:const Text('Budgets',style:TextStyle(fontWeight:FontWeight.w800))),
    bottomNavigationBar: const AppBottomNav(selectedIndex: 4),
    body:Center(
      child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:900),
        child:loading
          ?const Center(child:CircularProgressIndicator())
          :ListView(
            padding:const EdgeInsets.fromLTRB(18,8,18,100),
            children:[
              _budgetBreakup(),
              const SizedBox(height:26),
              Row(children:[
                const Expanded(child:SectionTitle('Budgets by user')),
                Text('${budgetMembers.length} app users',
                  style:const TextStyle(fontSize:12,color:Color(0xFF687386))),
              ]),
              const SizedBox(height:6),
              const Text(
                'Nexus adds each user’s recurring commitments automatically. Approve the suggestion or adjust only their flexible allowance.',
                style:TextStyle(color:Color(0xFF687386))),
              const SizedBox(height:10),
              if(budgetMembers.isEmpty)
                const Card(child:Padding(
                  padding:EdgeInsets.all(16),
                  child:Text('No active app users found.'))),
              ...budgetMembers.map((m){
                final uid=(m['budget_user_id'] as num).toInt();
                final existing=budgets.where(
                  (b)=>b['scope_type']=='member' && b['scope_id']==uid).toList();
                final approved=existing.isEmpty
                  ?0.0:((existing.first['amount'] as num?)??0).toDouble();
                final s=suggestionForUser(uid);
                final recurring=((s?['recurring'] as num?)??0).toDouble();
                final flexible=((s?['flexible_allowance'] as num?)??0).toDouble();
                final suggested=((s?['suggested_budget'] as num?)??0).toDouble();
                final isApproved=approved>0 && (approved-suggested).abs()<1;

                return Card(child:Padding(
                  padding:const EdgeInsets.all(12),
                  child:Row(children:[
                    CircleAvatar(
                      backgroundColor:const Color(0xFFEAF2FF),
                      foregroundColor:nexusBlue,
                      child:Text('${m['name']}'[0].toUpperCase(),
                        style:const TextStyle(fontWeight:FontWeight.w900))),
                    const SizedBox(width:10),
                    Expanded(child:Column(
                      crossAxisAlignment:CrossAxisAlignment.start,
                      children:[
                        Row(children:[
                          Flexible(child:Text('${m['name']}',
                            style:const TextStyle(fontWeight:FontWeight.w800))),
                          if(isApproved)...[
                            const SizedBox(width:6),
                            const Icon(Icons.check_circle_rounded,size:16,color:Colors.green),
                          ],
                        ]),
                        if(suggested>0)
                          Text(
                            'Suggested ${CurrencyState.symbol}${suggested.toStringAsFixed(0)} • recurring ${CurrencyState.symbol}${recurring.toStringAsFixed(0)} + flexible ${CurrencyState.symbol}${flexible.toStringAsFixed(0)}',
                            style:const TextStyle(fontSize:11,color:Color(0xFF687386)))
                        else
                          const Text('Add spending history or recurring commitments for a Nexus suggestion.',
                            style:TextStyle(fontSize:11,color:Color(0xFF687386))),
                        if(approved>0)
                          Text('Approved ${CurrencyState.symbol}${approved.toStringAsFixed(0)}',
                            style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700)),
                      ],
                    )),
                    if(me?['is_admin']==true)...[
                      if(suggested>0 && !isApproved)
                        FilledButton(
                          onPressed:()=>approveMemberSuggestion(Map<String,dynamic>.from(m)),
                          child:const Text('Approve')),
                      const SizedBox(width:6),
                      OutlinedButton(
                        onPressed:()=>setMemberBudget(Map<String,dynamic>.from(m)),
                        child:const Text('Adjust')),
                    ],
                  ]),
                ));
              }),
              const SizedBox(height:18),
              Card(child:ExpansionTile(
                leading:const Icon(Icons.fact_check_outlined,color:nexusBlue),
                title:const Text('Approved budget records',
                  style:TextStyle(fontWeight:FontWeight.w800)),
                subtitle:Text('${budgets.length} active records for $month'),
                children:[
                  if(budgets.isEmpty)
                    const ListTile(title:Text('No approved budgets for this month.')),
                  ...budgets.map((b)=>ListTile(
                    dense:true,
                    title:Text(labelFor(b)),
                    subtitle:Text('${b['scope_type']}'),
                    trailing:Row(mainAxisSize:MainAxisSize.min,children:[
                      Text('${CurrencyState.symbol}${(b['amount'] as num).toStringAsFixed(0)}',
                        style:const TextStyle(fontWeight:FontWeight.w900)),
                      if(me?['is_admin']==true)
                        IconButton(
                          tooltip:'Delete budget',
                          onPressed:()async{
                            await Api.delete('/budgets/${b['id']}');
                            load();
                          },
                          icon:const Icon(Icons.delete_outline)),
                    ]),
                  )),
                ],
              )),
              if(me?['is_admin']==true)...[
                const SizedBox(height:26),
                const SectionTitle('Manual adjustment'),
                const SizedBox(height:6),
                const Text(
                  'Use this only to override the suggested budget or set a card/member-specific limit.',
                  style:TextStyle(color:Color(0xFF687386)),
                ),
                const SizedBox(height:12),
                DropdownButtonFormField<String>(
                  value:scope,
                  decoration:InputDecoration(labelText:'Budget type'),
                  items:const [
                    DropdownMenuItem(value:'family',child:Text('Family total')),
                    DropdownMenuItem(value:'category',child:Text('Category')),
                    DropdownMenuItem(value:'payment_mode',child:Text('Payment / Credit Card limit')),
                  ],
                  onChanged:(v)=>setState((){
                    scope=v??'family';
                    scopeId=null;
                    scopeKey=null;
                  }),
                ),
                if(scope=='category')...[
                  const SizedBox(height:12),
                  DropdownButtonFormField<int>(
                    value:scopeId,
                    decoration:InputDecoration(labelText:'Category'),
                    items:{
                      for(final x in categories) x['id'] as int:x
                    }.values.map<DropdownMenuItem<int>>(
                      (x)=>DropdownMenuItem(value:x['id'] as int,child:Text('${x['name']}'))
                    ).toList(),
                    onChanged:(v)=>setState(()=>scopeId=v),
                  ),
                ],
                if(scope=='payment_mode')...[
                  const SizedBox(height:12),
                  DropdownButtonFormField<String>(
                    value:scopeKey,
                    decoration:InputDecoration(labelText:'Payment mode / card'),
                    items:const [
                      DropdownMenuItem(value:'Credit Card',child:Text('Credit Card')),
                      DropdownMenuItem(value:'UPI',child:Text('UPI')),
                      DropdownMenuItem(value:'Cash',child:Text('Cash')),
                      DropdownMenuItem(value:'Bank Transfer',child:Text('Bank Transfer')),
                    ],
                    onChanged:(v)=>setState(()=>scopeKey=v),
                  ),
                ],
                const SizedBox(height:12),
                TextField(
                  controller:amount,
                  keyboardType:const TextInputType.numberWithOptions(decimal:true),
                  decoration:InputDecoration(labelText:'Monthly budget amount',prefixText:'${CurrencyState.symbol}  '),
                ),
                const SizedBox(height:12),
                SizedBox(
                  height:50,
                  child:FilledButton.icon(
                    onPressed:(scope=='family'||
                      ((scope=='category'||scope=='member')&&scopeId!=null)||
                      (scope=='payment_mode'&&scopeKey!=null))?save:null,
                    icon:const Icon(Icons.save_outlined),
                    label:const Text('Save manual budget'),
                  ),
                ),
              ] else ...[
                const SizedBox(height:16),
                const Card(child:Padding(
                  padding:EdgeInsets.all(18),
                  child:Text('Only a family admin can change budgets.'),
                )),
              ],
            ],
          ),
      ),
    ),
  );
}

IconData _categoryIcon(String? name) {
  final n = (name ?? '').toLowerCase();
  if (n.contains('grocer')) return Icons.shopping_cart_outlined;
  if (n.contains('dining') || n.contains('food')) return Icons.restaurant_rounded;
  if (n.contains('transport') || n.contains('fuel')) return Icons.directions_car_outlined;
  if (n.contains('bill') || n.contains('util')) return Icons.receipt_long_outlined;
  if (n.contains('medical') || n.contains('health')) return Icons.medical_services_outlined;
  if (n.contains('school') || n.contains('education')) return Icons.school_outlined;
  if (n.contains('shopping')) return Icons.shopping_bag_outlined;
  return Icons.category_outlined;
}

String _prettyDate(String raw) {
  try { return DateFormat('dd MMM yyyy').format(DateTime.parse(raw)); }
  catch (_) { return raw; }
}
