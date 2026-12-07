// "내 화면 보여주기" — 안드로이드 WebView 는 화면 공유(getDisplayMedia)를 지원하지 않아서, 앱이 휴대폰 화면을 직접 잡아 WebRTC 로 고객에게 보내요.
// 신호(offer·answer·candidate·stop)는 웹(public/agent.js)과 같은 서버 API 를 그대로 쓴다. 화면 자체는 서버를 거치지 않고 고객 휴대폰으로 바로 가요.
//  · 상담원이 버튼을 누르면 시스템이 "화면 녹화" 동의 창을 띄운다(매번). 동의하면 알림줄에 "고객에게 화면을 보여 주는 중"이 떠요
//  · 앱을 내려도(다른 앱을 열어도) 공유는 계속돼요. 멈추려면 앱에서 버튼을 다시 누르거나 상태바 알림을 지워요
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// 서버가 건네는 candidate(JSON) → 플러그인 객체
RTCIceCandidate candidateFrom(Map c) => RTCIceCandidate(c['candidate'] as String?, c['sdpMid'] as String?, c['sdpMLineIndex'] as int?);

class ShareController {
  ShareController({required this.server, required this.token, required this.onState});
  final String server, token;
  /// 웹 화면에 알리는 콜백: (상담 id, 공유 중인지, 안내 문구)
  final void Function(int sid, bool on, String? msg) onState;

  static const _channel = MethodChannel('lightcall/projection');

  int? sid;
  RTCPeerConnection? _pc;
  MediaStream? _stream;
  HttpClient? _sse;
  bool _on = false;
  Future<void> _chain = Future.value();
  final List<RTCIceCandidate> _wait = []; // answer 보다 먼저 온 candidate 는 모아 뒀다가 넣는다

  bool get sharing => _on;

