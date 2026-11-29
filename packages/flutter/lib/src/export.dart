import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'encoding.dart';

const _maximumProtectedExportBytes = 100663296;
const _maximumManifestBytes = 67108864;
const _maximumCiphertextBase64UrlBytes = 89478488;

/// Parsed MKAP client key export and its client/pool metadata.
///
/// The [secrets] map contains sensitive key material; keep it within the
/// application's trusted storage and execution boundary.
class MkapExport {
  /// Creates an export from validated metadata and key secrets.
  MkapExport({
    required this.clientId,
    required this.poolId,
    required this.poolVersion,
    required this.identifierLength,
    required this.identifierAlphabet,
    required this.secrets,
  });

  /// Client identifier to which this export belongs.
  final String clientId;

  /// Identifier of the server-side key pool.
  final String poolId;

  /// Version of the server-side key pool.
  final int poolVersion;

  /// Number of characters in each key identifier.
  final int identifierLength;

  /// Characters permitted in key identifiers.
  final String identifierAlphabet;

  /// Key secrets indexed by their identifiers.
  final Map<String, Uint8List> secrets;

  /// Opens and validates a protected export using its externally supplied
  /// 32-byte wrapping key. Keep the key in platform secure storage.
  static Future<MkapExport> fromProtectedJson(
    String json, {
    required Uint8List wrappingKey,
    required int wrappingKeyVersion,
  }) async {
    if (utf8.encode(json).length > _maximumProtectedExportBytes) {
      throw ArgumentError(
          'Protected export exceeds the configured size limit.');
    }
    if (wrappingKey.length != 32) {
      throw ArgumentError('Export wrapping key must be exactly 32 bytes.');
    }
    if (wrappingKeyVersion < 1 || wrappingKeyVersion > 0xffffffff) {
      throw RangeError(
          'Export wrapping-key version is outside the supported range.');
    }

    late final Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException(
            'Protected export envelope must be a JSON object.');
      }
      envelope = decoded;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Protected export is not valid JSON.');
    }

    const required = <String>[
      'format_version',
      'algorithm',
      'key_version',
      'client_id',
      'pool_id',
      'pool_version',
      'export_version',
      'nonce',
      'ciphertext',
      'tag',
    ];
    if (envelope.length != required.length ||
        required.any((field) => !envelope.containsKey(field))) {
      throw const FormatException(
          'Protected export envelope fields are invalid.');
    }
    if (envelope['format_version'] != 1 ||
        envelope['algorithm'] != 'AES-256-GCM') {
      throw const FormatException(
          'Unsupported protected export envelope format.');
    }
    for (final field in <String>[
      'client_id',
      'pool_id',
      'nonce',
      'ciphertext',
      'tag',
    ]) {
      if (envelope[field] is! String || (envelope[field] as String).isEmpty) {
        throw FormatException('Invalid protected export field: $field');
      }
    }
    for (final field in <String>[
      'key_version',
      'pool_version',
      'export_version',
    ]) {
      final value = envelope[field];
      if (value is! int || value < 1 || value > 0xffffffff) {
        throw FormatException('Invalid protected export field: $field');
      }
    }
    final clientId = envelope['client_id'] as String;
    final poolId = envelope['pool_id'] as String;
    if (utf8.encode(clientId).length > 128 ||
        utf8.encode(poolId).length > 128) {
      throw const FormatException(
        'Protected export client or pool identifier is too long.',
      );
    }
    if (envelope['key_version'] != wrappingKeyVersion) {
      throw const FormatException(
        'Protected export wrapping-key version does not match.',
      );
    }

    final nonce = decodeBase64Url(envelope['nonce'] as String, 12);
    final ciphertext = decodeBase64Url(
      envelope['ciphertext'] as String,
      null,
      _maximumCiphertextBase64UrlBytes,
    );
    final tag = decodeBase64Url(envelope['tag'] as String, 16);
    if (ciphertext.length > _maximumManifestBytes) {
      throw const FormatException(
        'Protected export plaintext exceeds the configured size limit.',
      );
    }

    final aad = BytesBuilder(copy: false)
      ..add(utf8.encode('MKAP-EXPORT-ENVELOPE-V1\u0000'))
      ..add(lengthField(clientId))
      ..add(lengthField(poolId))
      ..add(uint32(envelope['pool_version'] as int))
      ..add(uint32(envelope['export_version'] as int))
      ..add(uint32(envelope['key_version'] as int));
    final plaintext = await AesGcm.with256bits().decrypt(
      SecretBox(
        ciphertext,
        nonce: nonce,
        mac: Mac(tag),
      ),
      secretKey: SecretKey(wrappingKey),
      aad: aad.toBytes(),
    );
    final manifestJson = utf8.decode(plaintext);
    final export = fromJson(manifestJson);
    late final Map<String, dynamic> manifest;
    try {
      manifest = jsonDecode(manifestJson) as Map<String, dynamic>;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
          'Protected export manifest must be a JSON object.');
    }
    if (manifest['client_id'] != clientId ||
        manifest['pool_id'] != poolId ||
        manifest['pool_version'] != envelope['pool_version'] ||
        manifest['export_version'] != envelope['export_version']) {
      throw const FormatException(
        'Protected export metadata does not match its encrypted manifest.',
      );
    }
    return export;
  }

  /// Parses and validates an MKAP JSON export manifest.
  ///
  /// Throws [FormatException] for malformed or unsupported exports and
  /// [ArgumentError] if the encoded export exceeds the size limit.
  static MkapExport fromJson(String json) {
    if (utf8.encode(json).length > 67108864) {
      throw ArgumentError('Export exceeds the configured size limit.');
    }
    late Map<String, dynamic> manifest;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Export manifest must be a JSON object.');
      }
      manifest = decoded;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Export is not valid JSON.');
    }

    const required = <String>[
      'format_version',
      'protocol_version',
      'client_id',
      'pool_id',
      'pool_version',
      'export_version',
      'created_at',
      'identifier_length',
      'identifier_alphabet',
      'secret_length_bytes',
      'key_count',
      'keys',
    ];
    for (final field in required) {
      if (!manifest.containsKey(field)) {
        throw FormatException('Export manifest is missing field: $field');
      }
    }
    if (manifest['format_version'] != 1 || manifest['protocol_version'] != 1) {
      throw const FormatException('Unsupported export or protocol version.');
    }
    for (final field in <String>['pool_version', 'export_version']) {
      final value = manifest[field];
      if (value is! int || value < 1 || value > 0xffffffff) {
        throw FormatException('Export $field is outside the supported range.');
      }
    }
    final identifierLength = manifest['identifier_length'];
    if (identifierLength is! int ||
        identifierLength < 1 ||
        identifierLength > 256) {
      throw const FormatException('Invalid identifier length.');
    }
    final alphabet = manifest['identifier_alphabet'];
    if (alphabet is! String ||
        alphabet.isEmpty ||
        alphabet.runes.toSet().length != alphabet.runes.length) {
      throw const FormatException('Invalid identifier alphabet.');
    }
    if (manifest['secret_length_bytes'] != 32) {
      throw const FormatException('Export secret length must be 32 bytes.');
    }
    final keyCount = manifest['key_count'];
    final keys = manifest['keys'];
    if (keyCount is! int ||
        keyCount < 1 ||
        keys is! List ||
        keys.length != keyCount) {
      throw const FormatException('Export key count is inconsistent.');
    }

    final secrets = <String, Uint8List>{};
    for (final key in keys) {
      if (key is! Map ||
          key['id'] is! String ||
          key['secret'] is! String ||
          (key['id'] as String).length != identifierLength) {
        throw const FormatException('Malformed export key record.');
      }
      final identifier = key['id'] as String;
      final secretValue = key['secret'] as String;
      if (secrets.containsKey(identifier)) {
        throw const FormatException('Duplicate export key identifier.');
      }
      for (final rune in identifier.runes) {
        if (!alphabet.contains(String.fromCharCode(rune))) {
          throw const FormatException(
            'Export key identifier contains an invalid character.',
          );
        }
      }
      secrets[identifier] = decodeBase64Url(secretValue, 32);
    }

    final clientId = manifest['client_id'];
    final poolId = manifest['pool_id'];
    final poolVersion = manifest['pool_version'];
    if (clientId is! String ||
        clientId.isEmpty ||
        poolId is! String ||
        poolId.isEmpty ||
        poolVersion is! int ||
        poolVersion < 1 ||
        poolVersion > 0xffffffff) {
      throw const FormatException('Export client or pool metadata is invalid.');
    }

    return MkapExport(
      clientId: clientId,
      poolId: poolId,
      poolVersion: poolVersion,
      identifierLength: identifierLength,
      identifierAlphabet: alphabet,
      secrets: secrets,
    );
  }
}
