import 'dart:async';
import 'dart:io';

import 'package:filemover/l10n/generated/app_localizations_en.dart';
import 'package:filemover/l10n/generated/app_localizations_zh.dart';
import 'package:filemover/languages.dart';
import 'package:filemover/localized_diagnostics.dart';
import 'package:filemover/main.dart';
import 'package:filemover/migration_service.dart';
import 'package:filemover/version.dart';
import 'package:filemover/window_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class FakeWindow implements WindowGuard {
  bool busy = false;
  int closed = 0;
  void Function()? requestClose;
  @override
  set onCloseRequested(void Function()? callback) => requestClose = callback;
  @override
  Future<void> setBusy(bool value) async => busy = value;
  @override
  Future<void> close() async => closed++;
}

class FakeService implements MigrationService {
  final window = FakeWindow();
  final calls = <String>[];
  List<JsonMap> history = [];
  bool fail = false;
  Completer<void>? moving;
  void Function(JsonMap)? report;
  @override
  Future<String?> pickFolder() async => r'C:\Example';
  @override
  Future<void> cancel() async {
    calls.add('cancel');
  }

  @override
  Future<dynamic> run(
    String action, {
    String? source,
    String? parent,
    String? id,
    void Function(JsonMap)? onProgress,
  }) async {
    calls.add(action);
    if (action == 'preflight' || action == 'undoPreflight') {
      if (fail) throw const MigrationException('Insufficient disk space');
      return {
        'source': source ?? r'D:\Moved\Example',
        'parent': parent ?? r'C:\Games',
        'destination': r'D:\Moved\Example',
        'files': 2,
        'bytes': 1024,
        'required': 268436480,
        'free': 1000000000,
      };
    }
    if (action == 'move' && moving != null) {
      report = onProgress;
      await moving!.future;
    }
    if (action == 'recover') history = [];
    return history;
  }
}

Future<void> checkFolders(WidgetTester tester, FakeService service) async {
  await tester.pumpWidget(MyApp(service: service, window: service.window));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).at(0), r'C:\Games\Example');
  await tester.enterText(find.byType(TextField).at(1), r'D:\Moved');
  await tester.pump();
  await tester.tap(find.text('Check folders'));
  await tester.pumpAndSettle();
}