  Future<Map<String, dynamic>> _api(String method, String path, [Map? body]) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await (method == 'GET' ? c.getUrl(Uri.parse('$server$path')) : c.postUrl(Uri.parse('$server$path')));
      req.headers
        ..set('cookie', 'ag=$token')
        ..set('origin', server)
        ..set('content-type', 'application/json');
      if (method != 'GET') req.write(jsonEncode(body ?? {}));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final text = await res.transform(utf8.decoder).join();
      final j = text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
      if (res.statusCode != 200) throw HttpException((j['error'] ?? '서버 오류 ${res.statusCode}') as String);
      return j;
    } finally {
      c.close(force: true);
    }
  }

  Future<void> start(int sessionId) async {
    if (_on) return;
    _on = true;
    sid = sessionId;
    try {
      if (!await Helper.requestCapturePermission(fullScreenOnly: true)) throw const HttpException('화면 녹화를 허용하지 않았어요');
      await _channel.invokeMethod('start'); // 안드로이드 10+ 는 이 서비스가 켜진 뒤에야 화면을 잡을 수 있어요
      await Future<void>.delayed(const Duration(milliseconds: 300));
      _stream = await navigator.mediaDevices.getDisplayMedia({'video': {'frameRate': 15}, 'audio': false});
      _stream!.getVideoTracks().first.onEnded = () => stop(notify: true, msg: '화면 보여주기를 멈췄어요'); // 시스템 "녹화 중지"
      unawaited(_listen());
      final r = await _offer(first: true);
      onState(sessionId, true, r['online'] == false ? '고객 화면이 닫혀 있어요. 고객이 링크를 열면 바로 보여요' : '고객 휴대폰에 내 화면을 보여 주고 있어요');
    } catch (e) {
      final msg = e is HttpException ? e.message : '화면 보여주기를 시작하지 못했어요';
      await stop(notify: false, msg: msg);
    }
  }

  /// 새 연결을 만들어 offer 를 보낸다(처음 시작·고객이 다시 들어왔을 때)
  Future<Map<String, dynamic>> _offer({bool first = false}) async {
    final id = sid!;
    await _pc?.close();
    _wait.clear();
    final me = await _api('GET', '/api/agent/me');
    final pc = _pc = await createPeerConnection({'iceServers': me['ice'] ?? []});
    for (final t in _stream!.getTracks()) {
      await pc.addTrack(t, _stream!);
    }
    pc.onIceCandidate = (c) {
      if (_pc == pc && c.candidate != null) _api('POST', '/api/agent/sessions/$id/rtc', {'signal': {'type': 'candidate', 'candidate': c.toMap()}}).catchError((_) => <String, dynamic>{});
    };
    pc.onConnectionState = (s) {
      if (_pc == pc && s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) onState(id, true, '고객 휴대폰과 화면 연결이 안 돼요. 같은 망이 아니면 TURN 서버가 필요해요');
    };
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    return _api('POST', '/api/agent/sessions/$id/rtc', {'signal': {'type': 'offer', 'sdp': offer.sdp}, 'first': first});
  }

  // 고객의 answer·candidate·나가기 신호와 접속 상태를 서버 실시간 연결(SSE)로 받는다. 끊기면 다시 붙는다
  Future<void> _listen() async {
    var wait = 2;
    while (_on) {
      final c = _sse = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      try {
        final req = await c.getUrl(Uri.parse('$server/api/agent/stream'));
        req.headers..set('cookie', 'ag=$token')..set('accept', 'text/event-stream');
        final res = await req.close();
        if (res.statusCode != 200) throw HttpException('연결 ${res.statusCode}');
        wait = 2;
        await for (final line in res.transform(utf8.decoder).transform(const LineSplitter()).timeout(const Duration(seconds: 70))) {
          if (_on && line.startsWith('data: ')) _handle(jsonDecode(line.substring(6)) as Map<String, dynamic>);
        }
      } catch (_) {/* 끊김 — 아래에서 다시 붙는다 */} finally {
        c.close(force: true);
      }
      if (!_on) return;
      await Future<void>.delayed(Duration(seconds: wait));
      wait = min(wait * 2, 60);
    }
  }

  void _handle(Map<String, dynamic> m) {
    final id = sid;
    switch (m['kind']) {
      case 'rtc':
        if (m['sessionId'] != id) return;
        final g = m['signal'] as Map;
        if (g['type'] == 'stop') {
          stop(notify: false, msg: '고객이 상담원 화면 보기를 닫았어요');
        } else {
          _chain = _chain.then((_) => _signal(g)).catchError((_) {});
        }
      case 'presence':
        if (m['sessionId'] == id && m['online'] == true) _chain = _chain.then((_) => _offer()).then((_) {}).catchError((_) {}); // 고객이 다시 들어오면 화면을 다시 건넨다
      case 'session':
        final s = m['session'] as Map;
        if (s['id'] == id && s['status'] != 'live') stop(notify: false, msg: '상담이 끝나 화면 보여주기를 멈췄어요');
    }
  }

  Future<void> _signal(Map g) async {
    final pc = _pc;
    if (pc == null) return;
    if (g['type'] == 'answer' && await pc.getSignalingState() == RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
      await pc.setRemoteDescription(RTCSessionDescription(g['sdp'] as String, 'answer'));
      for (final c in _wait.toList()) {
        await pc.addCandidate(c).catchError((_) {});
      }
      _wait.clear();
    } else if (g['type'] == 'candidate') {
      final c = candidateFrom(g['candidate'] as Map);
      if (await pc.getRemoteDescription() != null) {
        await pc.addCandidate(c).catchError((_) {});
      } else {
        _wait.add(c);
      }
    }
  }

  Future<void> stop({required bool notify, String? msg}) async {
    final id = sid;
    if (!_on && id == null) return;
    _on = false;
    sid = null;
    _sse?.close(force: true);
    if (notify && id != null) await _api('POST', '/api/agent/sessions/$id/rtc', {'signal': {'type': 'stop'}}).then((_) {}).catchError((_) {});
    for (final t in _stream?.getTracks() ?? <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _stream?.dispose();
    await _pc?.close();
    _stream = null;
    _pc = null;
    await _channel.invokeMethod('stop').catchError((_) {});
    if (id != null) onState(id, false, msg);
  }
}
