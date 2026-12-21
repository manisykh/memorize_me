import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:provider/provider.dart';
import '../lms/repositories/lms_repository.dart';
import '../providers/wordbook_manager.dart';
import '../services/file_share_service.dart';
import '../services/platform_files.dart';
import '../services/csv_service.dart';
import '../themes/memorize_identity.dart';

class BackupControls extends StatefulWidget {
  const BackupControls({super.key, required this.leading});

  final Widget leading;
  @override
  State<BackupControls> createState() => _BackupControlsState();
}

class _BackupControlsState extends State<BackupControls> {
  final _expansion = ExpansibleController();
  bool busy = false;

  @override
  void dispose() {
    _expansion.dispose();
    super.dispose();
  }

  Future<void> run(String action) async {
    if (busy) return;
    final manager = context.read<WordbookManager>();
    final store = context.read<LmsRepository>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => busy = true);
    try {
      if (action == 'csv') {
        await context.read<CsvService>().exportCsv(
          manager.activeWordbook!.dbFileName,
        );
      } else if (action == 'save') {
        final bytes = utf8.encode(
          encodeBooks(await store.readBooks(manager.wordbooks.toList())),
        );
        final name = 'wordbooks-${DateTime.now().millisecondsSinceEpoch}.json';
        if (kIsWeb) {
          download(name, bytes);
        } else {
          await shareStudyFiles([
            XFile.fromData(bytes, name: name, mimeType: 'application/json'),
          ], name);
        }
      } else {
        final file = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['json'],
          withData: true,
        );
        if (file == null || !mounted) return;
        final books = decodeBooks(
          utf8.decode(file.files.single.bytes!),
          manager.wordbooks.map((b) => b.name).toSet(),
        );
        final confirm = await showDialog<bool>(
          context: context,
          builder:
              (dialog) => AlertDialog(
                title: const Text('단어장 복원'),
                content: Text(
                  '단어장 ${books.length}개 · 단어 ${books.fold<int>(0, (n, b) => n + b.words.length)}개를 추가합니다. 기존 단어장은 유지됩니다.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('취소'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('복원'),
                  ),
                ],
              ),
        );
        if (confirm != true) return;
        await store.restoreBooks(books);
        await manager.refreshAfterRestore();
        messenger.showSnackBar(const SnackBar(content: Text('단어장을 복원했습니다.')));
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is FormatException
                ? e.message
                : '파일 처리에 실패했습니다. 저장 공간과 파일을 확인하세요.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<WordbookManager>();
    final theme = Theme.of(context);
    final identity = MemorizeIdentity.of(theme);
    final canBackup = !busy && manager.wordbooks.isNotEmpty;
    final canExportCsv = !busy && manager.activeWordbook != null;

    Widget actionIcon(IconData icon, {required bool enabled}) {
      return Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: enabled ? identity.softInfo : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          icon,
          size: 19,
          color: enabled ? identity.primaryAction : theme.disabledColor,
        ),
      );
    }

    return ExpansionTile(
      // 설정 화면의 스크롤 위치와 펼침 상태가 같은 저장 키를 쓰지 않도록 한다.
      key: const PageStorageKey<String>('wordbook-backup-expansion'),
      controller: _expansion,
      trailing: ListenableBuilder(
        listenable: _expansion,
        builder: (context, child) => AnimatedRotation(
          turns: _expansion.isExpanded ? 0.25 : 0,
          duration: const Duration(milliseconds: 180),
          child: child,
        ),
        child: Icon(
          CupertinoIcons.chevron_right,
          color: identity.mutedInk,
          size: 18,
        ),
      ),
      tilePadding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
      leading: SizedBox(
        width: 48,
        height: 48,
        child: Center(child: widget.leading),
      ),
      iconColor: identity.mutedInk,
      collapsedIconColor: identity.mutedInk,
      shape: Border(bottom: BorderSide(color: identity.border)),
      title: Text(
        '단어장 백업 및 복원',
        style: theme.textTheme.titleMedium?.copyWith(
          color: identity.ink,
          fontSize: 17,
          fontWeight: FontWeight.w900,
        ),
      ),
      subtitle: Text(
        'JSON 백업·복원과 CSV·XLSX 파일 관리',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: identity.mutedInk,
          height: 1.3,
          fontWeight: FontWeight.w600,
        ),
      ),
      children: [
        if (kIsWeb)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: Text(
              '사이트 데이터를 삭제하면 단어장이 사라질 수 있습니다. JSON 파일을 별도로 보관하세요.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: identity.mutedInk,
              ),
            ),
          ),
        if (busy) const LinearProgressIndicator(),
        ListTile(
          leading: actionIcon(CupertinoIcons.archivebox, enabled: canBackup),
          title: const Text('전체 단어장 JSON 백업'),
          subtitle: const Text('단어와 복습 상태 포함 · 학습 세션 기록 제외'),
          enabled: canBackup,
          onTap: () => run('save'),
        ),
        ListTile(
          leading: actionIcon(
            CupertinoIcons.arrow_counterclockwise,
            enabled: !busy,
          ),
          title: const Text('JSON 백업 복원'),
          enabled: !busy,
          onTap: () => run('restore'),
        ),
        ListTile(
          leading: actionIcon(
            CupertinoIcons.square_arrow_up,
            enabled: canExportCsv,
          ),
          title: const Text('현재 단어장 CSV 내보내기'),
          enabled: canExportCsv,
          onTap: () => run('csv'),
        ),
        ListTile(
          leading: actionIcon(CupertinoIcons.square_arrow_down, enabled: !busy),
          title: const Text('CSV · XLSX 가져오기'),
          enabled: !busy,
          onTap: () => manager.createNewWordbookFromCsv(context),
        ),
      ],
    );
  }
}
