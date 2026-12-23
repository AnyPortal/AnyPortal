import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'deque_list.dart';

class LogLine {
  final String text;

  /// Size in the file, including the line break.
  final int bytes;

  /// False when the file ended before a line break, so the line may still grow.
  final bool isComplete;

  const LogLine(this.text, this.bytes, {this.isComplete = true});
}

/// Consecutive lines starting at byte offset [start] of a file.
class LogChunk {
  final int start;
  final List<LogLine> lines;

  const LogChunk(this.start, this.lines);
}

/// A bounded range of lines of a log file.
///
/// Reading and applying are separate steps, so that the caller can update
/// state derived from [lines] in the same synchronous block.
class LogWindow {
  final File file;

  /// Bytes per read. Longer lines are cut into pieces of this size.
  final int chunkBytes;
  final int maxLines;
  final int maxBytes;

  final lines = DequeList<LogLine>();
  int _start = 0;
  int _end = 0;

  LogWindow(
    this.file, {
    this.chunkBytes = 64 * 1024,
    this.maxLines = 5000,
    this.maxBytes = 4 * 1024 * 1024,
  });

  /// Byte range of the file covered by [lines].
  int get start => _start;
  int get end => _end;

  int get _maxChunkLines => max(1, maxLines ~/ 4);

  /// Whether a chunk can be added without dropping any line.
  bool get hasRoom =>
      lines.length + _maxChunkLines <= maxLines &&
      _end - _start + chunkBytes <= maxBytes;

  Future<Uint8List> _read(int from, int to) async {
    final raf = await file.open();
    try {
      await raf.setPosition(from);
      return await raf.read(to - from);
    } finally {
      await raf.close();
    }
  }

  /// Read the lines that end at byte offset [offset].
  Future<LogChunk> readBefore(int offset) async {
    int from = max(0, offset - chunkBytes);
    var bytes = await _read(from, offset);
    if (from > 0) {
      // drop the leading partial line, unless it is all there is
      final lineBreak = bytes.indexOf(_lineBreak);
      if (lineBreak != -1 && lineBreak < bytes.length - 1) {
        bytes = Uint8List.sublistView(bytes, lineBreak + 1);
        from += lineBreak + 1;
      }
    }
    var result = _split(bytes);
    if (result.length > _maxChunkLines) {
      final dropped = result.length - _maxChunkLines;
      for (final line in result.take(dropped)) {
        from += line.bytes;
      }
      result = result.sublist(dropped);
    }
    return LogChunk(from, result);
  }

  /// Read the lines following the window, up to file size [size]. An
  /// incomplete last line is read again from its beginning.
  Future<LogChunk> readAfter(int size) async {
    int from = _end;
    if (lines.isNotEmpty && !lines[lines.length - 1].isComplete) {
      from -= lines[lines.length - 1].bytes;
    }
    final to = min(size, from + chunkBytes);
    var bytes = await _read(from, to);
    bool isCut = false;
    if (to < size) {
      final lineBreak = bytes.lastIndexOf(_lineBreak);
      if (lineBreak != -1) {
        bytes = Uint8List.sublistView(bytes, 0, lineBreak + 1);
      } else {
        isCut = true;
      }
    }
    var result = _split(bytes, isCut: isCut);
    if (result.length > _maxChunkLines) {
      result = result.sublist(0, _maxChunkLines);
    }
    return LogChunk(from, result);
  }

  /// Replace all lines.
  void reset(LogChunk chunk) {
    lines.clear();
    lines.addAllLast(chunk.lines);
    _start = chunk.start;
    _end = chunk.start + _size(chunk);
  }

  /// Add the result of [readBefore]. Returns the number of lines dropped from
  /// the end, after adding, to stay within limits.
  int prepend(LogChunk chunk) {
    lines.addAllFirst(chunk.lines);
    _start = chunk.start;
    int dropped = 0;
    while (_isOverLimit) {
      _end -= lines.removeLast().bytes;
      dropped++;
    }
    return dropped;
  }

  /// Add the result of [readAfter]. `replaced` lines were removed from the end
  /// before adding, `dropped` lines from the start after adding.
  ({int replaced, int dropped}) append(LogChunk chunk) {
    int replaced = 0;
    if (chunk.start < _end) {
      _end -= lines.removeLast().bytes;
      replaced = 1;
    }
    lines.addAllLast(chunk.lines);
    _end += _size(chunk);
    int dropped = 0;
    while (_isOverLimit) {
      _start += lines.removeFirst().bytes;
      dropped++;
    }
    return (replaced: replaced, dropped: dropped);
  }

  bool get _isOverLimit =>
      lines.length > maxLines || (lines.length > 1 && _end - _start > maxBytes);

  static const _lineBreak = 0x0A;

  static int _size(LogChunk chunk) =>
      chunk.lines.fold(0, (sum, line) => sum + line.bytes);

  static List<LogLine> _split(Uint8List bytes, {bool isCut = false}) {
    // a cut line or a crashed core can leave invalid UTF-8
    String decode(int from, int to) =>
        utf8.decode(Uint8List.sublistView(bytes, from, to),
            allowMalformed: true);

    final result = <LogLine>[];
    int from = 0;
    while (from < bytes.length) {
      final lineBreak = bytes.indexOf(_lineBreak, from);
      if (lineBreak == -1) {
        result.add(LogLine(decode(from, bytes.length), bytes.length - from,
            isComplete: isCut));
        break;
      }
      result.add(LogLine(decode(from, lineBreak), lineBreak + 1 - from));
      from = lineBreak + 1;
    }
    return result;
  }
}
