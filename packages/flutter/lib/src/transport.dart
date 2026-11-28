import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// An HTTP request prepared by the MKAP client for an [MkapHttpTransport].
class MkapHttpRequest {
  /// Creates a request using the exact method, URL, headers, and body bytes.
  MkapHttpRequest({
    required this.method,
    required this.url,
    required this.headers,
    required this.body,
  });

  /// The uppercase HTTP method to send.
  final String method;

  /// The absolute destination URL.
  final Uri url;

  /// Headers to send with the request.
  final Map<String, String> headers;

  /// Exact request-body bytes; the transport must not re-encode them.
  final Uint8List body;
}

/// The response returned by an [MkapHttpTransport].
class MkapHttpResponse {
  /// Creates a response with its status, headers, and raw body bytes.
  MkapHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  /// The HTTP status code.
  final int statusCode;

  /// Response headers.
  final Map<String, String> headers;

  /// Raw response-body bytes.
  final Uint8List body;
}

/// Sends MKAP challenge and authenticated requests.
///
/// Implement this interface to use a custom HTTP client or platform adapter.
abstract interface class MkapHttpTransport {
  /// Sends [request] and returns its HTTP response.
  Future<MkapHttpResponse> send(MkapHttpRequest request);
}

/// Default [MkapHttpTransport] implementation backed by `package:http`.
class HttpPackageMkapTransport implements MkapHttpTransport {
  /// Creates a transport that requires HTTPS unless [requireHttps] is false.
  HttpPackageMkapTransport({this.requireHttps = true});

  /// Whether requests to non-HTTPS URLs are rejected.
  final bool requireHttps;

  /// Sends [request] without following redirects.
  ///
  /// Throws [ArgumentError] if HTTPS is required and the URL is not HTTPS, or
  /// if the URL contains user information.
  @override
  Future<MkapHttpResponse> send(MkapHttpRequest request) async {
    if (requireHttps && request.url.scheme != 'https') {
      throw ArgumentError('HTTPS is required.');
    }
    if (request.url.userInfo.isNotEmpty) {
      throw ArgumentError('Transport URLs must not contain credentials.');
    }
    final outgoing = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..followRedirects = false
      ..bodyBytes = request.body;
    final response = await outgoing.send();
    final streamed = await response.stream.toBytes();
    return MkapHttpResponse(
      statusCode: response.statusCode,
      headers: response.headers,
      body: Uint8List.fromList(streamed),
    );
  }
}
