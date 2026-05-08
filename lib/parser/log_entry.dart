import 'dart:typed_data';

enum LogLevel { none, err, wrn, inf, dbg, unk }

LogLevel levelFromInt(int n) {
  switch (n) {
    case 0:
      return LogLevel.none;
    case 1:
      return LogLevel.err;
    case 2:
      return LogLevel.wrn;
    case 3:
      return LogLevel.inf;
    case 4:
      return LogLevel.dbg;
    default:
      return LogLevel.unk;
  }
}

String levelLabel(LogLevel l) {
  switch (l) {
    case LogLevel.none:
      return 'none';
    case LogLevel.err:
      return 'err';
    case LogLevel.wrn:
      return 'wrn';
    case LogLevel.inf:
      return 'inf';
    case LogLevel.dbg:
      return 'dbg';
    case LogLevel.unk:
      return 'unk';
  }
}

class LogEntry {
  final int? timestamp;
  final LogLevel level;
  final int domainId;
  final int sourceId;
  final String moduleName;
  final String message;
  final Uint8List? hexdump;
  final bool isDropped;
  final int? droppedCount;
  final String? error;

  LogEntry({
    required this.timestamp,
    required this.level,
    required this.domainId,
    required this.sourceId,
    required this.moduleName,
    required this.message,
    this.hexdump,
    this.isDropped = false,
    this.droppedCount,
    this.error,
  });

  factory LogEntry.dropped(int count) => LogEntry(
        timestamp: null,
        level: LogLevel.unk,
        domainId: 0,
        sourceId: 0,
        moduleName: '',
        message: '--- $count messages dropped ---',
        isDropped: true,
        droppedCount: count,
      );

  factory LogEntry.error(String msg) => LogEntry(
        timestamp: null,
        level: LogLevel.unk,
        domainId: 0,
        sourceId: 0,
        moduleName: '',
        message: msg,
        error: msg,
      );
}
