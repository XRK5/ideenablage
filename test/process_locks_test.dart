import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/sync/process_locks.dart';

/// Ein zweites Programm (wie große App bzw. Mini-Kalender) hält eine Sperre.
Future<Process> _holder(String dir, String name) async {
  final script = File('$dir/halter.dart')
    ..writeAsStringSync('''
import 'dart:io';
Future<void> main(List<String> a) async {
  final f = await File(a[0]).open(mode: FileMode.append);
  await f.lock(FileLock.exclusive);
  print('gesperrt');
  await stdin.first;
}
''');
  final p = await Process.start('dart', [script.path, '$dir/$name']);
  await p.stdout.transform(utf8.decoder).firstWhere((l) => l.contains('gesperrt'));
  return p;
}

void main() {
  final hasDart = Process.runSync('which', ['dart']).exitCode == 0;

  test('große App läuft nicht: Mini-Kalender darf abgleichen', () async {
    final dir = await Directory.systemTemp.createTemp('locks');
    expect(await ProcessLocks.mainAppRunning(dir: dir.path), isFalse);
    final l = await ProcessLocks.tryLock(ProcessLocks.syncLock, dir: dir.path);
    expect(l, isNotNull);
    await ProcessLocks.release(l);
    await dir.delete(recursive: true);
  });

  test('große App läuft in anderem Programm: Mini-Kalender gleicht nicht ab', () async {
    final dir = await Directory.systemTemp.createTemp('locks');
    final p = await _holder(dir.path, ProcessLocks.mainAppLock);
    expect(await ProcessLocks.mainAppRunning(dir: dir.path), isTrue);
    p.stdin.writeln('ende');
    await p.exitCode;
    expect(await ProcessLocks.mainAppRunning(dir: dir.path), isFalse);
    await dir.delete(recursive: true);
  }, skip: hasDart ? false : 'dart nicht gefunden');

  test('große App wartet auf laufenden Abgleich des Mini-Kalenders', () async {
    final dir = await Directory.systemTemp.createTemp('locks');
    final p = await _holder(dir.path, ProcessLocks.syncLock);
    final sw = Stopwatch()..start();
    await ProcessLocks.waitForWidgetSync(max: const Duration(milliseconds: 600), dir: dir.path);
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(500));
    Future.delayed(const Duration(milliseconds: 300), () => p.stdin.writeln('ende'));
    sw.reset();
    await ProcessLocks.waitForWidgetSync(max: const Duration(seconds: 10), dir: dir.path);
    expect(sw.elapsedMilliseconds, lessThan(5000));
    await p.exitCode;
    await dir.delete(recursive: true);
  }, skip: hasDart ? false : 'dart nicht gefunden');
}
