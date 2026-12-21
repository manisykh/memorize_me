import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memorize_app/providers/word_list_provider.dart';
import 'package:memorize_app/providers/wordbook_manager.dart';
import 'package:memorize_app/services/database_service.dart';
import 'package:memorize_app/widgets/backup_controls.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('설정 재진입 시 스크롤 위치와 백업 메뉴 상태를 복원한다', (tester) async {
    final db = DatabaseService();
    final words = WordListNotifier(db);
    final manager = WordbookManager(db, words);
    final bucket = PageStorageBucket();
    const settingsKey = PageStorageKey<String>('memorize-settings-identity-v1');

    Future<void> showSettings(bool visible) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider.value(
            value: manager,
            child: Scaffold(
              body: PageStorage(
                bucket: bucket,
                child:
                    visible
                        ? const SingleChildScrollView(
                          key: settingsKey,
                          child: BackupControls(
                            leading: Icon(Icons.archive_outlined),
                          ),
                        )
                        : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showSettings(true);
    expect(find.byIcon(Icons.archive_outlined), findsOneWidget);
    final arrow = find.ancestor(
      of: find.byIcon(CupertinoIcons.chevron_right),
      matching: find.byType(AnimatedRotation),
    );
    expect(tester.widget<AnimatedRotation>(arrow).turns, 0);
    await tester.tap(find.text('단어장 백업 및 복원'));
    await tester.pumpAndSettle();
    await showSettings(false);
    await showSettings(true);

    expect(tester.takeException(), isNull);
    expect(find.text('JSON 백업 복원'), findsOneWidget);
    expect(tester.widget<AnimatedRotation>(arrow).turns, 0.25);
    expect(find.byIcon(CupertinoIcons.archivebox), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.arrow_counterclockwise), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.square_arrow_up), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.square_arrow_down), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    manager.dispose();
    words.dispose();
  });
}
