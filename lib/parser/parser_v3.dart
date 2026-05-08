import 'dart:typed_data';

import 'data_types.dart';
import 'database.dart';
import 'log_entry.dart';
import 'parser.dart';

const int _msgTypeNormal = 0;
const int _msgTypeDropped = 1;

/// V3: header is 1B (domain<<4|level) + 2B pkg_len + 2B data_len + uintptr_t source.
class LogParserV3 extends LogParser {
  late final int hdrTypeSize;
  late final int hdrSize;
  late final int hdrTimestampSize;
  late final bool isLittleEndian;
  late final bool tsIs64;

  LogParserV3(LogDatabase db) : super(db) {
    isLittleEndian = db.isLittleEndian;
    hdrTypeSize = 1;
    // BHHI -> 1+2+2+4 = 9 (32-bit), BHHQ -> 1+2+2+8 = 13 (64-bit)
    hdrSize = 5 + dt.sizeOf(DType.ptr);
    final ts64 = db.kconfigs.containsKey('CONFIG_LOG_TIMESTAMP_64BIT');
    tsIs64 = ts64;
    hdrTimestampSize = ts64 ? 8 : 4;
  }

  int get fullHdrSize => hdrTypeSize + hdrSize + hdrTimestampSize;

  @override
  ParseResult parseLog(Uint8List logdata) {
    final entries = <LogEntry>[];
    var offset = 0;
    String? error;

    while (offset < logdata.length) {
      if (offset + hdrTypeSize > logdata.length) break;
      final msgType = logdata[offset];
      if (msgType == _msgTypeDropped) {
        if (offset + hdrTypeSize + 2 > logdata.length) break;
        final bd = ByteData.view(logdata.buffer, logdata.offsetInBytes, logdata.lengthInBytes);
        final n = bd.getUint16(offset + hdrTypeSize, dt.endian);
        entries.add(LogEntry.dropped(n));
        offset += hdrTypeSize + 2;
      } else if (msgType == _msgTypeNormal) {
        if (offset + fullHdrSize > logdata.length) break;
        final pkgEnd = _normalMsgEnd(logdata, offset);
        if (pkgEnd > logdata.length) break;
        try {
          final entry = _parseNormal(logdata, offset);
          if (entry != null) entries.add(entry);
        } catch (e) {
          entries.add(LogEntry.error('parse error at offset $offset: $e'));
        }
        offset = pkgEnd;
      } else {
        error = 'unknown msg type $msgType at offset $offset';
        break;
      }
    }
    return ParseResult(
      entries: entries,
      bytesConsumed: offset,
      totalBytes: logdata.length,
      error: error,
    );
  }

  int _normalMsgEnd(Uint8List logdata, int offset) {
    final bd = ByteData.view(logdata.buffer, logdata.offsetInBytes, logdata.lengthInBytes);
    final base = offset + hdrTypeSize;
    final pkgLen = bd.getUint16(base + 1, dt.endian);
    final dataLen = bd.getUint16(base + 3, dt.endian);
    return offset + fullHdrSize + pkgLen + dataLen;
  }

  LogEntry? _parseNormal(Uint8List logdata, int offset) {
    final bd = ByteData.view(logdata.buffer, logdata.offsetInBytes, logdata.lengthInBytes);
    var p = offset + hdrTypeSize;
    final domainLvl = logdata[p];
    final pkgLen = bd.getUint16(p + 1, dt.endian);
    final dataLen = bd.getUint16(p + 3, dt.endian);
    final ptrSize = dt.sizeOf(DType.ptr);
    final sourceId = ptrSize == 8
        ? bd.getUint64(p + 5, dt.endian)
        : bd.getUint32(p + 5, dt.endian);
    p += hdrSize;

    final timestamp = tsIs64 ? bd.getUint64(p, dt.endian) : bd.getUint32(p, dt.endian);
    p += hdrTimestampSize;

    int level, domainId;
    if (isLittleEndian) {
      domainId = domainLvl & 0x0F;
      level = (domainLvl >> 4) & 0x0F;
    } else {
      level = domainLvl & 0x0F;
      domainId = (domainLvl >> 4) & 0x0F;
    }

    return _parsePackage(
      logdata: logdata,
      pkgStart: p,
      pkgLen: pkgLen,
      dataLen: dataLen,
      timestamp: timestamp,
      level: level,
      domainId: domainId,
      sourceId: sourceId,
    );
  }

  LogEntry _parsePackage({
    required Uint8List logdata,
    required int pkgStart,
    required int pkgLen,
    required int dataLen,
    required int timestamp,
    required int level,
    required int domainId,
    required int sourceId,
  }) {
    final ptrSize = dt.sizeOf(DType.ptr);
    final intSize = dt.sizeOf(DType.intT);
    final bd = ByteData.view(logdata.buffer, logdata.offsetInBytes, logdata.lengthInBytes);

    final extraData = (dataLen > 0)
        ? Uint8List.view(logdata.buffer, logdata.offsetInBytes + pkgStart + pkgLen, dataLen)
        : null;

    // Packaged header: byte0 = end_of_args (in 4-byte units),
    // byte1 = num_packed_strings, byte2 = num_ro_idx, byte3 = num_rw_idx.
    final endOfArgsBytes = logdata[pkgStart] * intSize;
    final numPacked = logdata[pkgStart + 1];
    final numRo = logdata[pkgStart + 2];
    final numRw = logdata[pkgStart + 3];
    final endOfArgs = pkgStart + endOfArgsBytes + numRo + numRw;

    final stringTbl = extractStringTable(
      Uint8List.view(
        logdata.buffer,
        logdata.offsetInBytes + endOfArgs,
        (pkgStart + pkgLen) - endOfArgs,
      ),
    );

    if (stringTbl.length != numPacked) {
      return LogEntry.error('error extracting string table at offset $pkgStart');
    }

    var p = pkgStart + ptrSize; // skip packaged header
    final fmtPtr = ptrSize == 8
        ? bd.getUint64(p, dt.endian)
        : bd.getUint32(p, dt.endian);
    final fmtStr = _lookupFormatString(fmtPtr, stringTbl);
    p += ptrSize;

    if (fmtStr == null) {
      return LogEntry.error('format string not found for ptr 0x${fmtPtr.toRadixString(16)}');
    }

    final argSlice = Uint8List.view(
      logdata.buffer,
      logdata.offsetInBytes + p,
      endOfArgs - p,
    );
    final args = processFmtStr(fmtStr, argSlice, stringTbl);
    final msg = formatMessage(fmtStr, args);
    final lvl = levelFromInt(level);
    return LogEntry(
      timestamp: timestamp,
      level: lvl,
      domainId: domainId,
      sourceId: sourceId,
      moduleName: db.getSourceName(domainId, sourceId),
      message: msg,
      hexdump: extraData,
    );
  }

  String? _lookupFormatString(int ptr, Map<int, String> stringTbl) {
    final fromDb = db.findString(ptr);
    if (fromDb != null) return fromDb;
    final ptrSize = dt.sizeOf(DType.ptr);
    final intSize = dt.sizeOf(DType.intT);
    // arg_offset for fmt ptr is -ptrSize, so str_idx = (-ptrSize + 2*ptrSize)/intSize
    final idx = ptrSize ~/ intSize;
    return stringTbl[idx];
  }
}
