import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'canonical_request.dart';
import 'signer_credentials.dart';

/// Implementation of the AWS Signature Version 4 signing protocol for S3.
class AwsSignatureV4 {
  static const String algorithm = 'AWS4-HMAC-SHA256';

  final SignerCredentials credentials;
  final String region;
  final String service;

  const AwsSignatureV4({
    required this.credentials,
    required this.region,
    this.service = 's3',
  });

  /// Signs an HTTP request, returning updated headers including `Authorization`,
  /// `x-amz-date`, `x-amz-content-sha256`, and `host`.
  Map<String, String> signRequest({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    required String payloadHash,
    DateTime? dateTime,
  }) {
    final now = (dateTime ?? DateTime.now()).toUtc();
    final amzDate = formatDateTime(now);
    final dateStamp = formatDateStamp(now);

    final signedHeadersMap = Map<String, String>.from(headers);

    // Ensure Host header is present
    if (!signedHeadersMap.containsKey('host') &&
        !signedHeadersMap.containsKey('Host')) {
      final portSuffix = (uri.hasPort &&
              !((uri.scheme == 'http' && uri.port == 80) ||
                  (uri.scheme == 'https' && uri.port == 443)))
          ? ':${uri.port}'
          : '';
      signedHeadersMap['host'] = '${uri.host}$portSuffix';
    }

    // Set x-amz-date and x-amz-content-sha256
    signedHeadersMap['x-amz-date'] = amzDate;
    signedHeadersMap['x-amz-content-sha256'] = payloadHash;

    if (credentials.hasSessionToken) {
      signedHeadersMap['x-amz-security-token'] = credentials.sessionToken!;
    }

    // 1. Canonical URI
    final canonicalUri = CanonicalRequest.buildCanonicalUri(uri.path);

    // 2. Canonical Query String
    final canonicalQuery =
        CanonicalRequest.buildCanonicalQueryString(uri.queryParametersAll);

    // 3. Canonical Headers
    final (:canonicalHeaders, :signedHeaders) =
        CanonicalRequest.buildCanonicalHeaders(signedHeadersMap);

    // 4. Canonical Request
    final canonicalRequest = CanonicalRequest.build(
      httpMethod: method.toUpperCase(),
      canonicalUri: canonicalUri,
      canonicalQueryString: canonicalQuery,
      canonicalHeaders: canonicalHeaders,
      signedHeaders: signedHeaders,
      hashedPayload: payloadHash,
    );

    final canonicalRequestHash =
        sha256.convert(utf8.encode(canonicalRequest)).toString();

    // 5. Credential Scope
    final credentialScope = '$dateStamp/$region/$service/aws4_request';

    // 6. String to Sign
    final stringToSign = '$algorithm\n'
        '$amzDate\n'
        '$credentialScope\n'
        '$canonicalRequestHash';

    // 7. Calculate Signature
    final signingKey = deriveSigningKey(
      secretKey: credentials.secretKey,
      dateStamp: dateStamp,
      region: region,
      service: service,
    );

    final signature =
        Hmac(sha256, signingKey).convert(utf8.encode(stringToSign)).toString();

    // 8. Build Authorization Header
    final authHeader =
        '$algorithm Credential=${credentials.accessKey}/$credentialScope, '
        'SignedHeaders=$signedHeaders, Signature=$signature';

    signedHeadersMap['Authorization'] = authHeader;
    return signedHeadersMap;
  }

  /// Generates a presigned URL with authentication credentials and signature in the query string.
  Uri presignUri({
    required String method,
    required Uri uri,
    required Duration expiresIn,
    DateTime? dateTime,
    Map<String, String>? headers,
  }) {
    final now = (dateTime ?? DateTime.now()).toUtc();
    final amzDate = formatDateTime(now);
    final dateStamp = formatDateStamp(now);
    final credentialScope = '$dateStamp/$region/$service/aws4_request';

    final portSuffix = (uri.hasPort &&
            !((uri.scheme == 'http' && uri.port == 80) ||
                (uri.scheme == 'https' && uri.port == 443)))
        ? ':${uri.port}'
        : '';
    final hostValue = '${uri.host}$portSuffix';

    final headersToSign = <String, String>{
      'host': hostValue,
      ...?headers,
    };

    final (:canonicalHeaders, :signedHeaders) =
        CanonicalRequest.buildCanonicalHeaders(headersToSign);

    final queryParams = <String, dynamic>{
      ...uri.queryParametersAll,
      'X-Amz-Algorithm': algorithm,
      'X-Amz-Credential': '${credentials.accessKey}/$credentialScope',
      'X-Amz-Date': amzDate,
      'X-Amz-Expires': expiresIn.inSeconds.toString(),
      'X-Amz-SignedHeaders': signedHeaders,
    };

    if (credentials.hasSessionToken) {
      queryParams['X-Amz-Security-Token'] = credentials.sessionToken!;
    }

    final canonicalUri = CanonicalRequest.buildCanonicalUri(uri.path);
    final canonicalQuery =
        CanonicalRequest.buildCanonicalQueryString(queryParams);

    // In SigV4 presigned URLs, payload is explicitly UNSIGNED-PAYLOAD
    const payloadHash = CanonicalRequest.unsignedPayload;

    final canonicalRequest = CanonicalRequest.build(
      httpMethod: method.toUpperCase(),
      canonicalUri: canonicalUri,
      canonicalQueryString: canonicalQuery,
      canonicalHeaders: canonicalHeaders,
      signedHeaders: signedHeaders,
      hashedPayload: payloadHash,
    );

    final canonicalRequestHash =
        sha256.convert(utf8.encode(canonicalRequest)).toString();

    final stringToSign = '$algorithm\n'
        '$amzDate\n'
        '$credentialScope\n'
        '$canonicalRequestHash';

    final signingKey = deriveSigningKey(
      secretKey: credentials.secretKey,
      dateStamp: dateStamp,
      region: region,
      service: service,
    );

    final signature =
        Hmac(sha256, signingKey).convert(utf8.encode(stringToSign)).toString();

    // Append signature to query params
    final finalQueryParams = <String, String>{
      for (final entry in queryParams.entries)
        entry.key: entry.value is Iterable
            ? (entry.value as Iterable).first.toString()
            : entry.value.toString(),
      'X-Amz-Signature': signature,
    };

    return uri.replace(queryParameters: finalQueryParams);
  }

  /// Derives the 4-step AWS SigV4 signing key.
  static List<int> deriveSigningKey({
    required String secretKey,
    required String dateStamp,
    required String region,
    required String service,
  }) {
    final kSecret = utf8.encode('AWS4$secretKey');
    final kDate = Hmac(sha256, kSecret).convert(utf8.encode(dateStamp)).bytes;
    final kRegion = Hmac(sha256, kDate).convert(utf8.encode(region)).bytes;
    final kService = Hmac(sha256, kRegion).convert(utf8.encode(service)).bytes;
    final kSigning =
        Hmac(sha256, kService).convert(utf8.encode('aws4_request')).bytes;
    return kSigning;
  }

  /// Formats UTC DateTime as `yyyyMMdd'T'HHmmss'Z'`.
  static String formatDateTime(DateTime dt) {
    final u = dt.toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    final h = u.hour.toString().padLeft(2, '0');
    final min = u.minute.toString().padLeft(2, '0');
    final s = u.second.toString().padLeft(2, '0');
    return '$y$m${d}T$h$min${s}Z';
  }

  /// Formats UTC DateTime as `yyyyMMdd`.
  static String formatDateStamp(DateTime dt) {
    final u = dt.toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }
}
