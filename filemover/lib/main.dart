import 'dart:io' show File;

import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'languages.dart';
import 'l10n/generated/app_localizations.dart';
import 'localized_diagnostics.dart';
import 'migration_service.dart';
import 'version.dart';
import 'window_guard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final languages = await AppLanguages.load(
    store: WindowsLanguageStore(),
    systemLocale: WidgetsBinding.instance.platformDispatcher.locale
        .toLanguageTag(),
  );
  runApp(
    MyApp(
      service: WindowsMigrationService(),
      window: WindowsWindowGuard(),
      languages: languages,
    ),
  );
}

class MyApp extends StatefulWidget {
  const MyApp({
    super.key,
    required this.service,
    required this.window,
    this.languages,
  });
  final MigrationService service;
  final WindowGuard window;
  final AppLanguages? languages;
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final AppLanguages languages =
      widget.languages ?? AppLanguages.english();
  @override
  void dispose() {
    if (widget.languages == null) languages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: languages,
    builder: (context, _) => MaterialApp(
      title: 'FileMover',
      locale: languages.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: [
        AppLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff245b50)),
        scaffoldBackgroundColor: const Color(0xfff5f7f6),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      home: MigrationPage(
        service: widget.service,
        languages: languages,
        window: widget.window,
      ),
    ),
  );
}

