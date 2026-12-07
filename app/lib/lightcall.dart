// LightCall(보이는 ARS) 연결 — 상담원 화면(/agent)을 앱 안 WebView 로 열고, 앱이라서 되는 것만 더해요.
//  · 서버 주소는 저장소가 공개라 코드에 두지 않고 앱에서 한 번 입력해요(server_url.dart 가 https·사설망 http 만 받아요)
//  · 안드로이드 WebView 는 사진 고르기·화면 공유를 못 해서 앱이 대신해요(image_picker, share.dart)
//  · 뒤로가기는 웹이 연 시트·사진 창부터 닫고, 더 닫을 게 없을 때만 이 화면을 나가요
//  · 로그인하면 서버가 앱 전용 토큰을 줘요(쿠키는 앱 코드가 못 읽어서). 화면 공유와 상담 사진 올리기가 이 토큰을 써요
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'ds.dart';
import 'ds_bars.dart';
import 'server_url.dart';
import 'share.dart';

const kLcServer = 'lc_server', kLcToken = 'lc_token', kLcTokenServer = 'lc_token_server';

class LightCallPage extends StatefulWidget {
  const LightCallPage({super.key});
  @override
  State<LightCallPage> createState() => _LightCallPageState();
}

class _LightCallPageState extends State<LightCallPage> {
  SharedPreferences? prefs;
  String? server; // 비어 있으면 주소 입력 화면
  WebViewController? web;
  bool failed = false, editing = false;
  ShareController? _share; // 휴대폰 화면을 고객에게 보여 주는 중이면 있다
  final addr = TextEditingController();
  String? addrError;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      prefs = p;
      final s = p.getString(kLcServer);
      if (s != null) _open(s);
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _share?.stop(notify: true);
    addr.dispose();
    super.dispose();
  }

  void _open(String s) {
    server = s;
    failed = false;
    final origin = Uri.parse(s);
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(page)
      ..addJavaScriptChannel('LightCallApp', onMessageReceived: (m) => _fromWeb(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) {
          final u = Uri.tryParse(r.url);
          if (u == null) return NavigationDecision.prevent;
          if (u.scheme == 'about' || u.scheme == 'blob' || u.scheme == 'data') return NavigationDecision.navigate;
          // 문자·전화·메일·다른 사이트는 앱 밖에서 열어요
          final inside = (u.scheme == 'http' || u.scheme == 'https') && u.host == origin.host && u.port == origin.port;
          if (inside) return NavigationDecision.navigate;
          launchUrl(u, mode: LaunchMode.externalApplication).catchError((_) => false);
          return NavigationDecision.prevent;
        },
        onPageStarted: (_) => failed ? setState(() => failed = false) : null,
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? false) setState(() => failed = true);
        },
      ))
      ..loadRequest(Uri.parse('$s/agent'));
    final p = c.platform;
    if (p is AndroidWebViewController) p.setOnShowFileSelector(_pickFile); // 사진 보내기 버튼이 눌리면 갤러리를 열어요
    web = c;
  }

  Future<List<String>> _pickFile(FileSelectorParams params) async {
    try {
      final x = await ImagePicker().pickImage(source: params.isCaptureEnabled ? ImageSource.camera : ImageSource.gallery);
      return x == null ? <String>[] : [Uri.file(x.path).toString()];
    } catch (_) {
      return <String>[];
    }
  }

  // 앱 → 웹: 화면 보여주기 상태가 바뀌었다고 알린다(버튼 모양·안내 문구)
  void _toWeb(int sid, bool on, String? msg) => web?.runJavaScript('window.appShare&&window.appShare($sid,$on,${jsonEncode(msg)})');

  // 웹 → 앱 메시지: login / logout / token / share-start / share-stop / share-query
  Future<void> _fromWeb(String raw) async {
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final p = prefs!, srv = server!;
      switch (m['type']) {
        case 'login': // 로그인돼 있으면 앱 토큰이 있는지 보고, 없으면 웹에서 받아 온다
          if (p.getString(kLcToken) != null && p.getString(kLcTokenServer) == srv) return;
          return web?.runJavaScript("fetch('/api/agent/app-token',{method:'POST',credentials:'same-origin',headers:{'content-type':'application/json'},body:'{}'})"
              ".then(function(r){return r.ok?r.json():null}).then(function(j){if(j&&j.token)LightCallApp.postMessage(JSON.stringify({type:'token',token:j.token}))}).catch(function(){})");
        case 'token':
          if (m['token'] is String) {
            await p.setString(kLcToken, m['token'] as String);
            await p.setString(kLcTokenServer, srv);
          }
        case 'share-start': // 웹의 "내 화면 보여주기" — 휴대폰 화면을 앱이 직접 잡아 보낸다
          final token = p.getString(kLcToken), sid = m['sid'];
          if (token == null || sid is! int) return _toWeb(sid is int ? sid : 0, false, '다시 로그인한 뒤 눌러 주세요');
          _share ??= ShareController(server: srv, token: token, onState: _toWeb);
          return _share!.start(sid);
        case 'share-stop':
          return _share?.stop(notify: true, msg: '화면 보여주기를 멈췄어요');
        case 'share-query': // 웹 화면이 새로 열렸을 때 지금 공유 중인지 알려 준다
          final sid = _share?.sid;
          if (sid != null && _share!.sharing) _toWeb(sid, true, null);
          return;
        case 'logout':
          await _share?.stop(notify: true);
          final t = p.getString(kLcToken);
          await p.remove(kLcToken);
          await p.remove(kLcTokenServer);
          if (t != null) await _revoke(srv, t);
        case 'theme': // 웹이 어두우면 상태바 아이콘을 밝게
          return SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(statusBarIconBrightness: m['dark'] == true ? Brightness.light : Brightness.dark));
      }
    } catch (_) {/* 알 수 없는 메시지는 무시 */}
  }

  Future<void> _saveServer() async {
    final r = checkServer(addr.text);
    if (r.url == null) return setState(() => addrError = r.error);
    final old = prefs!.getString(kLcServer);
    await prefs!.setString(kLcServer, r.url!);
    if (old != r.url) {
      await prefs!.remove(kLcToken);
      await prefs!.remove(kLcTokenServer);
    }
    setState(() {
      addrError = null;
      editing = false;
      _open(r.url!);
    });
  }

  @override
  Widget build(BuildContext context) {
    final showForm = prefs != null && (server == null || editing);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (editing && server != null) return setState(() => editing = false);
        if (!showForm && web != null && await web!.canGoBack()) {
          web!.goBack();
        } else {
          nav.pop();
        }
      },
      child: Scaffold(
        appBar: DsAppBar(title: 'LightCall 상담', actions: [
          if (server != null && !showForm) DsIconBtn(icon: LucideIcons.settings, label: '서버 주소 바꾸기', onTap: () => setState(() { addr.text = server!; editing = true; })),
        ]),
        body: prefs == null ? const SizedBox() : showForm ? _form() : failed ? _failed() : WebViewWidget(controller: web!),
      ),
    );
  }

  Widget _form() => ListView(padding: const EdgeInsets.all(16), children: [
        const Text('LightCall 서버 주소', style: TextStyle(fontFamily: head, fontSize: 18, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        const Text('상담원 화면을 이 앱 안에서 열어요. 인터넷 주소는 https 로, 같은 와이파이의 시험 서버는 http 도 돼요.', style: TextStyle(color: ink2)),
        const SizedBox(height: 16),
        DsField(label: '서버 주소', hint: 'https://call.example.kr', controller: addr, keyboardType: TextInputType.url),
        if (addrError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(addrError!, style: const TextStyle(color: danger, fontSize: 13))),
        const SizedBox(height: 16),
        FilledButton(onPressed: _saveServer, child: const Text('연결')),
      ]);

  Widget _failed() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(LucideIcons.cloudOff, size: 40, color: danger),
            const SizedBox(height: 12),
            const Text('서버에 연결하지 못했어요', style: TextStyle(fontFamily: head, fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('$server', style: const TextStyle(color: ink2)),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => setState(() { failed = false; web!.loadRequest(Uri.parse('$server/agent')); }), child: const Text('다시 시도')),
          ]),
        ),
      );
}

