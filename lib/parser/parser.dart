import 'dart:typed_data';

import 'data_types.dart';
import 'database.dart';
import 'log_entry.dart';
import 'parser_v1.dart';
import 'parser_v3.dart';
import 'printf.dart';

abstract class LogParser {
  final LogDatabase db;
  late final DataTypes dt;

  LogParser(this.db) {
    dt = DataTypes(db);
  }

  /// Return list of decoded entries plus the offset at which parsing stopped.
  ParseResult parseLog(Uint8List logdata);

  static LogParser create(LogDatabase db) {
    final v = db.version;
    if (v == 1 || v == 2) return LogParserV1(db);
    if (v == 3) return LogParserV3(db);
    throw StateError('Unsupported dictionary database version: $v');
  }

  // ---- shared helpers ----

  /// Parse the format string and walk the va_list to extract args ready for
  /// printf-style formatting.
  List<Object?> processFmtStr(
    String fmtStr,
    Uint8List argList,
    Map<int, String> stringTable,
  ) {
    final args = <Object?>[];
    final bd = ByteData.view(argList.buffer, argList.offsetInBytes, argList.lengthInBytes);
    var argOffset = 0;
    var isParsing = false;
    DType argType = DType.intT;

    for (var i = 0; i < fmtStr.length; i++) {
      final ch = fmtStr[i];

      if (!isParsing) {
        if (ch == '%') {
          isParsing = true;
          argType = DType.intT;
        }
        continue;
      }

      // Inside a % spec.
      if (ch == '%') {
        // %% -> literal
        isParsing = false;
        continue;
      }

      // Skip flags / width / precision / length modifiers.
      if (ch == '*' ||
          _isDigit(ch) ||
          ch == 'l' || ch == 'L' || ch == 'h' ||
          ch == ' ' || ch == '#' || ch == '-' || ch == '+' || ch == '.') {
        continue;
      }

      bool doExtract = false;

      if (ch == 'j' || ch == 'z' || ch == 't') {
        argType = DType.long;
        // continue to read conversion (these come before conversion char)
        continue;
      } else if ('cdiouxX'.contains(ch)) {
        final unsigned = 'couxX'.contains(ch);
        final prev = i > 0 ? fmtStr[i - 1] : '';
        final prev2 = i > 1 ? fmtStr[i - 2] : '';
        if (prev == 'l') {
          if (prev2 == 'l') {
            argType = unsigned ? DType.ulongLong : DType.longLong;
          } else {
            argType = unsigned ? DType.ulong : DType.long;
          }
        } else {
          argType = unsigned ? DType.uintT : DType.intT;
        }
        isParsing = false;
        doExtract = true;
      } else if (ch == 's' || ch == 'p' || ch == 'n') {
        argType = DType.ptr;
        isParsing = false;
        doExtract = true;
      } else if ('aefgAEFG'.contains(ch)) {
        final prev = i > 0 ? fmtStr[i - 1] : '';
        argType = (prev == 'L') ? DType.longDouble : DType.doubleT;
        isParsing = false;
        doExtract = true;
      } else {
        // Unrecognized — abandon this spec.
        isParsing = false;
        continue;
      }

      if (doExtract) {
        final t = argType;
        final align = dt.alignOf(t);
        final size = dt.sizeOf(t);
        final stackAlign = dt.stackAlignOf(t);

        if (stackAlign > 1) {
          argOffset = ((argOffset + (align - 1)) ~/ align) * align;
        }

        Object value;
        if (argOffset + size > argList.length) {
          // Out-of-bounds -> stop arg extraction; pad with zeros.
          value = 0;
        } else {
          value = dt.readValue(t, bd, argOffset);
        }

        if (ch == 's') {
          final ptr = (value is int) ? value : (value as num).toInt();
          value = _lookupString(ptr, argOffset, stringTable);
        } else if (ch == 'c') {
          // %c expects a string in Dart's sprintf
          final code = (value is int) ? value : (value as num).toInt();
          value = String.fromCharCode(code & 0xFF);
        }

        args.add(value);
        argOffset += size;

        if (stackAlign > 1) {
          argOffset = ((argOffset + (align - 1)) ~/ align) * align;
        }
      }
    }
    return args;
  }

  String _lookupString(int ptr, int argOffset, Map<int, String> stringTable) {
    final s = db.findString(ptr);
    if (s != null) return s;
    final ptrSize = dt.sizeOf(DType.ptr);
    final intSize = dt.sizeOf(DType.intT);
    final strIdx = (argOffset + ptrSize * 2) ~/ intSize;
    return stringTable[strIdx] ?? '<string@0x${ptr.toRadixString(16)}>';
  }

  /// Extract the appended-string table from packaged log data.
  /// Format: [idx_byte][ASCII...][0x00] repeated.
  Map<int, String> extractStringTable(Uint8List bytes) {
    final tbl = <int, String>{};
    var nextNew = true;
    int idx = 0;
    final buf = StringBuffer();
    for (final b in bytes) {
      if (nextNew) {
        idx = b;
        nextNew = false;
        continue;
      }
      if (b == 0) {
        tbl[idx] = buf.toString();
        buf.clear();
        nextNew = true;
        continue;
      }
      buf.writeCharCode(b);
    }
    return tbl;
  }

  /// Render fmt + args into a final log message (sprintf-compatible).
  String formatMessage(String fmt, List<Object?> args) =>
      renderLog(fmt, args);

  bool _isDigit(String ch) =>
      ch.length == 1 && ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39;
}

class ParseResult {
  final List<LogEntry> entries;
  final int bytesConsumed;
  final int totalBytes;
  final String? error;
  ParseResult({
    required this.entries,
    required this.bytesConsumed,
    required this.totalBytes,
    this.error,
  });
  bool get fullyParsed => bytesConsumed == totalBytes;
}
