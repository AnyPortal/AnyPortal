import 'dart:async';
import 'dart:io';

import 'logger.dart';

/// Appends everything [process] prints to [file], completes once the process
/// has closed its output.
///
/// The process may write to [file] by itself at the same time. An [IOSink]
/// keeps its own position and would overwrite those lines, so the file is
/// reopened at its current end for every write.
Future<void> logProcessOutput(Process process, File file) async {
  Future<void> pending = Future.value();

  Future<void> append(List<int> data) async {
    try {
      await file.writeAsBytes(data, mode: FileMode.append);
    } on FileSystemException catch (e) {
      logger.w("logProcessOutput: $e");
    }
  }

  void onData(List<int> data) {
    pending = pending.then((_) => append(data));
  }

  await Future.wait([
    process.stdout.listen(onData).asFuture<void>(),
    process.stderr.listen(onData).asFuture<void>(),
  ]);
  await pending;
}
