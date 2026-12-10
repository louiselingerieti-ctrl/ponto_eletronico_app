/// Preferências guardadas só neste aparelho (nada vai para o servidor).
/// O adaptador real fica em lib/integration (armazenamento do SO).
abstract interface class LocalPreferences {
  Future<String?> read(String key);

  /// null apaga a chave.
  Future<void> write(String key, String? value);
}

/// Em memória: demonstração e testes.
class MemoryPreferences implements LocalPreferences {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}
