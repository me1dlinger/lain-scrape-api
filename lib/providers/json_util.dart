/// Defensive helpers for upstream JSON of unknown shape.
Map<String, Object?>? asMap(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map) {
    return value.cast<String, Object?>();
  }
  return null;
}

List<Object?> asList(Object? value) => value is List ? value : const [];

String asText(Object? value) {
  if (value == null) {
    return '';
  }
  if (value is String) {
    return value;
  }
  return '$value';
}

int? asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.round();
  }
  if (value is String) {
    return int.tryParse(value.trim());
  }
  return null;
}

/// Joins `singer[].name` / `ar[].name` style arrays with the metadata separator.
String joinNames(Object? value) {
  final names = asList(value)
      .map((item) => asText(asMap(item)?['name'] ?? item))
      .where((name) => name.trim().isNotEmpty);
  return names.join('/');
}

/// Extracts a four-digit year from epoch millis/seconds or a date string.
int? yearFrom(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is num) {
    final number = value.toInt();
    if (number <= 0) {
      return null;
    }
    final millis = number > 9999999999 ? number : number * 1000;
    return DateTime.fromMillisecondsSinceEpoch(millis).year;
  }
  final raw = value.toString().trim();
  if (raw.length >= 4) {
    final year = int.tryParse(raw.substring(0, 4));
    if (year != null && year >= 1000 && year <= 3000) {
      return year;
    }
  }
  return null;
}
