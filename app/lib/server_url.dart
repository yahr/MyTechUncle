// 서버 주소 확인 규칙 — 화면 없이 테스트할 수 있게 따로 뒀어요.

/// 사설망(같은 와이파이)·내 기기 주소인지. http(암호화 없음)는 이런 곳에만 허용해요.
bool isPrivateHost(String host) {
  final h = host.toLowerCase();
  if (h == 'localhost' || h.endsWith('.local') || h.endsWith('.lan')) return true;
  final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(h);
  if (m == null) return false;
  final a = int.parse(m[1]!), b = int.parse(m[2]!);
  return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
}

/// 입력한 주소를 `https://host[:port]` 꼴로 다듬어요. 안 되면 [error] 에 해요체 문장을 담아요.
({String? url, String? error}) checkServer(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return (url: null, error: '서버 주소를 입력해 주세요');
  if (!s.contains('://')) {
    // 주소만 적으면 사설 주소는 http, 나머지는 https 로 본다
    final host = s.split(RegExp(r'[:/]')).first;
    s = '${isPrivateHost(host) ? 'http' : 'https'}://$s';
  }
  final u = Uri.tryParse(s);
  if (u == null || !u.hasAuthority || u.host.isEmpty || (u.scheme != 'http' && u.scheme != 'https')) {
    return (url: null, error: '주소 모양이 맞지 않아요. 예: https://call.example.kr');
  }
  if (u.scheme == 'http' && !isPrivateHost(u.host)) {
    return (url: null, error: '인터넷 주소는 https 로 써 주세요. http 는 같은 와이파이의 테스트 서버만 돼요');
  }
  // 경로·쿼리는 버리고 서버 주소만 남긴다(/agent 는 앱이 붙여요)
  return (url: '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}', error: null);
}
