import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:path/path.dart' as p;

import '../../extensions/localization.dart';
// import '../../utils/logger.dart';
import '../../models/block_queue.dart';
import '../../models/counted_circular_buffer.dart';
import '../../models/log_window.dart';
import '../../utils/global.dart';
import '../../utils/method_channel.dart';
import '../../utils/prefs.dart';
import '../../utils/runtime_platform.dart';
import '../../widgets/log_highlighter.dart';

class LogViewer extends StatefulWidget {
  /// Replaceable so that tests can use a small window.
  final LogWindow Function(File file) createWindow;

  const LogViewer({super.key, this.createWindow = LogWindow.new});

  @override
  State<LogViewer> createState() => _LogViewerState();
}

class _LogViewerState extends State<LogViewer> {
  File? _logFile;
  LogWindow? _window;
  int _fileSize = 0;

  final ScrollController _scrollController = ScrollController();

  // Store real measured line heights
  final _measuredHeights = BlockDeque();

  static const double _defaultLineHeight = 24.0; // fallback if not measured yet
  static const int _bufferLines = 20;

  double _viewportHeight = 0;

  /// When following the log, unread text beyond this size is skipped.
  static const int _maxCatchUpBytes = 1024 * 1024;

  final _recentLinesHeight = CountedCircularBuffer<double>(16);
  double getEstimatedLineHeight() {
    return _recentLinesHeight.mostFrequent ?? _defaultLineHeight;
  }

  int get _lineCount => _window?.lines.length ?? 0;

  bool get _isNearTop =>
      _scrollController.hasClients &&
      _scrollController.offset < 2 * _viewportHeight;

  bool get _isNearBottom =>
      _scrollController.hasClients &&
      _scrollController.offset > _getBottomTarget() - 2 * _viewportHeight;

  bool _isSyncing = false;
  bool _shouldSyncAgain = false;

