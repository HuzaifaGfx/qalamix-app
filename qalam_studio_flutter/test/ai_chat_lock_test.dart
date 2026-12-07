// AI Chat lock — the feature was locked until the Play Store update
// (decided 2026-12-04, Huzaifa's call) and unlocked 2026-12-07
// (Huzaifa's call: "Chat bhi unlock kar do"). While unlocked:
//   * the Home tile shows a chat icon + "Ask AI • Edit with chat",
//   * tapping it opens the chat (onAiChat IS called),
//   * no lock message is shown.
// Relocking is a one-line change: flip kAiChatLocked to true in
// lib/ui/ai_chat_screen.dart. No chat code is deleted.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/ui/ai_chat_screen.dart';
import 'package:qalam_studio/ui/home_screen.dart';

void main() {
  group('AI Chat lock', () {
    test('lock flag is off', () {
      // Tripwire: if this is flipped to true, the unlock tests below
      // fail too — update them together when the feature relocks.
      expect(kAiChatLocked, isFalse);
      expect(kAiChatLockedMessage,
          'AI Chat will unlock in the next Play Store update.');
    });

    testWidgets('unlocked Home tile shows chat icon, opens chat',
        (tester) async {
      var aiChatOpened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QalamixHomeScreen(
              projects: const [],
              thumbnailFor: (_) => null,
              onCreate: () {},
              onRemoveBackground: () {},
              onEnhance: () {},
              onOpenTemplates: () {},
              onUseTemplate: (_) {},
              onOpenProject: (_) {},
              onSeeAllProjects: () {},
              onOpenDocsTools: () {},
              onFontPicker: () {},
              onNotificationsTap: () {},
              onAiChat: () => aiChatOpened = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unlocked visuals: chat icon + unlocked subtitle, no lock.
      expect(find.byIcon(Icons.lock_rounded), findsNothing);
      expect(find.byIcon(Icons.chat_rounded), findsOneWidget);
      expect(find.text('AI Chat'), findsOneWidget);
      expect(find.text('Ask AI • Edit with chat'), findsOneWidget);

      // Tapping opens the chat.
      await tester.ensureVisible(find.text('AI Chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AI Chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(kAiChatLockedMessage), findsNothing);
      expect(aiChatOpened, isTrue);
    });
  });
}
