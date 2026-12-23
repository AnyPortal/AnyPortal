import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:anyportal/generated/l10n/app_localizations.dart';
import 'package:anyportal/models/log_window.dart';
import 'package:anyportal/screens/home/logs.dart';
import 'package:anyportal/utils/global.dart';
import 'package:anyportal/widgets/log_highlighter.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('logs_test');
    file = File('${dir.path}/log/core.log')..createSync(recursive: true);
    global.applicationSupportDirectory = dir;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Let real file IO finish and render the result.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 15; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> open(WidgetTester tester,
      {LogWindow Function(File) createWindow = LogWindow.new}) async {
    await tester.runAsync(() => tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LogViewer(createWindow: createWindow),
        )));
    await settle(tester);
  }

  /// Numbers of the lines that are inside the viewport, top to bottom.
  List<int> visible(WidgetTester tester) {
    final view = tester.getRect(find.byType(SingleChildScrollView));
    final result = <int>[];
    for (final element in find.byType(LogHighlighter).evaluate()) {
      final box = element.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.top >= view.top && rect.bottom <= view.bottom) {
        result.add(int.parse(
            (element.widget as LogHighlighter).logLine.split(' ').first));
      }
    }
    return result;
  }

  void expectConsecutive(List<int> numbers) {
    expect(numbers, isNotEmpty);
    expect(numbers,
        List.generate(numbers.length, (i) => numbers.first + i));
  }

  // every 7th line wraps, so that estimated heights are often wrong
  String line(int i) => '$i 日志${i % 7 == 0 ? ' long' * 60 : ''}\n';
  String lines(int from, int to) =>
      [for (int i = from; i < to; i++) line(i)].join();

  testWidgets('opens at the end and follows appended lines', (tester) async {
    file.writeAsStringSync(lines(0, 50000));
    await open(tester);
    expectConsecutive(visible(tester));
    expect(visible(tester).last, 49999);

    file.writeAsStringSync(lines(50000, 50100), mode: FileMode.append);
    await settle(tester);
    expect(visible(tester).last, 50099);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('scrolls to the start and back to the end', (tester) async {
    const count = 1200; // more than the window holds
    file.writeAsStringSync(lines(0, count));
    late LogWindow window;
    await open(tester,
        createWindow: (file) =>
            window = LogWindow(file, chunkBytes: 8192, maxLines: 600));

    final scrollable = find.byType(SingleChildScrollView);
    int steps = 0;
    int previous = visible(tester).first;
    while (previous > 0 && steps++ < 2000) {
      await tester.drag(scrollable, const Offset(0, 400), warnIfMissed: false);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)));
      await tester.pump();
      await tester.pump();
      final numbers = visible(tester);
      expectConsecutive(numbers);
      final first = numbers.first;
      expect(previous - first, inInclusiveRange(0, 40));
      previous = first;
    }
    expect(visible(tester).first, 0);
    expect(window.end, lessThan(file.lengthSync()));

    // appending must not move the view
    file.writeAsStringSync(lines(count, count + 10), mode: FileMode.append);
    await settle(tester);
    expect(visible(tester).first, 0);

    steps = 0;
    int last = visible(tester).last;
    while (last < count + 9 && steps++ < 2000) {
      await tester.drag(scrollable, const Offset(0, -400), warnIfMissed: false);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)));
      await tester.pump();
      await tester.pump();
      final numbers = visible(tester);
      expectConsecutive(numbers);
      last = numbers.last;
    }
    expect(visible(tester).last, count + 9);
    expect(window.start, greaterThan(0));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reloads after truncation', (tester) async {
    file.writeAsStringSync(lines(0, 5000));
    await open(tester);
    file.writeAsStringSync(lines(0, 5));
    await settle(tester);
    expect(visible(tester), [0, 1, 2, 3, 4]);

    await tester.pumpWidget(const SizedBox());
  });
}
