import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:anyportal/utils/log_process_output.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('log_process_output_test');
    file = File(p.join(dir.path, 'core.log'));
    await file.writeAsString('');
  });

  tearDown(() => dir.delete(recursive: true));

  Future<void> run(String script) async {
    final process = await Process.start('sh', ['-c', script, 'sh', file.path]);
    await logProcessOutput(process, file);
  }

  test('logs stdout and stderr of a process that fails to start', () async {
    await run('echo "Failed to start: bad config"; echo oops >&2; exit 23');
    final lines = await file.readAsLines();
    expect(lines, unorderedEquals(['Failed to start: bad config', 'oops']));
  }, skip: Platform.isWindows);

  test('keeps lines the process writes to the file by itself', () async {
    await run('echo first; sleep 0.3; echo own >> "\$1"; echo last; '
        'sleep 0.3; echo own2 >> "\$1"');
    final lines = await file.readAsLines();
    expect(lines, unorderedEquals(['first', 'own', 'last', 'own2']));
  }, skip: Platform.isWindows);
}
