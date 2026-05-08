import 'dart:convert';
import 'dart:typed_data';

class LogSection {
  final int start;
  final int size;
  final Uint8List data;
  LogSection({required this.start, required this.size, required this.data});
}

class LogInstance {
  final int sourceId;
  final String name;
  final int level;
  final int address;
  LogInstance({
    required this.sourceId,
    required this.name,
    required this.level,
    required this.address,
  });
}

class LogDatabase {
  final int version;
  final String? arch;
  final int? bits; // 32 or 64
  final bool? littleEndian;
  final Map<String, dynamic> kconfigs;
  final Map<int, LogInstance> instances; // by source_id
  final Map<int, String> stringMappings; // address -> string
  final Map<String, LogSection> sections; // name -> section
  final String? buildId;

  LogDatabase({
    required this.version,
    required this.arch,
    required this.bits,
    required this.littleEndian,
    required this.kconfigs,
    required this.instances,
    required this.stringMappings,
    required this.sections,
    required this.buildId,
  });

  bool get is64Bit => bits == 64;
  bool get isLittleEndian => littleEndian == true;

  bool get hasStringMappings => stringMappings.isNotEmpty;
  bool get hasStringSections => sections.isNotEmpty;

  /// Returns the source name for a given source_id, or `unknown<d:s>`.
  String getSourceName(int domainId, int sourceId) {
    final inst = instances[sourceId];
    if (inst != null) return inst.name;
    return 'unknown<$domainId:$sourceId>';
  }

  /// Look up a string by pointer in mappings or ELF sections.
  String? findString(int strPtr) {
    if (hasStringMappings) {
      final s = stringMappings[strPtr];
      if (s != null) return s;
      // partial-match: ptr inside a longer combined string
      for (final entry in stringMappings.entries) {
        final base = entry.key;
        final str = entry.value;
        if (base <= strPtr && strPtr < base + str.length) {
          return str.substring(strPtr - base);
        }
      }
    }
    if (hasStringSections) {
      for (final sect in sections.values) {
        final s = _extractFromSection(sect, strPtr);
        if (s != null) return s;
      }
    }
    return null;
  }

  static String? _extractFromSection(LogSection sect, int strPtr) {
    final maxOffset = sect.size;
    final offset = strPtr - sect.start;
    if (offset < 0 || offset >= maxOffset) return null;
    final buf = StringBuffer();
    var i = offset;
    while (i < maxOffset && sect.data[i] != 0) {
      buf.writeCharCode(sect.data[i]);
      i++;
    }
    return buf.toString();
  }

  static LogDatabase fromJson(Map<String, dynamic> json) {
    final version = (json['version'] as num).toInt();

    final target = (json['target'] as Map?) ?? const {};
    final bits = (target['bits'] as num?)?.toInt();
    final little = target['little_endianness'] as bool?;

    final arch = json['arch'] as String?;
    final buildId = json['build_id']?.toString();
    final kconfigs = Map<String, dynamic>.from(
      (json['kconfigs'] as Map?) ?? const {},
    );

    // Log instances live under log_subsys.log_instances; keyed by source_id (string in JSON).
    final instances = <int, LogInstance>{};
    final logSubsys = json['log_subsys'] as Map?;
    if (logSubsys != null) {
      final inst = logSubsys['log_instances'] as Map?;
      if (inst != null) {
        inst.forEach((k, v) {
          final id = int.parse(k.toString());
          final m = v as Map;
          instances[id] = LogInstance(
            sourceId: (m['source_id'] as num).toInt(),
            name: (m['name'] ?? 'src_$id').toString(),
            level: (m['level'] as num?)?.toInt() ?? 0,
            address: (m['addr'] as num?)?.toInt() ?? 0,
          );
        });
      }
    }

    // String mappings: address -> string. JSON keys are strings; convert to int.
    final stringMappings = <int, String>{};
    final smap = json['string_mappings'] as Map?;
    if (smap != null) {
      smap.forEach((k, v) {
        stringMappings[int.parse(k.toString())] = v.toString();
      });
    }

    // Sections: name -> {start, size, data_b64}; decode base64 to bytes.
    final sections = <String, LogSection>{};
    final secs = json['sections'] as Map?;
    if (secs != null) {
      secs.forEach((name, v) {
        final m = v as Map;
        final start = (m['start'] as num).toInt();
        final size = (m['size'] as num).toInt();
        Uint8List data;
        if (m['data_b64'] != null) {
          data = base64.decode(m['data_b64'].toString());
        } else if (m['data'] is List) {
          data = Uint8List.fromList(List<int>.from(m['data'] as List));
        } else {
          data = Uint8List(0);
        }
        sections[name.toString()] = LogSection(
          start: start,
          size: size,
          data: data,
        );
      });
    }

    return LogDatabase(
      version: version,
      arch: arch,
      bits: bits,
      littleEndian: little,
      kconfigs: kconfigs,
      instances: instances,
      stringMappings: stringMappings,
      sections: sections,
      buildId: buildId,
    );
  }

  static LogDatabase fromJsonString(String jsonStr) {
    return LogDatabase.fromJson(json.decode(jsonStr) as Map<String, dynamic>);
  }
}
