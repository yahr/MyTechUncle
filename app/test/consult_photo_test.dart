import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytechuncle/screens.dart';

void main() {
  testWidgets('상담 기록 폼: 사진 줄은 글칸에서 빼고 썸네일로 보여요', (t) async {
    final row = {'id': 1, 'customer_id': 7, 'date': '2026-12-07', 'title': '견적', 'content': '이야기\n[사진] https://x.kr/u/a.jpg', 'next_action': ''};
    await t.pumpWidget(MaterialApp(home: ConsultationForm(customerId: 7, row: row)));
    await t.pump();
    expect(find.text('사진 추가'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget); // 썸네일 1장
    expect(find.textContaining('[사진]'), findsNothing); // 글칸에 주소 줄이 안 보여요
    expect(find.text('이야기'), findsOneWidget);
  });

  testWidgets('사진이 6장이면 사진 추가 버튼이 없어요', (t) async {
    final urls = [for (var i = 0; i < 6; i++) '\n[사진] https://x.kr/u/$i.jpg'].join();
    final row = {'id': 1, 'customer_id': 7, 'date': '2026-12-07', 'title': '견적', 'content': '글$urls', 'next_action': ''};
    await t.pumpWidget(MaterialApp(home: ConsultationForm(customerId: 7, row: row)));
    await t.pump();
    expect(find.text('사진 추가'), findsNothing);
  });
}