Future<void> startMove(WidgetTester tester, FakeService service) async {
  await tester.binding.setSurfaceSize(const Size(1200, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  service.moving = Completer<void>();
  await checkFolders(tester, service);
  await tester.tap(find.text('Apply move'));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(Checkbox));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Confirm and move'));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  test('displayed version matches pubspec', () {
    final version = RegExp(
      r'^version: ([\d.]+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    expect(appVersion, version);
  });

  testWidgets('progress bar shows overall progress', (tester) async {
    final service = FakeService();
    await startMove(tester, service);
    service.report!({
      'phase': 'Copying',
      'path': 'a.bin',
      'work': 42,
      'workTotal': 100,
    });
    await tester.pump();
    expect(find.text('Copying · 42%'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.42,
    );
    service.moving!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('closing during a move asks, stops safely, then exits', (
    tester,
  ) async {
    final service = FakeService();
    await startMove(tester, service);

    expect(service.window.busy, isTrue);
    service.window.requestClose!();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Keep working'));
    await tester.pump(const Duration(seconds: 1));
    expect(service.calls, isNot(contains('cancel')));

    // Confirmed before any progress arrived: cancel at the first chance.
    service.window.requestClose!();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Stop safely and close'));
    await tester.pump(const Duration(seconds: 1));
    expect(service.calls, isNot(contains('cancel')));
    service.report!({'phase': 'Copying', 'path': 'a.bin'});
    service.report!({'phase': 'Copying', 'path': 'b.bin'});
    await tester.pump();
    expect(service.calls.where((c) => c == 'cancel').length, 1);
    expect(service.window.closed, 0);

    service.moving!.complete();
    await tester.pumpAndSettle();
    expect(service.window.closed, 1);
  });

  testWidgets('window can close freely when no files are changing', (
    tester,
  ) async {
    final service = FakeService();
    await startMove(tester, service);
    expect(service.window.busy, isTrue);
    service.moving!.complete();
    await tester.pumpAndSettle();
    expect(service.window.busy, isFalse);
    expect(service.window.closed, 0);
  });

  testWidgets('a stopped move fills in its folders after a restart', (
    tester,
  ) async {
    final service = FakeService()
      ..history = [
        {
          'id': 'test',
          'source': r'C:\Games\Example',
          'destination': r'D:\Moved\Example',
          'state': 'rolledBack',
          'direction': 'move',
          'message': '',
          'started': 'today',
        },
      ];
    await tester.pumpWidget(MyApp(service: service, window: service.window));
    await tester.pumpAndSettle();
    String text(int index) => tester
        .widget<TextField>(find.byType(TextField).at(index))
        .controller!
        .text;
    expect(text(0), r'C:\Games\Example');
    expect(text(1), r'D:\Moved');
  });

  test('data folder falls back to the user profile', () {
    expect(
      fileMoverDirectory({'LOCALAPPDATA': r'C:\Local'}),
      r'C:\Local\FileMover',
    );
    expect(
      fileMoverDirectory({'USERPROFILE': r'C:\Users\Me'}),
      r'C:\Users\Me\AppData\Local\FileMover',
    );
    expect(() => fileMoverDirectory({}), throwsA(isA<MigrationException>()));
  });

  test('diagnostics keep recovery notes, paths, and free space', () {
    final zh = AppLocalizationsZh(), en = AppLocalizationsEn();
    const space =
        'Insufficient disk space. Need 1073741824 bytes; available 1048576.';
    expect(
      localizedDiagnostic(space, zh, bytes),
      '磁盘空间不足 · 需要 1.0 GiB · 可用 1.0 MiB',
    );
    const failed =
        r'D:\a.txt: Access is denied. Original folder restored. Any staging/destination copy is retained for inspection.';
    expect(localizedDiagnostic(failed, en, bytes), failed);
    expect(
      localizedDiagnostic(failed, zh, bytes),
      'D:\\a.txt: Access is denied. ${zh.originalFolderRestoredAnyStagingDestination}',
    );
    const exists = r'The final destination already exists: D:\Moved\Example';
    expect(
      localizedDiagnostic(exists, zh, bytes),
      '${zh.theFinalDestinationAlreadyExists} D:\\Moved\\Example',
    );
    expect(localizedDiagnostic('Something else', zh, bytes), isNull);
  });

  testWidgets('success message follows a language change', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final languages = AppLanguages.english();
    await tester.pumpWidget(
      MyApp(service: FakeService(), window: FakeWindow(), languages: languages),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), r'C:\Games\Example');
    await tester.enterText(find.byType(TextField).at(1), r'D:\Moved');
    await tester.pump();
    await tester.tap(find.text('Check folders'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply move'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm and move'));
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsEn().migrationVerifiedTheOriginalPathNow),
      findsOneWidget,
    );
    await languages.select('zh');
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsZh().migrationVerifiedTheOriginalPathNow),
      findsOneWidget,
    );
  });

  testWidgets('unreadable history entry is shown and does not block moves', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = FakeService()
      ..history = [
        {
          'id': 'broken',
          'source': null,
          'destination': null,
          'state': 'unreadable',
          'backup': r'C:\Data\broken.json',
          'message': 'Invalid JSON',
          'started': 'today',
        },
      ];
    await checkFolders(tester, service);
    expect(find.text('Unreadable history entry'), findsOneWidget);
    expect(find.text(r'C:\Data\broken.json'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply move'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('move requires explicit second confirmation and acknowledgment', (
    tester,
  ) async {
    final service = FakeService();
    await checkFolders(tester, service);
    await tester.tap(find.text('Apply move'));
    await tester.pumpAndSettle();
    expect(find.text('Double-check migration'), findsOneWidget);
    expect(service.calls, isNot(contains('move')));
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Confirm and move'),
    );
    expect(button.onPressed, isNull);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm and move'));
    await tester.pumpAndSettle();
    expect(service.calls.where((c) => c == 'move').length, 1);
  });

  testWidgets('cancel confirmation does not move files', (tester) async {
    final service = FakeService();
    await checkFolders(tester, service);
    await tester.tap(find.text('Apply move'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.calls, isNot(contains('move')));
  });

  testWidgets('editing paths invalidates preflight', (tester) async {
    final service = FakeService();
    await checkFolders(tester, service);
    await tester.enterText(find.byType(TextField).at(1), r'E:\Other');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply move'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('validation failure is visible and prevents moving', (
    tester,
  ) async {
    final service = FakeService()..fail = true;
    await checkFolders(tester, service);
    await tester.ensureVisible(find.text('Insufficient disk space'));
    expect(find.text('Insufficient disk space'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply move'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('unfinished journal blocks new moves and offers recovery', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = FakeService()
      ..history = [
        {
          'id': 'test',
          'source': r'C:\Games\Example',
          'destination': r'D:\Moved\Example',
          'state': 'copying',
          'direction': 'move',
          'message': '',
          'started': 'today',
        },
      ];
    await tester.pumpWidget(MyApp(service: service, window: service.window));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).enabled,
      isFalse,
    );
    await tester.scrollUntilVisible(
      find.text('Recover original location'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Recover original location'));
    await tester.pumpAndSettle();
    expect(service.calls, contains('recover'));
  });

  testWidgets('undo also requires second confirmation', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = FakeService()
      ..history = [
        {
          'id': 'test',
          'source': r'C:\Games\Example',
          'destination': r'D:\Moved\Example',
          'state': 'complete',
          'direction': 'move',
          'message': '',
          'started': 'today',
        },
      ];
    await tester.pumpWidget(MyApp(service: service, window: service.window));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Undo migration'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Undo migration'));
    await tester.pumpAndSettle();
    expect(find.text('Double-check undo'), findsOneWidget);
    expect(service.calls, contains('undoPreflight'));
    expect(service.calls, isNot(contains('undo')));
  });
}
