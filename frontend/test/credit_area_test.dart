import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:university_path_frontend/features/api/student_academic_api.dart';
import 'package:university_path_frontend/features/graduation/student_academic_page.dart';
import 'package:university_path_frontend/features/records/personal_record_codec.dart';
import 'package:university_path_frontend/features/records/personal_record_repository.dart';
import 'package:university_path_frontend/features/records/personal_repository_scope.dart';

import 'student_academic_integration_test.dart' as fixture;

const _language = '교양 과목 › 선택 › 외국어';
const _other = '교양 과목 › 선택 › 기타';

/// One finer 교양 column under review because 영어 I has no 세부 영역 yet.
class AreaTransport extends fixture.AcademicTransport {
  var progressReads = 0;
  var placed = false;
  @override
  Future<Map<String, dynamic>?> request(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final value = await super.request(method, path, body);
    if (Uri.parse(path).path.endsWith('academic-credit-progress')) {
      progressReads++;
      final table = (value!['tables'] as List)[0] as Map<String, dynamic>;
      table['areas'] = [
        for (final (id, path) in [('column', _language), ('other', _other)])
          {
            'header_id': id,
            'path': path,
            'categories': ['교양필수', '교양선택'],
          },
      ];
      // The fixture's maps are typed by their literals: change them in place.
      final cell = (table['cells'] as List)[0] as Map;
      cell['status'] = placed ? 'not_satisfied' : 'needs_review';
      cell['evidence'] = [
        {
          'record_id': 'english',
          'title': '영어 I',
          'state': placed ? 'included' : 'needs_review',
          'reason': placed ? 'transcript_category' : 'area_required',
          if (placed) 'credits': '2',
        },
      ];
    }
    return value;
  }
}

PersonalRecord _course(
  String id,
  String title,
  String category, {
  String completion = '이수 완료',
  String area = '',
}) => PersonalRecord(
  id: id,
  values: {
    'title': title,
    'term': '2024-1',
    'category': category,
    'credits': '2',
    'completion': completion,
    'area': area,
  },
);

void main() {
  test('세부 영역 travels to the server and back, short labels drop the top', () {
    const codec = PersonalRecordCodec(PersonalRecordKind.course);
    expect(codec.fields['area'], 'area');
    expect(creditAreaLabel(_language), '선택 › 외국어');
    expect(creditAreaLabel('교양 › 일반'), '교양 › 일반');
    final progress = AcademicStudentProgress({
      'owner_id': 'owner',
      'activation_id': null,
      'issues': [],
      'links': [],
      'tables': [
        for (final id in ['a', 'b'])
          {
            'requirement_revision_id': id,
            'cells': [],
            'areas': [
              {
                'header_id': 'h',
                'path': _language,
                'categories': ['교양선택'],
              },
            ],
          },
        // An older server without `areas`.
        {'requirement_revision_id': 'c', 'cells': []},
      ],
    });
    expect(progress.allAreas.map((a) => a.path), [_language]);
    expect(progress.areas['c'], isEmpty);
  });

  testWidgets('학점표 places unplaced 교양 courses in a finer column and recounts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final repository = PersonalRecordRepository(PersonalRecordKind.course);
    await repository.load();
    for (final record in [
      _course('english', '영어 I', '교양필수'),
      _course('reading', '문학과상상력', '교양선택', area: _other),
      _course('major', '자료구조', '전공필수'),
      _course('failed', '수학 I', '교양필수', completion: '미이수'),
    ]) {
      await repository.save(record);
    }
    final transport = AreaTransport();
    await fixture.mount(
      tester,
      transport,
      child: PersonalRepositoryScope(
        records: (_) => repository,
        child: StudentAcademicPage(
          api: StudentAcademicApi(transport, 'owner'),
          profile: fixture.profile,
        ),
      ),
    );
    await tester.tap(find.text('학점표').first);
    await tester.pumpAndSettle();
    expect(
      find.text('세부 영역을 고르지 않은 과목 1개 · 고르면 확인 필요 칸이 계산됩니다.'),
      findsOneWidget,
    );
    final open = find.byKey(const ValueKey('credit-area-open'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('칸을 고르지 않은 과목 1개'), findsOneWidget);
    // Only courses of the subtotal's categories that can still count.
    expect(find.byKey(const ValueKey('credit-area-english')), findsOneWidget);
    expect(find.byKey(const ValueKey('credit-area-reading')), findsOneWidget);
    expect(find.byKey(const ValueKey('credit-area-major')), findsNothing);
    expect(find.byKey(const ValueKey('credit-area-failed')), findsNothing);
    final reads = transport.progressReads;
    await tester.tap(find.byKey(const ValueKey('credit-area-english')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '선택 › 외국어').last);
    await tester.pumpAndSettle();
    expect(find.text('모든 과목의 칸을 골랐습니다.'), findsOneWidget);
    transport.placed = true;
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();
    expect(find.text('세부 영역 고르기'), findsOneWidget); // The page button only.
    expect(
      repository.records.firstWhere((r) => r.id == 'english').value('area'),
      _language,
    );
    expect(
      repository.records.firstWhere((r) => r.id == 'reading').value('area'),
      _other,
    );
    expect(transport.progressReads, greaterThan(reads));
    expect(find.text('세부 영역 칸은 과목마다 고른 영역으로 계산합니다.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
