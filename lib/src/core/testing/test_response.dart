import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Failure thrown when a [TestResponse] assertion does not hold.
class TestResponseAssertionError extends AssertionError {
  /// Creates a [TestResponseAssertionError] with a diagnostic [message].
  TestResponseAssertionError(String super.message);
}

/// Immutable HTTP response wrapper returned by [TestClient] with fluent assertions.
class TestResponse {
  /// HTTP response status code.
  final int statusCode;

  /// Response headers keyed by lowercase header name.
  final Map<String, List<String>> headers;

  /// Cookies attached to the HTTP response via `Set-Cookie`.
  final List<Cookie> cookies;

  /// Raw response bytes (before decoding compressed bodies when applicable).
  final Uint8List bodyBytes;

  /// Creates a [TestResponse].
  const TestResponse({
    required this.statusCode,
    required this.headers,
    required this.cookies,
    required this.bodyBytes,
  });

  /// Decodes the response body bytes cleanly (handling `gzip` / `deflate` automatically).
  Uint8List get decodedBytes {
    final encoding = header(HttpHeaders.contentEncodingHeader)?.toLowerCase();
    if (encoding == 'gzip') {
      return Uint8List.fromList(gzip.decode(bodyBytes));
    }
    if (encoding == 'deflate') {
      return Uint8List.fromList(zlib.decode(bodyBytes));
    }
    return bodyBytes;
  }

  /// Decodes the response body as a UTF-8 string.
  String get body => utf8.decode(decodedBytes, allowMalformed: true);

  /// Decodes the response body as JSON (`Map`, `List`, scalar, or `null`).
  Object? get json => jsonDecode(body);

  /// Decodes the response body as a JSON object map.
  Map<String, dynamic> get jsonMap =>
      Map<String, dynamic>.from(json! as Map<dynamic, dynamic>);

  /// Decodes the response body as a JSON array list.
  List<dynamic> get jsonList => List<dynamic>.from(json! as List<dynamic>);

  /// Returns the first value of header [name] (case-insensitive), or `null`.
  String? header(String name) {
    final values = headers[name.toLowerCase()];
    if (values == null || values.isEmpty) return null;
    return values.first;
  }

  /// Returns all values of header [name] (case-insensitive).
  List<String> headerValues(String name) =>
      headers[name.toLowerCase()] ?? const <String>[];

  /// Finds a response [Cookie] by [name].
  Cookie? cookie(String name) {
    for (final item in cookies) {
      if (item.name == name) return item;
    }
    return null;
  }

  /// Asserts that [statusCode] equals [expected].
  TestResponse assertStatus(int expected) {
    if (statusCode != expected) {
      throw TestResponseAssertionError(
        'Expected HTTP status $expected but got $statusCode. Body: $body',
      );
    }
    return this;
  }

  /// Asserts HTTP `200 OK`.
  TestResponse assertOk() => assertStatus(HttpStatus.ok);

  /// Asserts HTTP `201 Created`.
  TestResponse assertCreated() => assertStatus(HttpStatus.created);

  /// Asserts HTTP `204 No Content`.
  TestResponse assertNoContent() => assertStatus(HttpStatus.noContent);

  /// Asserts HTTP `401 Unauthorized`.
  TestResponse assertUnauthorized() => assertStatus(HttpStatus.unauthorized);

  /// Asserts HTTP `403 Forbidden`.
  TestResponse assertForbidden() => assertStatus(HttpStatus.forbidden);

  /// Asserts HTTP `404 Not Found`.
  TestResponse assertNotFound() => assertStatus(HttpStatus.notFound);

  /// Asserts HTTP `422 Unprocessable Entity`.
  TestResponse assertUnprocessable() => assertStatus(422);

  /// Asserts that header [name] exists and optionally equals [expected].
  TestResponse assertHeader(String name, [String? expected]) {
    final actual = header(name);
    if (actual == null) {
      throw TestResponseAssertionError(
        'Expected header "$name" to be present.',
      );
    }
    if (expected != null && actual != expected) {
      throw TestResponseAssertionError(
        'Expected header "$name" to equal "$expected" but got "$actual".',
      );
    }
    return this;
  }

  /// Asserts that a cookie named [name] was set (and optionally matches [expectedValue]).
  TestResponse assertCookie(String name, [String? expectedValue]) {
    final found = cookie(name);
    if (found == null) {
      throw TestResponseAssertionError(
        'Expected response cookie "$name" to be set.',
      );
    }
    if (expectedValue != null && found.value != expectedValue) {
      throw TestResponseAssertionError(
        'Expected cookie "$name" to equal "$expectedValue" but got "${found.value}".',
      );
    }
    return this;
  }

  /// Asserts that [body] contains [substring].
  TestResponse assertBodyContains(String substring) {
    if (!body.contains(substring)) {
      throw TestResponseAssertionError(
        'Expected response body to contain "$substring". Actual body: $body',
      );
    }
    return this;
  }

  /// Asserts that the JSON object contains every key/value pair in [subset].
  TestResponse assertJsonContains(Map<String, Object?> subset) {
    final decoded = jsonMap;
    subset.forEach((String key, Object? expectedValue) {
      if (!decoded.containsKey(key)) {
        throw TestResponseAssertionError('Missing JSON key "$key" in $body.');
      }
      if (!_deepEquals(decoded[key], expectedValue)) {
        throw TestResponseAssertionError(
          'Expected JSON["$key"] == $expectedValue but got ${decoded[key]}.',
        );
      }
    });
    return this;
  }

  /// Navigates dot-separated [dotPath] inside the decoded JSON response and compares against [expected].
  TestResponse assertJsonPath(String dotPath, Object? expected) {
    Object? current = json;
    for (final segment in dotPath.split('.')) {
      if (current is Map && current.containsKey(segment)) {
        current = current[segment];
      } else if (current is List) {
        final idx = int.tryParse(segment);
        if (idx == null || idx < 0 || idx >= current.length) {
          throw TestResponseAssertionError(
            'JSON path "$dotPath" failed at list segment "$segment".',
          );
        }
        current = current[idx];
      } else {
        throw TestResponseAssertionError(
          'JSON path "$dotPath" failed at segment "$segment".',
        );
      }
    }
    if (!_deepEquals(current, expected)) {
      throw TestResponseAssertionError(
        'Expected JSON path "$dotPath" == $expected but got $current.',
      );
    }
    return this;
  }

  static bool _deepEquals(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_deepEquals(a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
      }
      return true;
    }
    return a == b;
  }
}
