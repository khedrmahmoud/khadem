import 'package:xml/xml.dart';
import 's3_object_meta.dart';

/// Represents an S3 bucket.
class S3Bucket {
  /// Name of the bucket.
  final String name;

  /// Creation timestamp.
  final DateTime? creationDate;

  const S3Bucket({
    required this.name,
    this.creationDate,
  });

  /// Parses a list of buckets from S3 `ListAllMyBucketsResult` XML.
  static List<S3Bucket> listFromXml(String xmlString) {
    final doc = XmlDocument.parse(xmlString);
    final buckets = <S3Bucket>[];

    for (final elem in doc.findAllElements('Bucket')) {
      final name = elem.findElements('Name').firstOrNull?.innerText ?? '';
      DateTime? creationDate;
      final cd = elem.findElements('CreationDate').firstOrNull?.innerText;
      if (cd != null) {
        try {
          creationDate = HttpDate.parse(cd);
        } catch (_) {
          creationDate = DateTime.tryParse(cd);
        }
      }

      buckets.add(S3Bucket(name: name, creationDate: creationDate));
    }

    return buckets;
  }

  @override
  String toString() => 'S3Bucket(name: $name, created: $creationDate)';
}
