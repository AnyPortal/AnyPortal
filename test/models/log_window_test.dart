import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:anyportal/models/log_window.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('log_window_test');
    file = File('${dir.path}/test.log');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  List<String> texts(LogWindow window) =>
      window.lines.toList().map((line) => line.text).toList();

  Future<void> loadTail(LogWindow window) async =>
      window.reset(await window.readBefore(file.lengthSync()));

  test('pages backward and forward without losing or splitting lines',
      () async {
    final all = List.generate(500, (i) => 'строка $i 日志');
    file.writeAsStringSync('${all.join('\n')}\n');
    final size = file.lengthSync();
    final window = LogWindow(file, chunkBytes: 257, maxLines: 40);

    void expectConsistent() {
      final first = all.indexOf(texts(window).first);
      expect(texts(window), all.sublist(first, first + window.lines.length));
      expect(window.lines.length, lessThanOrEqualTo(40));
      expect(window.start,
          utf8.encode(all.take(first).map((l) => '$l\n').join()).length);
    }

    await loadTail(window);
    expect(texts(window).last, all.last);
    while (window.start > 0) {
      window.prepend(await window.readBefore(window.start));
      expectConsistent();
    }
    expect(texts(window).first, all.first);
    while (window.end < size) {
      window.append(await window.readAfter(size));
      expectConsistent();
    }
    expect(texts(window).last, all.last);
  });

  test('re-reads a last line that had no line break yet', () async {
    file.writeAsStringSync('one\ntw');
    final window = LogWindow(file);
    await loadTail(window);
    expect(texts(window), ['one', 'tw']);

    file.writeAsStringSync('o\nthree\n', mode: FileMode.append);
    final change = window.append(await window.readAfter(file.lengthSync()));
    expect(change.replaced, 1);
    expect(texts(window), ['one', 'two', 'three']);
    expect(window.end, file.lengthSync());
  });

  test('cuts lines longer than a chunk', () async {
    file.writeAsStringSync('a\n${'x' * 100}\nb\n');
    final size = file.lengthSync();
    final window = LogWindow(file, chunkBytes: 16);
    await loadTail(window);
    while (window.start > 0) {
      window.prepend(await window.readBefore(window.start));
    }
    expect(texts(window).join(), 'a${'x' * 100}b');

    window.reset(const LogChunk(0, []));
    while (window.end < size) {
      window.append(await window.readAfter(size));
    }
    expect(texts(window).join(), 'a${'x' * 100}b');
  });

  test('stays within the byte limit', () async {
    file.writeAsStringSync('0123456789\n' * 100);
    final size = file.lengthSync();
    final window = LogWindow(file, chunkBytes: 64, maxBytes: 200);
    while (window.end < size) {
      window.append(await window.readAfter(size));
      expect(window.end - window.start, lessThanOrEqualTo(200));
    }
  });

  test('tolerates invalid UTF-8 and empty files', () async {
    file.writeAsBytesSync([]);
    final window = LogWindow(file);
    await loadTail(window);
    expect(window.lines.isEmpty, true);

    file.writeAsBytesSync([0x61, 0xE6, 0x0A, 0x62, 0x0A]);
    window.append(await window.readAfter(5));
    expect(texts(window), ['a\uFFFD', 'b']);
  });
}
