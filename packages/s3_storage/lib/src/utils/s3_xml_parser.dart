import 'package:xml/xml.dart';
import '../exceptions/s3_exception.dart';

/// Helper methods to parse and build S3 XML payloads safely.
class S3XmlParser {
  /// Parses S3 XML error payload into an [S3Exception] or subclass.
  static S3Exception parseError({
    required String xmlString,
    required int statusCode,
    String? bucket,
    String? key,
    String? headerRequestId,
  }) {
    String code = 'UnknownError';
    String message = 'An S3 error occurred';
    String? requestId = headerRequestId;
    String? hostId;

    try {
      final doc = XmlDocument.parse(xmlString);
      final errorElement = doc.findAllElements('Error').firstOrNull;

      if (errorElement != null) {
        code = errorElement.findElements('Code').firstOrNull?.innerText ?? code;
        message = errorElement.findElements('Message').firstOrNull?.innerText ??
            message;
        requestId =
            errorElement.findElements('RequestId').firstOrNull?.innerText ??
                requestId;
        hostId = errorElement.findElements('HostId').firstOrNull?.innerText ??
            hostId;
      }
    } catch (_) {
      // Fallback if response is non-XML or malformed
      message = xmlString.trim().isNotEmpty
          ? xmlString.trim()
          : 'HTTP error $statusCode';
    }

    if (statusCode == 404 || code == 'NoSuchKey' || code == 'NoSuchBucket') {
      return S3NotFoundException(
        message: message,
        code: code,
        statusCode: statusCode,
        requestId: requestId,
        hostId: hostId,
        rawXml: xmlString,
        bucket: bucket,
        key: key,
      );
    }

    if (statusCode == 403 ||
        code == 'AccessDenied' ||
        code == 'SignatureDoesNotMatch' ||
        code == 'InvalidAccessKeyId') {
      return S3AuthException(
        message: message,
        code: code,
        statusCode: statusCode,
        requestId: requestId,
        hostId: hostId,
        rawXml: xmlString,
        bucket: bucket,
        key: key,
      );
    }

    return S3Exception(
      message: message,
      code: code,
      statusCode: statusCode,
      requestId: requestId,
      hostId: hostId,
      rawXml: xmlString,
      bucket: bucket,
      key: key,
    );
  }

  /// Builds the XML payload for completing a multipart upload.
  static String buildCompleteMultipartUploadXml(
      List<({int partNumber, String eTag})> parts) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element('CompleteMultipartUpload', nest: () {
      // S3 requires parts to be sorted in ascending order by partNumber
      final sortedParts = List.of(parts)
        ..sort((a, b) => a.partNumber.compareTo(b.partNumber));

      for (final part in sortedParts) {
        builder.element('Part', nest: () {
          builder.element('PartNumber', nest: part.partNumber.toString());
          // Ensure ETag is formatted properly
          final cleanEtag =
              part.eTag.startsWith('"') ? part.eTag : '"${part.eTag}"';
          builder.element('ETag', nest: cleanEtag);
        });
      }
    });

    return builder.buildDocument().toXmlString();
  }

  /// Builds the XML payload for deleting multiple objects.
  static String buildDeleteObjectsXml(List<String> keys, {bool quiet = true}) {
    final builder = XmlBuilder();
    builder.element('Delete', nest: () {
      if (quiet) {
        builder.element('Quiet', nest: 'true');
      }
      for (final key in keys) {
        builder.element('Object', nest: () {
          builder.element('Key', nest: key);
        });
      }
    });

    return builder.buildDocument().toXmlString();
  }
}
