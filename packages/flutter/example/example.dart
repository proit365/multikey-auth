import 'dart:typed_data';

import 'package:proit365_multikey_auth/proit365_multikey_auth.dart';

/// Sends an authenticated request using an export already held in secure
/// storage.
///
/// In an application, provide a platform-backed [secureStorage] adapter and
/// load the export during your normal authenticated-request flow.
Future<MkapHttpResponse> sendAuthenticatedRequest({
  required MkapSecureStorage secureStorage,
  required String exportStorageKey,
  required String baseUri,
  required String method,
  required String target,
  Uint8List? body,
  bool requireHttps = true,
}) async {
  final exportJson = await secureStorage.read(exportStorageKey);
  if (exportJson == null) {
    throw StateError('No MKAP export is stored for this client.');
  }

  final export = MkapExport.fromJson(exportJson);
  final config = MkapClientConfig.validate(
    baseUri: baseUri,
    clientId: export.clientId,
    poolVersion: export.poolVersion,
    identifierLength: export.identifierLength,
    identifierAlphabet: export.identifierAlphabet,
    requireHttps: requireHttps,
  );
  final client = MkapClient(
    config: config,
    export: export,
    transport: HttpPackageMkapTransport(requireHttps: requireHttps),
  );

  return client.request(method, target, body);
}
