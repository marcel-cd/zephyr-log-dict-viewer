import 'dart:typed_data';

import 'database.dart';

enum DType { intT, uintT, long, ulong, longLong, ulongLong, ptr, doubleT, longDouble }

class DataTypeSpec {
  final int size;
  final int align; // jump-over alignment (max(arch align, size))
  final int stackAlign; // VA_STACK_ALIGN
  final bool unsigned;
  final bool isFloat;
  DataTypeSpec({
    required this.size,
    required this.align,
    required this.stackAlign,
    required this.unsigned,
    required this.isFloat,
  });
}

class DataTypes {
  final LogDatabase db;
  final Map<DType, DataTypeSpec> _specs = {};
  final Endian endian;

  DataTypes(this.db) : endian = db.isLittleEndian ? Endian.little : Endian.big {
    _add(DType.intT, size: 4, unsigned: false, isFloat: false);
    _add(DType.uintT, size: 4, unsigned: true, isFloat: false);
    if (db.is64Bit) {
      _add(DType.long, size: 8, unsigned: false, isFloat: false);
      _add(DType.ulong, size: 8, unsigned: true, isFloat: false);
      _add(DType.ptr, size: 8, unsigned: true, isFloat: false);
    } else {
      _add(DType.long, size: 4, unsigned: false, isFloat: false);
      _add(DType.ulong, size: 4, unsigned: true, isFloat: false);
      _add(DType.ptr, size: 4, unsigned: true, isFloat: false);
    }
    _add(DType.longLong, size: 8, unsigned: false, isFloat: false);
    _add(DType.ulongLong, size: 8, unsigned: true, isFloat: false);
    _add(DType.doubleT, size: 8, unsigned: false, isFloat: true);
    _add(DType.longDouble, size: 16, unsigned: false, isFloat: true); // skip 16, unpack 8
  }

  void _add(DType t, {required int size, required bool unsigned, required bool isFloat}) {
    final archAlign = db.is64Bit ? 8 : 4;
    final align = size > archAlign ? size : archAlign;
    final stackAlign = _stackAlignFor(t);
    _specs[t] = DataTypeSpec(
      size: size,
      align: align,
      stackAlign: stackAlign,
      unsigned: unsigned,
      isFloat: isFloat,
    );
  }

  /// Mirror of DataTypes.get_stack_min_align + get_data_type_align in Python.
  int _stackAlignFor(DType t) {
    final arch = db.arch ?? '';
    final is64 = db.is64Bit;

    int minAlign;
    bool needFurther;
    switch (arch) {
      case 'arc':
        if (is64) { minAlign = 8; needFurther = true; } else { minAlign = 1; needFurther = false; }
        break;
      case 'arm64':
        minAlign = 8; needFurther = true;
        break;
      case 'sparc':
        minAlign = 1; needFurther = false;
        break;
      case 'x86':
        if (is64) { minAlign = 8; needFurther = true; } else { minAlign = 1; needFurther = false; }
        break;
      case 'riscv32e':
        minAlign = 1; needFurther = false;
        break;
      case 'riscv':
        minAlign = is64 ? 8 : 1;
        needFurther = true;
        break;
      default:
        minAlign = 1; needFurther = true;
        break;
    }

    if (!needFurther) return minAlign;

    // get_data_type_align
    if (t == DType.longLong) return 8;
    if (t == DType.long) return is64 ? 8 : 4;
    return 4;
  }

  int sizeOf(DType t) => _specs[t]!.size;
  int alignOf(DType t) => _specs[t]!.align;
  int stackAlignOf(DType t) => _specs[t]!.stackAlign;
  DataTypeSpec specOf(DType t) => _specs[t]!;

  /// Read a typed value from [data] at [offset] using this database's endianness.
  /// Returns either int (BigInt-safe via int64) or double.
  Object readValue(DType t, ByteData bd, int offset) {
    switch (t) {
      case DType.intT:
        return bd.getInt32(offset, endian);
      case DType.uintT:
        return bd.getUint32(offset, endian);
      case DType.long:
        return db.is64Bit ? bd.getInt64(offset, endian) : bd.getInt32(offset, endian);
      case DType.ulong:
        return db.is64Bit ? bd.getUint64(offset, endian) : bd.getUint32(offset, endian);
      case DType.longLong:
        return bd.getInt64(offset, endian);
      case DType.ulongLong:
        return bd.getUint64(offset, endian);
      case DType.ptr:
        return db.is64Bit ? bd.getUint64(offset, endian) : bd.getUint32(offset, endian);
      case DType.doubleT:
        return bd.getFloat64(offset, endian);
      case DType.longDouble:
        // Python parser unpacks the first 8 bytes as double, then skips 16 total.
        return bd.getFloat64(offset, endian);
    }
  }
}