/// 로그아웃할 때 앱 토큰을 서버에서도 지워요.
Future<void> _revoke(String server, String token) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final req = await c.postUrl(Uri.parse('$server/api/agent/logout'));
    req.headers..set('cookie', 'ag=$token')..set('origin', server)..set('content-type', 'application/json');
    req.write('{}');
    await (await req.close()).drain<void>().timeout(const Duration(seconds: 5));
  } catch (_) {/* 못 지워도 앱 쪽 토큰은 지워요 */} finally {
    c.close(force: true);
  }
}

// ---- 상담 내역 사진 ----

/// 갤러리에서 한 장 골라 줄여(긴 변 1600px) LightCall 서버에 올리고 주소를 돌려줘요. 취소하면 null.
/// 올리려면 LightCall 상담 화면에서 한 번 로그인해 둬야 해요(앱 토큰).
Future<String?> pickAndUploadPhoto() async {
  final p = await SharedPreferences.getInstance();
  final server = p.getString(kLcServer), token = p.getString(kLcToken);
  if (server == null || token == null || p.getString(kLcTokenServer) != server) {
    throw 'LightCall 상담 화면에서 먼저 로그인해 주세요';
  }
  final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
  if (x == null) return null;
  final ext = x.path.split('.').last.toLowerCase();
  final type = {'png': 'image/png', 'webp': 'image/webp', 'gif': 'image/gif'}[ext] ?? 'image/jpeg';
  final bytes = await x.readAsBytes();
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await c.postUrl(Uri.parse('$server/api/agent/uploads'));
    req.headers
      ..set('cookie', 'ag=$token')
      ..set('origin', server)
      ..set('content-type', type);
    req.add(bytes);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    final j = body.isEmpty ? <String, dynamic>{} : jsonDecode(body) as Map<String, dynamic>;
    if (res.statusCode == 401) throw 'LightCall 로그인이 풀렸어요. 상담 화면에서 다시 로그인해 주세요';
    if (res.statusCode != 200 || j['url'] is! String) throw '${j['error'] ?? '사진을 올리지 못했어요 (${res.statusCode})'}';
    return '$server${j['url']}';
  } finally {
    c.close(force: true);
  }
}
