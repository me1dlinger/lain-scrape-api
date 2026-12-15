import 'dart:ffi';
import 'dart:io';

import 'package:sqlite3/open.dart';

bool _configured = false;

/// Debian's `libsqlite3-0` package installs `libsqlite3.so.0` but no
/// unversioned `libsqlite3.so` symlink, while package:sqlite3 opens the
/// unversioned name on Linux. Resolve either name ourselves once per process.
void ensureSqliteLibrary() {
  if (_configured || !Platform.isLinux) {
    return;
  }
  _configured = true;
  open.overrideFor(OperatingSystem.linux, () {
    for (final name in const ['libsqlite3.so', 'libsqlite3.so.0']) {
      try {
        return DynamicLibrary.open(name);
      } on ArgumentError {
        continue;
      }
    }
    return DynamicLibrary.open('libsqlite3.so.0');
  });
}
