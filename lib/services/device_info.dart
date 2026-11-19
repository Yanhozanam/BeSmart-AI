import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class DeviceInfo {
  final int ramMB;
  final int freeStorageMB;

  DeviceInfo({
    required this.ramMB,
    required this.freeStorageMB,
  });

  String get recommendedModelTier {
    if (ramMB < 4096 || freeStorageMB < 5000) return 'lite';
    return 'standard';
  }

  static Future<DeviceInfo> detect() async {
    final ram = await _estimateRAM();
    final storage = await _estimateFreeStorage();
    return DeviceInfo(ramMB: ram, freeStorageMB: storage);
  }

  static Future<int> _estimateRAM() async {
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        final content = await File('/proc/meminfo').readAsString();
        final match = RegExp(r'MemTotal:\s+(\d+)').firstMatch(content);
        if (match != null) return int.parse(match.group(1)!) ~/ 1024;
      }
    } catch (e) {
      debugPrint('[DeviceInfo] RAM detection failed: $e');
    }
    return 4096;
  }

  static Future<int> _estimateFreeStorage() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final bytes = await freeBytesAt(dir.path);
      if (bytes != null) return bytes ~/ (1024 * 1024);
    } catch (e) {
      debugPrint('[DeviceInfo] Storage detection failed: $e');
    }
    return 2048;
  }

  /// Free bytes on the volume holding [path], or null when it cannot be read.
  ///
  /// `df` is already used by [_estimateFreeStorage]; this keeps the fallback
  /// copy from needing a new dependency just to check free space.
  static Future<int?> freeBytesAt(String path) async {
    try {
      final result = await Process.run('df', ['-k', path]);
      if (result.exitCode != 0) return null;
      final lines = result.stdout.toString().trim().split('\n');
      if (lines.length < 2) return null;
      final parts = lines.last.trim().split(RegExp(r'\s+'));
      if (parts.length < 4) return null;
      final kB = int.tryParse(parts[3]);
      return kB == null ? null : kB * 1024;
    } catch (e) {
      debugPrint('[DeviceInfo] Storage detection failed: $e');
      return null;
    }
  }
}
