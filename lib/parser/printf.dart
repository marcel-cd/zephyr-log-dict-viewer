// Minimal printf-style formatter for the conversions Zephyr emits.
// Replaces the broken `sprintf` package, which mishandles %u, %c, floats,
// and several other common specifiers.

String renderLog(String fmt, List<Object?> args) {
  final out = StringBuffer();
  var argIdx = 0;
  var i = 0;
  while (i < fmt.length) {
    final ch = fmt[i];
    if (ch != '%') {
      out.write(ch);
      i++;
      continue;
    }
    // Parse one conversion spec.
    final specStart = i;
    i++;
    if (i >= fmt.length) {
      out.write(fmt.substring(specStart));
      break;
    }
    if (fmt[i] == '%') {
      out.write('%');
      i++;
      continue;
    }

    // Flags
    var leftAlign = false, plus = false, space = false, hash = false, zero = false;
    while (i < fmt.length) {
      final f = fmt[i];
      if (f == '-') {
        leftAlign = true;
      } else if (f == '+') {
        plus = true;
      } else if (f == ' ') {
        space = true;
      } else if (f == '#') {
        hash = true;
      } else if (f == '0') {
        zero = true;
      } else {
        break;
      }
      i++;
    }

    // Width
    int width = 0;
    if (i < fmt.length && fmt[i] == '*') {
      i++; // matches Python ref: don't consume an extra arg
    }
    while (i < fmt.length && _isDigit(fmt.codeUnitAt(i))) {
      width = width * 10 + (fmt.codeUnitAt(i) - 0x30);
      i++;
    }

    // Precision
    int? precision;
    if (i < fmt.length && fmt[i] == '.') {
      i++;
      precision = 0;
      if (i < fmt.length && fmt[i] == '*') {
        i++;
      }
      while (i < fmt.length && _isDigit(fmt.codeUnitAt(i))) {
        precision = precision! * 10 + (fmt.codeUnitAt(i) - 0x30);
        i++;
      }
    }

    // Length modifiers (consume but ignore)
    while (i < fmt.length && _isLength(fmt[i])) {
      i++;
    }

    if (i >= fmt.length) {
      out.write(fmt.substring(specStart));
      break;
    }
    final conv = fmt[i];
    i++;

    final arg = (argIdx < args.length) ? args[argIdx++] : null;
    final piece = _format(
      conv,
      arg,
      width: width,
      precision: precision,
      leftAlign: leftAlign,
      plus: plus,
      space: space,
      hash: hash,
      zero: zero,
    );
    out.write(piece);
  }
  return out.toString();
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isLength(String c) =>
    c == 'l' || c == 'L' || c == 'h' || c == 'j' || c == 'z' || c == 't';

String _format(
  String conv,
  Object? arg, {
  required int width,
  int? precision,
  required bool leftAlign,
  required bool plus,
  required bool space,
  required bool hash,
  required bool zero,
}) {
  String body;
  String prefix = '';

  switch (conv) {
    case 'd':
    case 'i':
      final n = _toInt(arg);
      if (n < 0) {
        prefix = '-';
        body = (-n).toString();
      } else if (plus) {
        prefix = '+';
        body = n.toString();
      } else if (space) {
        prefix = ' ';
        body = n.toString();
      } else {
        body = n.toString();
      }
      if (precision != null) {
        body = body.padLeft(precision, '0');
        zero = false;
      }
      break;

    case 'u':
      final n = _toUnsignedInt(arg);
      body = n.toString();
      if (precision != null) {
        body = body.padLeft(precision, '0');
        zero = false;
      }
      break;

    case 'o':
      final n = _toUnsignedInt(arg);
      body = n.toRadixString(8);
      if (hash && !body.startsWith('0')) prefix = '0';
      if (precision != null) {
        body = body.padLeft(precision, '0');
        zero = false;
      }
      break;

    case 'x':
      final n = _toUnsignedInt(arg);
      body = n.toRadixString(16);
      if (hash && n != 0) prefix = '0x';
      if (precision != null) {
        body = body.padLeft(precision, '0');
        zero = false;
      }
      break;

    case 'X':
      final n = _toUnsignedInt(arg);
      body = n.toRadixString(16).toUpperCase();
      if (hash && n != 0) prefix = '0X';
      if (precision != null) {
        body = body.padLeft(precision, '0');
        zero = false;
      }
      break;

    case 'p':
      final n = _toUnsignedInt(arg);
      prefix = '0x';
      body = n.toRadixString(16);
      zero = false;
      break;

    case 'c':
      if (arg is String) {
        body = arg.isEmpty ? '' : arg[0];
      } else {
        body = String.fromCharCode(_toInt(arg) & 0xFF);
      }
      break;

    case 's':
      body = arg?.toString() ?? '(null)';
      if (precision != null && body.length > precision) {
        body = body.substring(0, precision);
      }
      break;

    case 'f':
    case 'F':
      body = _formatFloat(_toDouble(arg), precision ?? 6, conv == 'F');
      _addSignPrefix(body, plus, space, (s) => prefix = s);
      if (body.startsWith('-')) {
        prefix = '-';
        body = body.substring(1);
      }
      break;

    case 'e':
    case 'E':
      body = _toDouble(arg).toStringAsExponential(precision ?? 6);
      if (conv == 'E') body = body.toUpperCase();
      body = _padExponent(body);
      if (body.startsWith('-')) {
        prefix = '-';
        body = body.substring(1);
      } else if (plus) {
        prefix = '+';
      } else if (space) {
        prefix = ' ';
      }
      break;

    case 'g':
    case 'G':
      body = _formatG(_toDouble(arg), precision ?? 6, conv == 'G', hash);
      if (body.startsWith('-')) {
        prefix = '-';
        body = body.substring(1);
      } else if (plus) {
        prefix = '+';
      } else if (space) {
        prefix = ' ';
      }
      break;

    case 'a':
    case 'A':
      // No native hex-float; fall back to %g shape so output is at least useful.
      body = _formatG(_toDouble(arg), precision ?? 6, conv == 'A', hash);
      if (body.startsWith('-')) {
        prefix = '-';
        body = body.substring(1);
      }
      break;

    case 'n':
      return '';

    default:
      // Unknown conversion: emit the raw spec and the arg for visibility.
      return '%$conv${arg == null ? "" : "($arg)"}';
  }

  // Apply width.
  final total = prefix.length + body.length;
  if (total >= width) {
    return '$prefix$body';
  }
  final pad = width - total;
  if (leftAlign) {
    return '$prefix$body${' ' * pad}';
  }
  if (zero && precision == null) {
    return '$prefix${'0' * pad}$body';
  }
  return '${' ' * pad}$prefix$body';
}

int _toInt(Object? v) {
  if (v is int) return v;
  if (v is double) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

int _toUnsignedInt(Object? v) {
  final n = _toInt(v);
  if (n >= 0) return n;
  // Treat negative ints as their unsigned 64-bit equivalent.
  return n & 0xFFFFFFFFFFFFFFFF;
}

double _toDouble(Object? v) {
  if (v is double) return v;
  if (v is int) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? 0.0;
  return 0.0;
}

String _formatFloat(double v, int precision, bool upper) {
  var s = v.toStringAsFixed(precision);
  if (upper) s = s.toUpperCase();
  return s;
}

/// Dart emits exponents like "1.5e+5" or "1e-12". C printf typically pads to
/// at least 2 digits (e.g. "1.5e+05"). Match that for readability.
String _padExponent(String s) {
  final m = RegExp(r'([eE])([+-])(\d+)$').firstMatch(s);
  if (m == null) return s;
  final exp = m.group(3)!;
  if (exp.length >= 2) return s;
  return '${s.substring(0, m.start)}${m.group(1)}${m.group(2)}${exp.padLeft(2, '0')}';
}

String _formatG(double v, int precision, bool upper, bool hash) {
  if (precision == 0) precision = 1;
  if (v == 0) {
    final s = hash ? '0.${'0' * (precision - 1)}' : '0';
    return upper ? s.toUpperCase() : s;
  }
  final absV = v.abs();
  final exp = (absV == 0) ? 0 : (_log10(absV)).floor();
  String s;
  if (exp < -4 || exp >= precision) {
    s = v.toStringAsExponential(precision - 1);
    s = _padExponent(s);
  } else {
    s = v.toStringAsFixed(precision - 1 - exp);
  }
  if (!hash) {
    // Strip trailing zeros after the decimal, then a trailing '.'.
    if (s.contains('.') && !s.contains('e') && !s.contains('E')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      s = s.replaceFirst(RegExp(r'\.$'), '');
    } else if (s.contains('e') || s.contains('E')) {
      s = s.replaceAllMapped(RegExp(r'(\.\d*?)0+([eE])'), (m) {
        var mantissa = m.group(1)!;
        if (mantissa == '.') mantissa = '';
        return '$mantissa${m.group(2)}';
      });
    }
  }
  return upper ? s.toUpperCase() : s;
}

double _log10(double x) {
  // Math.log(x) / Math.log(10), but avoid importing dart:math just for this
  // (we only need an approximate exponent for %g formatting).
  if (x <= 0) return 0;
  var e = 0;
  var v = x;
  while (v >= 10) {
    v /= 10;
    e++;
  }
  while (v < 1) {
    v *= 10;
    e--;
  }
  return e.toDouble();
}

void _addSignPrefix(String body, bool plus, bool space, void Function(String) set) {
  if (body.startsWith('-')) return;
  if (plus) {
    set('+');
  } else if (space) {
    set(' ');
  }
}
