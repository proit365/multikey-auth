/// Storage adapter for the client's serialized MKAP key export.
///
/// Production applications should implement this interface with an
/// appropriately configured platform secure-storage plugin.
abstract interface class MkapSecureStorage {
  /// Stores [exportJson] under [key].
  Future<void> write(String key, String exportJson);

  /// Reads the export stored under [key], or returns `null` if it is absent.
  Future<String?> read(String key);

  /// Deletes the value stored under [key].
  Future<void> delete(String key);
}

/// Simple in-memory [MkapSecureStorage] implementation for tests and demos.
///
/// Values are lost when the process exits. Do not use this implementation to
/// protect production key material.
class InMemoryMkapStorage implements MkapSecureStorage {
  final Map<String, String> _values = <String, String>{};

  /// Stores [exportJson] in this process's memory.
  @override
  Future<void> write(String key, String exportJson) async {
    _values[key] = exportJson;
  }

  /// Returns the in-memory export stored under [key], if present.
  @override
  Future<String?> read(String key) async => _values[key];

  /// Removes the in-memory value stored under [key].
  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}
