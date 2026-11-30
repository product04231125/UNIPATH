import 'package:flutter/material.dart';

import '../../shared/credits_format.dart';
import '../../shared/widgets/anchored_select_field.dart';
import '../../shared/widgets/input_dialog.dart';
import '../api/student_academic_api.dart';
import '../records/course/course_term.dart';
import '../records/personal_record_repository.dart';

/// `세부 영역 고르기`: places courses of a subtotal's transcript categories
/// (교양필수·교양선택) in the school's finer credit table columns, e.g.
/// `교양 과목 › 선택 › 외국어`. The transcript does not say which, so nothing is
/// guessed: the student picks. True once any course was saved.
Future<bool> showCreditAreaDialog({
  required BuildContext context,
  required PersonalRecordRepository repository,
  required List<AcademicStudentCreditArea> areas,
}) async =>
    await showInputDialog<bool>(
      context: context,
      builder: (_) => CreditAreaDialog(repository: repository, areas: areas),
    ) ??
    false;

class CreditAreaDialog extends StatefulWidget {
  const CreditAreaDialog({
    super.key,
    required this.repository,
    required this.areas,
  });
  final PersonalRecordRepository repository;
  final List<AcademicStudentCreditArea> areas;
  @override
  State<CreditAreaDialog> createState() => _CreditAreaDialogState();
}

class _CreditAreaDialogState extends State<CreditAreaDialog> {
  final _changes = ValueNotifier(0);
  var _records = <PersonalRecord>[];
  final _choices = <String, String>{};
  var _loading = true, _saving = false, _saved = false;
  String? _error;

  List<AcademicStudentCreditArea> _areasFor(PersonalRecord record) => [
    for (final area in widget.areas)
      if (area.categories.contains(record.value('category'))) area,
  ];

  /// Whether [area] (saved or just picked) is one of this record's columns.
  bool _placed(PersonalRecord record, [String? area]) =>
      _areasFor(record)
          .any((option) => option.path == (area ?? record.value('area')));

  bool get _dirty =>
      _records.any((r) => (_choices[r.id] ?? '') != r.value('area'));

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _changes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.repository.load();
      _adopt();
    } catch (_) {
      _error = '수강 기록을 읽지 못했습니다. 다시 시도하세요.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Courses these columns can hold, not yet placed first; unsaved picks stay.
  void _adopt() {
    final records = [
      for (final record in widget.repository.records)
        if (record.value('completion') != '미이수' && _areasFor(record).isNotEmpty)
          record,
    ];
    int rank(PersonalRecord r) => _placed(r) ? 1 : 0;
    records.sort((a, b) {
      final placed = rank(a).compareTo(rank(b));
      if (placed != 0) return placed;
      final term = a.value('term').compareTo(b.value('term'));
      return term != 0 ? term : a.value('title').compareTo(b.value('title'));
    });
    _records = records;
    for (final record in records) {
      _choices.putIfAbsent(record.id, () => record.value('area'));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    var failed = 0;
    for (final record in _records) {
      final choice = _choices[record.id] ?? '';
      if (choice == record.value('area')) continue;
      try {
        await widget.repository.save(
          PersonalRecord(
            id: record.id,
            values: {...record.values, 'area': choice},
            version: record.version,
          ),
        );
        _saved = true;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    if (failed == 0) {
      Navigator.pop(context, true);
      return;
    }
    // Saved rows now carry new versions; failed ones keep the student's pick.
    setState(() {
      _adopt();
      _saving = false;
      _error = '$failed개 과목을 저장하지 못했습니다. 고른 값은 그대로 두었습니다. 다시 저장하세요.';
    });
  }

  Widget _row(PersonalRecord record) {
    final options = _areasFor(record);
    final current = _choices[record.id] ?? '';
    final credits = record.value('credits');
    final select = AnchoredSelectField<String>(
      key: ValueKey('credit-area-${record.id}'),
      value: current,
      label: '세부 영역',
      compact: true,
      options: [
        const SelectOption('', '미지정'),
        for (final area in options) SelectOption(area.path, area.label),
        if (current.isNotEmpty && !options.any((a) => a.path == current))
          SelectOption(current, '${creditAreaLabel(current)} · 지금 학점표에 없는 칸'),
      ],
      onChanged: (value) {
        setState(() => _choices[record.id] = value);
        _changes.value++;
      },
    );
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(record.value('title')),
        Text(
          [
            if (record.value('term').isNotEmpty)
              CourseTerm.parse(record.value('term')).label,
            if (credits.isNotEmpty) formatCreditsLabel(credits),
            record.value('category'),
            if (record.value('completion').isNotEmpty)
              record.value('completion'),
          ].join(' · '),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 520
            ? Row(
                children: [
                  Expanded(child: about),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 260,
                    child: IgnorePointer(ignoring: _saving, child: select),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  about,
                  const SizedBox(height: 6),
                  IgnorePointer(ignoring: _saving, child: select),
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _records.where((r) => !_placed(r, _choices[r.id])).length;
    return InputDialog(
      changes: _changes,
      saving: _saving,
      hasContent: () => _dirty,
      hasUnsavedChanges: () => _dirty,
      title: const Text('세부 영역 고르기'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '성적표 이수구분만으로는 학점표의 어느 칸인지 알 수 없는 과목입니다. '
            '성적표나 수강편람의 영역을 보고 칸을 고르면 그 칸에 산입합니다.',
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_records.isEmpty && _error == null)
            const Text('세부 영역을 고를 과목이 없습니다.')
          else ...[
            if (_records.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  waiting == 0 ? '모든 과목의 칸을 골랐습니다.' : '칸을 고르지 않은 과목 $waiting개',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            for (final record in _records) _row(record),
          ],
          if (_error case final error?)
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        if (!_loading && _records.isEmpty && _error != null)
          TextButton(onPressed: _load, child: const Text('다시 읽기')),
        TextButton(
          onPressed: _saving
              ? null
              : () => InputDialog.cancel<bool>(context, _saved),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: _saving || _loading || !_dirty ? null : _save,
          child: Text(_saving ? '저장 중…' : '저장'),
        ),
      ],
    );
  }
}