String bytes(num value) {
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  double n = value.toDouble();
  int unit = 0;
  while (n >= 1024 && unit < units.length - 1) {
    n /= 1024;
    unit++;
  }
  return '${n.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

/// Success messages, kept as values so they follow the selected language.
enum _Notice { moved, undone, recovered }

const _cancellablePhases = ['Checking', 'Copying', 'Verifying'];

const _finishedStates = ['complete', 'undone', 'rolledBack', 'unreadable'];

class MigrationPage extends StatefulWidget {
  const MigrationPage({
    super.key,
    required this.service,
    required this.languages,
    required this.window,
  });
  final MigrationService service;
  final WindowGuard window;
  final AppLanguages languages;
  @override
  State<MigrationPage> createState() => _MigrationPageState();
}

class _MigrationPageState extends State<MigrationPage> {
  AppLocalizations get l10n => AppLocalizations.of(context);
  bool _languageBusy = false;

  Future<void> _languageAction(String value) async {
    setState(() {
      _languageBusy = true;
    });
    try {
      await widget.languages.select(value);
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _languageBusy = false;
        });
      }
    }
  }

  Widget _diagnostic(String raw) {
    final summary =
        localizedDiagnostic(raw, l10n, bytes) ??
        (widget.languages.selected == 'en'
            ? raw
            : l10n.operationFailedReviewTheOriginal);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(summary),
        if (summary != raw.trim())
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(l10n.originalDiagnosticDetails),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SelectableText(raw),
              ),
            ],
          ),
      ],
    );
  }

  final _source = TextEditingController(), _parent = TextEditingController();
  List<JsonMap> _history = [];
  JsonMap? _review, _progress;
  bool _busy = false, _cancelRequested = false;
  // True while the worker may be changing folders.
  bool _changingFiles = false, _closing = false, _closeDialogOpen = false;
  String? _message;
  _Notice? _notice;
  bool get _pending =>
      _history.any((r) => !_finishedStates.contains(r['state']));
  @override
  void initState() {
    super.initState();
    widget.window.onCloseRequested = _onCloseRequested;
    _refresh().then((_) => _offerRetry());
  }

  @override
  void dispose() {
    widget.window.onCloseRequested = null;
    _source.dispose();
    _parent.dispose();
    super.dispose();
  }

  List<JsonMap> _records(dynamic value) =>
      (value as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  Future<void> _refresh() => _execute(() async {
    _history = _records(await widget.service.run('history'));
  });

  /// The window was asked to close while files are being changed.
  Future<void> _onCloseRequested() async {
    if (!_changingFiles || _closing || _closeDialogOpen) return;
    _closeDialogOpen = true;
    final close = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.closeWhileWorkingTitle),
        content: Text(l10n.closeWhileWorkingBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.stopSafelyAndClose),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.keepWorking),
          ),
        ],
      ),
    );
    _closeDialogOpen = false;
    if (close != true || !mounted) return;
    if (!_changingFiles) return widget.window.close();
    // Close once the worker has restored the original folder or finished.
    setState(() {
      _closing = true;
    });
    if (_cancellablePhases.contains(_progress?['phase'])) await _cancel();
  }

  Future<void> _cancel() async {
    if (_cancelRequested) return;
    setState(() {
      _cancelRequested = true;
    });
    try {
      await widget.service.cancel();
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = e.toString();
        });
      }
    }
  }

  Future<void> _execute(
    Future<void> Function() action, {
    bool changesFiles = false,
  }) async {
    if (_busy) return;
    _changingFiles = changesFiles;
    setState(() {
      _busy = true;
      _cancelRequested = false;
      _message = null;
      _notice = null;
      _progress = null;
    });
    try {
      if (changesFiles) await widget.window.setBusy(true);
      await action();
    } catch (e) {
      _message = e.toString();
      try {
        _history = _records(await widget.service.run('history'));
      } catch (_) {
        /* Preserve the original error. */
      }
    } finally {
      _changingFiles = false;
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
      if (_closing) {
        await widget.window.close();
      } else if (changesFiles) {
        await widget.window.setBusy(false);
      }
    }
  }

  /// Overall progress, or null while the amount of work is unknown.
  double? get _fraction {
    final total = _progress?['workTotal'] as num? ?? 0;
    return total > 0 ? (_progress!['work'] as num) / total : null;
  }

  String _withPercent(String label) {
    final fraction = _fraction;
    return fraction == null ? label : '$label · ${(fraction * 100).floor()}%';
  }

  void _onProgress(JsonMap value) {
    if (mounted) {
      setState(() {
        _progress = value;
      });
      // Closing was confirmed before the worker could be cancelled.
      if (_closing && _cancellablePhases.contains(value['phase'])) _cancel();
    }
  }

  /// After a restart, fills in the folders of a move that was stopped or failed.
  void _offerRetry() {
    if (!mounted || _history.isEmpty) return;
    final last = _history.first;
    if (last['state'] != 'rolledBack' || last['direction'] != 'move') return;
    if (_source.text.isNotEmpty || _parent.text.isNotEmpty) return;
    setState(() {
      _source.text = last['source'] as String;
      _parent.text = File(last['destination'] as String).parent.path;
    });
  }

  Future<void> _pick(TextEditingController controller) async {
    try {
      final path = await widget.service.pickFolder();
      if (path != null && mounted) {
        setState(() {
          controller.text = path;
          _review = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = e.toString();
        });
      }
    }
  }

  Future<void> _check() => _execute(() async {
    _review = null;
    _review = Map<String, dynamic>.from(
      await widget.service.run(
        'preflight',
        source: _source.text.trim(),
        parent: _parent.text.trim(),
        onProgress: _onProgress,
      ) as Map,
    );
  });
  Future<bool> _confirm(
    JsonMap review, {
    bool undo = false,
    String? original,
  }) async {
    bool acknowledged = false;
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              title: Text(
                undo ? l10n.doubleCheckUndo : l10n.doubleCheckMigration,
              ),
              content: SizedBox(
                width: 560,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        undo
                            ? l10n.moveTheCurrentDataBackTo
                            : l10n.moveThisFolderToTheDestination,
                      ),
                      const SizedBox(height: 20),
                      _detail(l10n.from, review['source'].toString()),
                      _detail(
                        l10n.to,
                        original ?? review['destination'].toString(),
                      ),
                      _detail(
                        l10n.dataSpaceRequired,
                        '${bytes(review['bytes'] as num)} / ${bytes(review['required'] as num)}',
                      ),
                      Text(l10n.everyFileIsCheckedWithSha),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: acknowledged,
                        onChanged: (value) =>
                            update(() => acknowledged = value ?? false),
                        title: Text(l10n.iCheckedBothPathsAndClosed),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: acknowledged
                      ? () => Navigator.pop(context, true)
                      : null,
                  child: Text(undo ? l10n.confirmAndUndo : l10n.confirmAndMove),
                ),
              ],
            ),
          ),
        ) ??
        false;
  }

  Future<void> _move() async {
    final review = _review;
    if (review == null || !await _confirm(review) || !mounted) return;
    await _execute(() async {
      _history = _records(
        await widget.service.run(
          'move',
          source: review['source'] as String,
          parent: review['parent'] as String,
          onProgress: _onProgress,
        ),
      );
      _review = null;
      _notice = _Notice.moved;
    }, changesFiles: true);
  }

  Future<void> _undo(JsonMap record) async {
    JsonMap? review;
    await _execute(() async {
      review = Map<String, dynamic>.from(
        await widget.service.run(
          'undoPreflight',
          id: record['id'] as String,
          onProgress: _onProgress,
        ) as Map,
      );
    });
    if (review == null ||
        !mounted ||
        !await _confirm(
          review!,
          undo: true,
          original: record['source'] as String,
        ) ||
        !mounted) {
      return;
    }
    await _execute(() async {
      _history = _records(
        await widget.service.run(
          'undo',
          id: record['id'] as String,
          onProgress: _onProgress,
        ),
      );
      _notice = _Notice.undone;
    }, changesFiles: true);
  }

  Future<void> _recover(JsonMap record) => _execute(() async {
    _history = _records(
      await widget.service.run(
        'recover',
        id: record['id'] as String,
        onProgress: _onProgress,
      ),
    );
    _notice = _Notice.recovered;
  }, changesFiles: true);
  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        SelectableText(value),
      ],
    ),
  );
  String _date(String raw) {
    final date = DateTime.tryParse(raw)?.toLocal();
    if (date == null) return raw;
    final localizations = MaterialLocalizations.of(context);
    return '${localizations.formatMediumDate(date)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
  }

  Widget _folder(String label, TextEditingController controller) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            enabled: !_busy && !_languageBusy && !_pending,
            onChanged: (_) => setState(() {
              _review = null;
            }),
            decoration: InputDecoration(labelText: label),
          ),
        ),
        const SizedBox(width: 12),
        IconButton.filledTonal(
          tooltip: l10n.browseFolder(label),
          onPressed: _busy || _languageBusy || _pending
              ? null
              : () => _pick(controller),
          icon: const Icon(Icons.folder_open),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('FileMover'),
      actions: [
        PopupMenuButton<String>(
          key: const ValueKey('language-menu'),
          tooltip:
              '${l10n.language} · ${AppLanguages.names[widget.languages.selected]}',
          enabled: !_busy && !_languageBusy,
          icon: const Icon(Icons.language),
          onSelected: _languageAction,
          itemBuilder: (context) => [
            for (final entry in AppLanguages.names.entries)
              CheckedPopupMenuItem(
                value: entry.key,
                checked: widget.languages.selected == entry.key,
                child: Text(entry.value),
              ),
          ],
        ),
        TextButton.icon(
          onPressed: _busy || _languageBusy ? null : _refresh,
          icon: const Icon(Icons.refresh),
          label: Text(l10n.refreshHistory),
        ),
        const SizedBox(width: 16),
      ],
    ),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: ListView(
          padding: const EdgeInsets.all(28),
          children: [
            if (widget.languages.loadWarning)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(l10n.languageSettingsWarning),
              ),
            Text(
              l10n.heading,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            Text(l10n.intro),
            const SizedBox(height: 24),
            if (_pending)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(l10n.anOperationNeedsRecoveryOrCleanup),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _folder(l10n.sourceFolder, _source),
                    _folder(l10n.destinationParentFolder, _parent),
                    Text(l10n.theDestinationWillContainAFolder),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        OutlinedButton.icon(
                          onPressed:
                              _busy ||
                                  _languageBusy ||
                                  _pending ||
                                  _source.text.trim().isEmpty ||
                                  _parent.text.trim().isEmpty
                              ? null
                              : _check,
                          icon: const Icon(Icons.fact_check_outlined),
                          label: Text(l10n.checkFolders),
                        ),
                        FilledButton.icon(
                          onPressed:
                              _busy ||
                                  _languageBusy ||
                                  _pending ||
                                  _review == null
                              ? null
                              : _move,
                          icon: const Icon(Icons.drive_file_move_outline),
                          label: Text(l10n.applyMove),
                        ),
                      ],
                    ),
                    if (_review != null) ...[
                      const Divider(height: 32),
                      _detail(
                        l10n.verifiedDestinationPath,
                        _review!['destination'] as String,
                      ),
                      Text(
                        l10n.fileSummary(
                          _review!['files'] as int,
                          bytes(_review!['bytes'] as num),
                        ),
                      ),
                      Text(
                        l10n.spaceSummary(
                          bytes(_review!['required'] as num),
                          bytes(_review!['free'] as num),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(l10n.checksPassedApplyMoveOpensA),
                    ],
                  ],
                ),
              ),
            ),
            if (_busy)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _withPercent(switch (_progress?['phase']) {
                          'Copying' => l10n.copying,
                          'Verifying' => l10n.verifying,
                          'Recovering' => l10n.recovering,
                          'Switching locations' => l10n.switchingLocations,
                          'Cleaning up' => l10n.cleaningUp,
                          _ => l10n.checkingOperation,
                        }),
                      ),
                      const SizedBox(height: 12),
                      LinearProgressIndicator(value: _fraction),
                      if (_progress != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            _progress!['path'] as String? ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      if (_closing)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(l10n.closingWhenSafe),
                        ),
                      if (_cancellablePhases.contains(_progress?['phase']))
                        TextButton(
                          onPressed: _cancelRequested ? null : _cancel,
                          child: Text(
                            _cancelRequested
                                ? l10n.cancellationRequested
                                : l10n.cancelSafely,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (_message != null)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: _diagnostic(_message!),
                ),
              ),
            if (_notice != null)
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: SelectableText(switch (_notice!) {
                    _Notice.moved => l10n.migrationVerifiedTheOriginalPathNow,
                    _Notice.undone => l10n.undoVerifiedYourCurrentDataIs,
                    _Notice.recovered =>
                      l10n.recoveryCompletedReviewTheOperationDetails,
                  }),
                ),
              ),
            const SizedBox(height: 28),
            Text(
              l10n.historyRecovery,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (_history.isEmpty)
              Text(l10n.migrationsAppearHereInterruptedOperationsCan),
            for (final record in _history) _historyCard(record),
            const SizedBox(height: 24),
            Text(l10n.closeApplicationsUsingTheFolderLive),
            const SizedBox(height: 12),
            Text(
              'FileMover $appVersion',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _unreadableCard(JsonMap r) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.unreadableHistoryEntry,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(l10n.unreadableHistoryHelp(r['id'] as String? ?? '')),
          const SizedBox(height: 12),
          _detail(l10n.historyFile, r['backup'] as String? ?? ''),
          Text(_date(r['started'] as String? ?? '')),
        ],
      ),
    ),
  );

  Widget _historyCard(JsonMap r) {
    final state = r['state'] as String;
    if (state == 'unreadable') return _unreadableCard(r);
    final pending = !_finishedStates.contains(state);
    final cleanup = ['committed', 'cleanupPending'].contains(state);
    final labels = {
      'complete': l10n.completed,
      'undone': l10n.undone,
      'rolledBack': l10n.originalLocationRestored,
      'committed': l10n.verifiedCleanupPending,
      'cleanupPending': l10n.verifiedCleanupPending,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.operationStatus(
                r['direction'] == 'undo' ? l10n.undo : l10n.migration,
                labels[state] ?? l10n.recoveryRequired,
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            _detail(l10n.originalPath, r['source'] as String),
            _detail(l10n.destination, r['destination'] as String),
            Text(_date(r['started'] as String? ?? '')),
            if ((r['message'] as String? ?? '').isNotEmpty)
              _diagnostic(r['message'] as String),
            if (pending || state == 'rolledBack') ...[
              if (r['backup'] != null)
                _detail(l10n.backupPath, r['backup'] as String),
              if (r['stage'] != null)
                _detail(l10n.stagingPath, r['stage'] as String),
            ],
            if (pending)
              FilledButton.tonal(
                onPressed: _busy ? null : () => _recover(r),
                child: Text(
                  cleanup ? l10n.retryCleanup : l10n.recoverOriginalLocation,
                ),
              ),
            if (r['direction'] == 'move' && state == 'complete')
              OutlinedButton(
                onPressed: _busy || _languageBusy || _pending
                    ? null
                    : () => _undo(r),
                child: Text(l10n.undoMigration),
              ),
          ],
        ),
      ),
    );
  }
}
