import 'package:sprintf/sprintf.dart';

/// Strip C length modifiers (`l`, `ll`, `h`, `hh`, `j`, `z`, `t`, `L`) from the
/// format string and replace conversions Dart's sprintf can't handle. The args
/// have already been read at the correct width by the binary parser, so the
/// length modifier is purely cosmetic.
final RegExp _lenMod = RegExp(
  r'%([-+ #0]*)(\d*|\*)(?:\.(\d*|\*))?(hh|h|ll|l|j|z|t|L)([diouxXeEfgGaAcsp])',
);

/// Match conversions WITHOUT a length modifier so we can post-process %p, %a, %n.
final RegExp _noLenMod = RegExp(
  r'%([-+ #0]*)(\d*|\*)(?:\.(\d*|\*))?([diouxXeEfgGaAcspn])',
);

String normalizeFmt(String fmt) {
  // First strip length modifiers (%lld -> %d, %hu -> %u, etc.)
  fmt = fmt.replaceAllMapped(_lenMod, (m) {
    final flags = m[1] ?? '';
    final width = m[2] ?? '';
    final prec = m[3];
    final conv = m[5]!;
    final precPart = prec != null ? '.$prec' : '';
    return '%$flags$width$precPart$conv';
  });

  // Now %p -> 0x%x, %a -> %g, %A -> %G, %n -> (drop arg slot — emit nothing).
  fmt = fmt.replaceAllMapped(_noLenMod, (m) {
    final flags = m[1] ?? '';
    final width = m[2] ?? '';
    final prec = m[3];
    final conv = m[4]!;
    final precPart = prec != null ? '.$prec' : '';
    if (conv == 'p') return '0x%$flags$width${precPart}x';
    if (conv == 'a') return '%$flags$width${precPart}g';
    if (conv == 'A') return '%$flags$width${precPart}G';
    if (conv == 'n') return '';
    return m[0]!;
  });

  return fmt;
}

/// Render a log line from a normalized fmt + args. Falls back to the raw
/// fmt + repr(args) on any sprintf error so we never lose a message.
String renderLog(String rawFmt, List<Object?> args) {
  final fmt = normalizeFmt(rawFmt);
  try {
    return sprintf(fmt, args);
  } catch (_) {
    return '$rawFmt  <args=$args>';
  }
}
