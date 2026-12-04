// AI Chat lock — the feature is locked until the next Play Store
// update (decided 2026-12-04, Huzaifa's call). While locked:
//   * the Home tile shows a lock icon + "Locked" subtitle,
//   * tapping it shows "AI Chat will unlock in the next Play Store
//     update." instead of opening the chat (onAiChat is NOT called),
//   * the Studio route guard (_openAiChat) returns early the same way.
// Unlocking is a one-line change: flip kAiChatLocked to false in
// lib/ui/ai_chat_screen.dart. No chat code is deleted.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/ui/ai_chat_screen.dart';
import 'package:qalam_studio/ui/home_screen.dart';

void main() {
  group('AI Chat lock', () {
    test('lock flag is on', () {
      // Tripwire: if this is flipped to false, the lock tests below
      // fail too — update them together when the feature unlocks.
      expect(kAiChatLocked, isTrue);
      expect(kAiChatLockedMessage,
          'AI Chat will unlock in the next Play Store update.');
    });

    testWidgets('locked Home tile shows lock + message, does not open chat',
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

      // Locked visuals: lock icon + locked subtitle, chat title kept.
      expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
      expect(find.text('AI Chat'), findsOneWidget);
      expect(find.text('Locked • Coming in the next update'), findsOneWidget);

      // Tapping shows the unlock message and does NOT open the chat.
      await tester.ensureVisible(find.text('AI Chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AI Chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(kAiChatLockedMessage), findsOneWidget);
      expect(aiChatOpened, isFalse);
    });
  });
}
