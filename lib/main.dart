import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'parser/database.dart';
import 'parser/log_entry.dart';
import 'parser/parser.dart';

void main() {
  runApp(const LogDictApp());
}

class LogDictApp extends StatelessWidget {
  const LogDictApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zephyr Dictionary Log Viewer',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

enum LogInputMode { binary, hex, hexWithMarker }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String? _dictPath;
  String? _logPath;
  LogDatabase? _db;
  ParseResult? _result;
  String? _status;
  String? _error;

  final Set<LogLevel> _enabledLevels = {
    LogLevel.err,
    LogLevel.wrn,
    LogLevel.inf,
    LogLevel.dbg,
    LogLevel.none,
    LogLevel.unk,
  };
  String _moduleFilter = '__ALL__';
  String _textFilter = '';

  LogInputMode _inputMode = LogInputMode.binary;

  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _pickDictionary() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Select Zephyr log_dictionary.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;
    try {
      final bytes = await File(path).readAsBytes();
      final str = const Utf8Decoder(allowMalformed: true).convert(bytes);
      final db = LogDatabase.fromJsonString(str);
      setState(() {
        _dictPath = path;
        _db = db;
        _error = null;
        _status =
            'Database v${db.version}, arch=${db.arch ?? "?"}, ${db.bits ?? "?"}-bit, ${db.isLittleEndian ? "LE" : "BE"}, ${db.instances.length} modules';
      });
      if (_logPath != null) await _reparse();
    } catch (e) {
      setState(() {
        _db = null;
        _dictPath = path;
        _error = 'Failed to load dictionary: $e';
      });
    }
  }

  Future<void> _pickLog() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Select Zephyr binary log',
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;
    setState(() => _logPath = path);
    await _reparse();
  }

  Future<void> _reparse() async {
    final db = _db;
    final logPath = _logPath;
    if (db == null || logPath == null) return;
    setState(() {
      _status = 'Parsing...';
      _error = null;
    });
    try {
      Uint8List bytes = await File(logPath).readAsBytes();
      bytes = _preprocess(bytes, _inputMode);
      final parser = LogParser.create(db);
      final res = parser.parseLog(bytes);
      setState(() {
        _result = res;
        _status =
            '${res.entries.length} entries · ${res.bytesConsumed}/${res.totalBytes} bytes parsed${res.fullyParsed ? "" : " (truncated)"}';
        _error = res.error;
      });
    } catch (e, st) {
      setState(() {
        _result = null;
        _error = 'Parse failed: $e\n$st';
      });
    }
  }

  Uint8List _preprocess(Uint8List raw, LogInputMode mode) {
    if (mode == LogInputMode.binary) {
      const marker = 'Process:';
      final markerBytes = ascii.encode(marker);
      final idx = _findBytes(raw, markerBytes);
      if (idx >= 0) {
        final nl = raw.indexOf(0x0A, idx);
        if (nl != -1 && nl + 1 < raw.length) {
          return Uint8List.sublistView(raw, nl + 1);
        }
      }
      return raw;
    }
    var text = const Utf8Decoder(allowMalformed: true).convert(raw);
    if (mode == LogInputMode.hexWithMarker) {
      const marker = '##ZLOGV1##';
      final idx = text.indexOf(marker);
      if (idx < 0) {
        throw const FormatException(
          'Hex marker "##ZLOGV1##" not found in log file',
        );
      }
      text = text.substring(idx + marker.length);
    }
    text = text.replaceAll(RegExp(r'\s+'), '');
    if (text.length.isOdd) {
      text = text.substring(0, text.length - 1);
    }
    final out = Uint8List(text.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final hi = _hex(text.codeUnitAt(i * 2));
      final lo = _hex(text.codeUnitAt(i * 2 + 1));
      if (hi < 0 || lo < 0) {
        return Uint8List.sublistView(out, 0, i);
      }
      out[i] = (hi << 4) | lo;
    }
    return out;
  }

  static int _hex(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
    return -1;
  }

  static int _findBytes(Uint8List haystack, Uint8List needle) {
    if (needle.isEmpty) return 0;
    final last = haystack.length - needle.length;
    outer:
    for (var i = 0; i <= last; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  List<LogEntry> get _filteredEntries {
    final res = _result;
    if (res == null) return const [];
    final f = _moduleFilter;
    final txt = _textFilter.toLowerCase();
    return res.entries.where((e) {
      if (e.isDropped) return true;
      if (!_enabledLevels.contains(e.level)) return false;
      if (f != '__ALL__' && e.moduleName != f) return false;
      if (txt.isNotEmpty && !e.message.toLowerCase().contains(txt)) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  List<String> get _moduleOptions {
    final res = _result;
    if (res == null) return const [];
    final s = <String>{};
    for (final e in res.entries) {
      if (!e.isDropped && e.moduleName.isNotEmpty) s.add(e.moduleName);
    }
    final list = s.toList()..sort();
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final entries = _filteredEntries;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Zephyr Dictionary Log Viewer'),
        actions: [
          IconButton(
            tooltip: 'Reload log',
            icon: const Icon(Icons.refresh),
            onPressed: (_db != null && _logPath != null) ? _reparse : null,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildToolbar(),
          if (_status != null || _error != null) _buildStatusStrip(),
          const Divider(height: 1),
          _buildFilterBar(),
          const Divider(height: 1),
          Expanded(child: _buildLogList(entries)),
        ],
      ),
    );
  }

  Widget _buildToolbar() {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            icon: const Icon(Icons.menu_book),
            label: Text(_dictPath == null
                ? 'Pick dictionary JSON…'
                : _basename(_dictPath!)),
            onPressed: _pickDictionary,
          ),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.description),
            label: Text(
                _logPath == null ? 'Pick log file…' : _basename(_logPath!)),
            onPressed: _db == null ? null : _pickLog,
          ),
          DropdownButton<LogInputMode>(
            value: _inputMode,
            onChanged: (v) {
              if (v == null) return;
              setState(() => _inputMode = v);
              if (_db != null && _logPath != null) _reparse();
            },
            items: const [
              DropdownMenuItem(
                value: LogInputMode.binary,
                child: Text('Binary'),
              ),
              DropdownMenuItem(
                value: LogInputMode.hex,
                child: Text('Hex (raw)'),
              ),
              DropdownMenuItem(
                value: LogInputMode.hexWithMarker,
                child: Text('Hex (after ##ZLOGV1##)'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusStrip() {
    return Container(
      width: double.infinity,
      color: _error != null
          ? Theme.of(context).colorScheme.errorContainer
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Text(
        _error ?? _status ?? '',
        style: TextStyle(
          color: _error != null
              ? Theme.of(context).colorScheme.onErrorContainer
              : null,
          fontFamily: 'monospace',
        ),
      ),
    );
  }

  Widget _buildFilterBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          for (final lvl in [
            LogLevel.err,
            LogLevel.wrn,
            LogLevel.inf,
            LogLevel.dbg,
          ])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                label: Text(levelLabel(lvl)),
                selected: _enabledLevels.contains(lvl),
                onSelected: (sel) => setState(() {
                  if (sel) {
                    _enabledLevels.add(lvl);
                  } else {
                    _enabledLevels.remove(lvl);
                  }
                }),
                avatar: CircleAvatar(
                  radius: 6,
                  backgroundColor: _levelColor(lvl),
                ),
              ),
            ),
          const SizedBox(width: 8),
          SizedBox(
            width: 240,
            child: DropdownButtonFormField<String>(
              initialValue: _moduleOptions.contains(_moduleFilter)
                  ? _moduleFilter
                  : '__ALL__',
              isExpanded: true,
              isDense: true,
              decoration: const InputDecoration(
                labelText: 'Module',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(
                  value: '__ALL__',
                  child: Text('All modules', overflow: TextOverflow.ellipsis),
                ),
                for (final m in _moduleOptions)
                  DropdownMenuItem(
                    value: m,
                    child: Text(m, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _moduleFilter = v ?? '__ALL__'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              decoration: const InputDecoration(
                labelText: 'Search text',
                isDense: true,
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _textFilter = v),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogList(List<LogEntry> entries) {
    if (entries.isEmpty) {
      return const Center(
        child: Text('Pick a dictionary and a log file to begin.'),
      );
    }
    return Scrollbar(
      controller: _scrollController,
      thumbVisibility: true,
      child: ListView.builder(
        controller: _scrollController,
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final e = entries[index];
          return _LogRow(entry: e);
        },
      ),
    );
  }

  Color _levelColor(LogLevel l) {
    switch (l) {
      case LogLevel.err:
        return Colors.red;
      case LogLevel.wrn:
        return Colors.orange;
      case LogLevel.inf:
        return Colors.green;
      case LogLevel.dbg:
        return Colors.blue;
      case LogLevel.none:
        return Colors.grey;
      case LogLevel.unk:
        return Colors.purple;
    }
  }

  String _basename(String path) {
    final i = path.lastIndexOf(Platform.pathSeparator);
    return i < 0 ? path : path.substring(i + 1);
  }
}

class _LogRow extends StatelessWidget {
  final LogEntry entry;
  const _LogRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final lvl = entry.level;
    final color = _color(lvl, context);
    final ts = entry.timestamp;
    final tsStr = ts == null ? '' : ts.toString().padLeft(10);
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () {
        Clipboard.setData(ClipboardData(text: entry.message));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Copied'),
            duration: Duration(milliseconds: 700),
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
              width: 0.5,
            ),
            left: BorderSide(color: color, width: 3),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: Text(
                '[$tsStr]',
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            SizedBox(
              width: 50,
              child: Text(
                '<${levelLabel(lvl)}>',
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            SizedBox(
              width: 160,
              child: Text(
                entry.moduleName,
                style: const TextStyle(fontFamily: 'monospace'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    entry.message,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: entry.error != null ? Colors.red : null,
                    ),
                  ),
                  if (entry.hexdump != null && entry.hexdump!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _hexdump(entry.hexdump!),
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const _hexBytesPerLine = 16;

  static String _hexdump(Uint8List bytes) {
    final buf = StringBuffer();
    for (var off = 0; off < bytes.length; off += _hexBytesPerLine) {
      final end = (off + _hexBytesPerLine).clamp(0, bytes.length);
      final hex = StringBuffer();
      final asciiBuf = StringBuffer();
      for (var i = off; i < end; i++) {
        final b = bytes[i];
        hex.write(b.toRadixString(16).padLeft(2, '0'));
        hex.write(' ');
        asciiBuf.write((b >= 0x20 && b < 0x7F) ? String.fromCharCode(b) : '.');
        if (i - off == 7) {
          hex.write(' ');
          asciiBuf.write(' ');
        }
      }
      while (hex.length < (_hexBytesPerLine * 3 + 1)) {
        hex.write(' ');
      }
      buf.writeln('$hex |$asciiBuf|');
    }
    return buf.toString().trimRight();
  }

  Color _color(LogLevel lvl, BuildContext ctx) {
    final scheme = Theme.of(ctx).colorScheme;
    switch (lvl) {
      case LogLevel.err:
        return Colors.red.shade400;
      case LogLevel.wrn:
        return Colors.orange.shade400;
      case LogLevel.inf:
        return Colors.green.shade400;
      case LogLevel.dbg:
        return Colors.blue.shade400;
      case LogLevel.none:
        return scheme.outline;
      case LogLevel.unk:
        return Colors.purple;
    }
  }
}