  /// Load whatever the scroll position and the file size call for. Calls made
  /// during a running sync are merged into one more run.
  Future<void> _sync() async {
    _shouldSyncAgain = true;
    if (_isSyncing) return;
    _isSyncing = true;
    try {
      while (_shouldSyncAgain && mounted) {
        _shouldSyncAgain = false;
        await _syncOnce();
      }
    } on FileSystemException {
      // The file can disappear at any time. Do not log: the app log may be the
      // file on screen, and writing to it would trigger another sync.
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> _syncOnce() async {
    final window = _window;
    if (window == null) return;
    bool isStale() => !mounted || window != _window;

    final size = await window.file.length();
    if (isStale()) return;
    _fileSize = size;

    // log was truncated, e.g. on reconnect
    final isTruncated = size < window.end;
    if (isTruncated) shouldSnap = true;

    if (isTruncated ||
        window.lines.isEmpty ||
        (shouldSnap && size - window.end > _maxCatchUpBytes)) {
      final chunk = await window.readBefore(size);
      if (isStale()) return;
      setState(() {
        window.reset(chunk);
        _measuredHeights.clear();
        _measuredHeights.addAllLast(_estimateHeights(chunk));
      });
      _autoSnap(force: true);
      return;
    }

    if (!shouldSnap && _isNearTop && window.start > 0) {
      final chunk = await window.readBefore(window.start);
      if (isStale() || chunk.lines.isEmpty) return;
      setState(() => _prepend(window, chunk));
    } else if (window.end < size &&
        (shouldSnap || _isNearBottom || window.hasRoom)) {
      final chunk = await window.readAfter(size);
      if (isStale() || chunk.lines.isEmpty) return;
      setState(() => _append(window, chunk));
      _autoSnap();
    } else {
      return;
    }

    // one chunk may not be enough, check again once it is laid out
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  List<double> _estimateHeights(LogChunk chunk) =>
      List.filled(chunk.lines.length, getEstimatedLineHeight());

  void _prepend(LogWindow window, LogChunk chunk) {
    final dropped = window.prepend(chunk);
    final heights = _estimateHeights(chunk);
    _measuredHeights.addAllFirst(heights);
    for (int i = 0; i < dropped; i++) {
      _measuredHeights.removeLast();
    }
    _shiftScroll(heights.fold(0, (sum, height) => sum + height));
  }

  void _append(LogWindow window, LogChunk chunk) {
    final (:replaced, :dropped) = window.append(chunk);
    for (int i = 0; i < replaced; i++) {
      _measuredHeights.removeLast();
    }
    _measuredHeights.addAllLast(_estimateHeights(chunk));
    double droppedHeight = 0;
    for (int i = 0; i < dropped; i++) {
      droppedHeight += _measuredHeights.removeFront();
    }
    _shiftScroll(-droppedHeight);
  }

  /// Keep the visible lines in place after the content above them changed by
  /// [delta]. Unlike jumpTo, this does not interrupt an ongoing scroll.
  void _shiftScroll(double delta) {
    if (delta == 0 || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    position.correctBy(max(delta, -position.pixels));
  }

  void handleFileChange(MethodCall call) {
    _sync();
  }

  Timer? _timer;
  StreamSubscription? _streamSubscription;

  void _startFileMonitor() {
    final logFile = _logFile;
    if (logFile == null) {
      return;
    } else if (RuntimePlatform.isAndroid || RuntimePlatform.isIOS) {
      mCMan.methodChannel.invokeListMethod(
          'log.core.startWatching', {"filePath": logFile.absolute.path});
      mCMan.addHandler('onFileChange', handleFileChange);
    } else if (RuntimePlatform.isLinux) {
      _streamSubscription = logFile.watch().listen((e) {
        _sync();
      });
    } else {
      // if os does not support file monitoring, e.g. windows and mac do not monitor appending
      _timer = Timer.periodic(const Duration(milliseconds: 500), (timer) {
        _sync();
      });
    }
  }

  void _stopFileMonitor() {
    final logFile = _logFile;
    if (logFile == null) {
      return;
    } else if (RuntimePlatform.isAndroid) {
      mCMan.methodChannel.invokeListMethod(
          'log.core.stopWatching', {"filePath": logFile.absolute.path});
      mCMan.removeHandler('onFileChange', handleFileChange);
    } else if (RuntimePlatform.isLinux) {
      _streamSubscription?.cancel();
    } else {
      // if os does not support file monitoring, e.g. windows and mac do not monitor appending
      _timer?.cancel();
    }
  }

  double _getBottomTarget() {
    return max(
        0,
        _measuredHeights.prefixSum(_lineCount - 1) -
            _viewportHeight +
            _defaultLineHeight);
  }

  /// Whether to follow the end of the log.
  bool shouldSnap = true;
  bool _isSnapping = false;

  /// Scroll down to the end when following. With [force], also scroll up to it,
  /// for when the content was replaced by something shorter.
  void _autoSnap({bool force = false}) {
    if (!shouldSnap) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !shouldSnap || !_scrollController.hasClients) return;
      final target = _getBottomTarget();
      if (force || _scrollController.offset < target) {
        _isSnapping = true;
        _scrollController.jumpTo(target);
        _isSnapping = false;
        setState(() {});
      }
    });
  }

  bool _handleScroll(ScrollNotification notification) {
    // heights may still be changing while snapping, only the user can unfollow
    if (_isSnapping) return true;
    final window = _window;
    if (window == null) return true;
    setState(() {
      shouldSnap = window.end >= _fileSize &&
          notification.metrics.pixels >=
              _getBottomTarget() - _defaultLineHeight;
    });
    if ((_isNearTop && window.start > 0) ||
        (_isNearBottom && window.end < _fileSize)) {
      _sync();
    }
    return true;
  }

  void handleLogsAction(LogsAction action) {
    switch (action) {
      case LogsAction.viewCoreLog:
        setLogFile("core");
        break;
      case LogsAction.viewAppLog:
        setLogFile("app");
        break;
      case LogsAction.viewTun2SocksLog:
        final name = prefs.getBool("tun.useEmbedded")!
            ? "tun2socks.hev_socks5_tunnel"
            : prefs.getBool("cache.tun.inCore")!
                ? "core"
                : "tun2socks.sing_box";
        setLogFile(name);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.loc.logs),
        actions: [
          PopupMenuButton(
            itemBuilder: (context) => LogsAction.values
                .map((action) => PopupMenuItem(
                      value: action,
                      child: Text(action.localized(context)),
                    ))
                .toList(),
            onSelected: (value) => handleLogsAction(value),
          ),
        ],
      ),
      body: Container(
        padding: const EdgeInsets.fromLTRB(8.0, 0, 8.0, 0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            _viewportHeight = constraints.maxHeight;

            return NotificationListener<ScrollNotification>(
              onNotification: _handleScroll,
              child: Scrollbar(
                controller: _scrollController,
                interactive: true,
                // thickness: 8,
                // radius: Radius.circular(4),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  child: SizedBox(
                    height: _lineCount == 0
                        ? 0
                        : _measuredHeights.prefixSum(_lineCount - 1) +
                            _viewportHeight -
                            _defaultLineHeight,
                    child: Stack(
                      children: _buildPreciseVisibleItems(),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  int findNearestSmallerIndex(BlockDeque sortedList, num value) {
    int left = 0;
    int right = sortedList.length - 1;
    int result = -1;

    while (left <= right) {
      int mid = left + ((right - left) >> 1);

      if (sortedList.prefixSum(mid) < value) {
        result = mid;
        left = mid + 1;
      } else {
        right = mid - 1;
      }
    }

    return result;
  }

  List<Widget> _buildPreciseVisibleItems() {
    final List<Widget> visible = [];
    if (_lineCount == 0) {
      return visible;
    }
    final scrollOffset =
        _scrollController.hasClients ? _scrollController.offset : 0.0;

    int firstIndex = findNearestSmallerIndex(_measuredHeights, scrollOffset)
        .clamp(0, _lineCount - 1);
    int lastIndex = firstIndex;
    // Walk forward to cover viewport + buffer
    double visibleHeight = 0.0;
    while (lastIndex < _lineCount && visibleHeight < _viewportHeight) {
      visibleHeight += _measuredHeights[lastIndex];
      lastIndex++;
    }

    firstIndex = (firstIndex - _bufferLines).clamp(0, _lineCount - 1);
    lastIndex = (lastIndex + _bufferLines).clamp(0, _lineCount - 1);

    double topOffset = _measuredHeights.prefixSum(firstIndex - 1);

    for (int i = firstIndex; i <= lastIndex; i++) {
      visible.add(
        Positioned(
          top: topOffset,
          left: 0,
          right: 0,
          child: _MeasuredLine(
            index: i,
            text: _window!.lines[i].text,
            onHeight: (height) {
              _recentLinesHeight.add(height);
              if (i >= _lineCount) return;
              final delta = height - _measuredHeights[i];
              if (delta != 0) {
                final isAboveViewport =
                    _measuredHeights.prefixSum(i) <= _scrollController.offset;
                setState(() {
                  _measuredHeights[i] = height;
                  if (isAboveViewport && !shouldSnap) _shiftScroll(delta);
                });
                _autoSnap();
              }
            },
          ),
        ),
      );

      topOffset += _measuredHeights[i];
    }

    return visible;
  }

  Future<void> setLogFile(String name) async {
    if (RuntimePlatform.isWeb) return;

    final file = File(p.join(
      global.applicationSupportDirectory.path,
      'log',
      '$name.log',
    ));
    if (!await file.exists()) {
      await file.create(recursive: true);
    }
    if (!mounted) return;

    _stopFileMonitor();
    setState(() {
      _logFile = file;
      _window = widget.createWindow(file);
      _fileSize = 0;
      _measuredHeights.clear();
      shouldSnap = true;
    });
    _startFileMonitor();
    await _sync();
  }

  @override
  void initState() {
    super.initState();
    setLogFile("core");
  }

  @override
  void dispose() {
    _stopFileMonitor();
    _scrollController.dispose();
    super.dispose();
  }
}

class _MeasuredLine extends StatefulWidget {
  final int index;
  final String text;
  final ValueChanged<double> onHeight;

  const _MeasuredLine({
    required this.index,
    required this.text,
    required this.onHeight,
  });

  @override
  State<_MeasuredLine> createState() => _MeasuredLineState();
}

class _MeasuredLineState extends State<_MeasuredLine> {
  final GlobalKey _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportSize());
  }

  @override
  void didUpdateWidget(covariant _MeasuredLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportSize());
  }

  void _reportSize() {
    final context = _key.currentContext;
    if (context != null) {
      final box = context.findRenderObject() as RenderBox;
      final height = box.size.height;
      widget.onHeight(height);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
        key: _key,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: LogHighlighter(logLine: widget.text));
  }
}

enum LogsAction {
  viewCoreLog,
  viewAppLog,
  viewTun2SocksLog,
}

extension LogsActionX on LogsAction {
  String localized(BuildContext context) {
    switch (this) {
      case LogsAction.viewCoreLog:
        return context.loc.view_core_log;
      case LogsAction.viewAppLog:
        return context.loc.view_app_log;
      case LogsAction.viewTun2SocksLog:
        return context.loc.view_tun2socks_log;
    }
  }
}
