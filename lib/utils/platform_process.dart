import 'dart:convert';
import 'dart:io';

import 'logger.dart';
import 'runtime_platform.dart';

class PlatformProcess {
  static Future<int?> getProcessPid(String commandLine) async {
    logger.d("getProcessPid: $commandLine");
    try {
      if (RuntimePlatform.isWindows) {
        return await _getProcessPidWindows(commandLine);
      } else if (RuntimePlatform.isMacOS || RuntimePlatform.isLinux) {
        return await _getProcessPidUnix(commandLine);
      }
    } catch (e) {
      logger.w("Error finding process PID: $e");
    }
    return null;
  }

  static Future<int?> _getProcessPidWindows(String commandLine) async {
    try {
      // Run the PowerShell command to get all processes and their command lines in JSON format
      final result = await Process.run(
        'C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe',
        [
          '-noprofile',
          'Get-WmiObject Win32_Process | Select-Object ProcessId, CommandLine | ConvertTo-Json',
        ],
      );

      // Parse the JSON result into a List of dynamic (Map) objects
      final List<dynamic> processes = jsonDecode(result.stdout);

      // Search through the processes for an exact match on the command line
      for (var process in processes) {
        if (process['CommandLine'] == commandLine) {
          final pid = process['ProcessId'];
          logger.d("_getProcessPidWindows: $pid");
          return pid; // Return the PID
        }
      }
      logger.d("_getProcessPidWindows: null");
      return null; // No matching process found
    } catch (e) {
      logger.e("Error: $e");
      return null;
    }
  }

  static Future<int?> _getProcessPidUnix(String commandLine) async {
    // Use 'ps' to list processes and search for the commandLine
    final result = await Process.run('ps', ['aux']);
    if (result.exitCode == 0) {
      final lines = result.stdout.toString().split('\n');
      for (var line in lines) {
        if (line.contains(commandLine)) {
          // Parse out the PID (Unix `ps aux` format: USER PID %CPU %MEM ...)
          final parts = line.trim().split(RegExp(r'\s+'));
          if (parts.length > 1) {
            final pid = int.tryParse(parts[1]);
            logger.d("_getProcessPidUnix: $pid: $commandLine");
            return pid;
          }
        }
      }
    }
    return null;
  }

  /// Asks a process to exit so that it can clean up, kills it if it does not.
  /// Windows has no such request for console processes, they are killed
  static Future<bool> terminateProcess(
    int pid, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (!RuntimePlatform.isWindows && Process.killPid(pid)) {
      final stopwatch = Stopwatch()..start();
      while (stopwatch.elapsed < timeout) {
        final alive = await Process.run('kill', ['-0', pid.toString()]);
        if (alive.exitCode != 0) return true;
        await Future.delayed(const Duration(milliseconds: 50));
      }
      logger.w('terminateProcess: $pid did not exit in time, killing');
    }
    return await killProcess(pid);
  }

  static Future<bool> killProcess(int pid) async {
    String command;
    List<String> arguments;

    // Determine the platform and set appropriate command and arguments
    if (RuntimePlatform.isWindows) {
      command = 'taskkill';
      arguments = ['/F', '/PID', pid.toString()]; // /F forces the termination
    } else {
      command = 'kill';
      arguments = [
        '-9',
        pid.toString(),
      ]; // -9 forces termination on Unix-based systems
    }

    try {
      // Run the process to kill it
      ProcessResult result = await Process.run(command, arguments);

      // Check if the exit code is 0, indicating success
      if (result.exitCode == 0) {
        logger.d('killProcess: Process $pid killed successfully');
        return true;
      } else {
        logger.d('killProcess: Failed to kill process $pid: ${result.stderr}');
        return false;
      }
    } catch (e) {
      logger.e('killProcess: Error killing process $pid: $e');
      return false;
    }
  }
}
