part of '../veltara_db.dart';

/// Encrypt strings with separate device-local keys. Snapshots do not export these keys.
class Vault {
  final Veltara _db;
  final FlutterSecureStorage _keys;
  Vault._(
    this._db, [
    this._keys = const FlutterSecureStorage(
      aOptions: AndroidOptions(resetOnError: false),
    ),
  ]);

  /// Explicitly select the login keychain in a macOS host.
  /// Keep the same choice across launches. There is no automatic fallback.
  Vault useMacOsLoginKeychain() {
    if (!Platform.isMacOS) throw UnsupportedError('macOS only');
    return Vault._(
      _db,
      const FlutterSecureStorage(
        mOptions: MacOsOptions(usesDataProtectionKeychain: false),
      ),
    );
  }

  static final _cipher = AesGcm.with256bits();
  Store get _store => Store._(_db, 'vault');

  /// Seal and replace a string with fresh key material.
  Future<void> put(String key, String secret) async {
    await _store.put(key, await _seal(key, secret));
  }

  Future<List<String>> _seal(String key, String secret) async {
    final material = await _cipher.newSecretKey();
    final box = await _cipher.encrypt(
      utf8.encode(secret),
      secretKey: material,
      aad: utf8.encode(key),
    );
    final id = 'velt.${sha256.convert(box.concatenation())}';
    await _keys.write(
      key: id,
      value: base64Encode(await material.extractBytes()),
    );
    return [id, base64Encode(box.concatenation())];
  }

  /// Return null if absent. An unavailable device key causes an error.
  Future<String?> get(String key) async {
    final row = await _store.get(key) as List?;
    if (row == null) return null;
    return _unseal(key, row);
  }

  Future<String> _unseal(String key, List row) async {
    final raw = await _keys.read(key: row.first as String);
    if (raw == null) throw StateError('Key unavailable');
    final box = SecretBox.fromConcatenation(
      base64Decode(row.last as String),
      nonceLength: 12,
      macLength: 16,
    );
    return utf8.decode(
      await _cipher.decrypt(
        box,
        secretKey: SecretKey(base64Decode(raw)),
        aad: utf8.encode(key),
      ),
    );
  }

  /// Replace the active key without invalidating an older local snapshot.
  Future<void> rotate(String key) => _db.atomic((tx) async {
    final vault = Vault._(tx, _keys);
    final current = await vault.get(key);
    if (current == null) throw StateError('Secret does not exist');
    await vault.put(key, current);
  });

  /// Remove the reference. Device keys are retained for snapshot recovery.
  Future<void> delete(String key) => _store.delete(key);
}
