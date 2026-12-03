import '../../contracts/http/middleware_contract.dart';
import '../../core/http/request/request.dart';
import '../../core/http/response/response.dart';
import '../../core/http/response/response_body.dart';

/// Negotiates and enables HTTP response compression (`gzip` / `deflate`)
/// based on the client's `Accept-Encoding` header and content thresholds.
///
/// Supports:
/// - RFC 9110 `q`-value quality negotiation (`gzip;q=0.9, deflate;q=0.5`)
/// - Configurable minimum payload size threshold (`minLength`)
/// - Streaming and buffered responses
/// - Respecting `Cache-Control: no-transform` and pre-encoded responses
class CompressionMiddleware implements Middleware {
  /// Minimum buffered payload size in bytes required before compressing.
  final int minLength;

  /// Server preference order when the client assigns equal `q` weights.
  final List<ResponseCompressionCodec> preferredOrder;

  /// Whether streamed responses via `Response.stream` should be compressed.
  final bool compressStreams;

  /// Optional override set of compressible MIME types.
  final Set<String>? compressibleTypes;

  /// Optional predicate; returning `false` skips compression for the request.
  final bool Function(Request request)? shouldCompress;

  /// Creates a [CompressionMiddleware].
  CompressionMiddleware({
    this.minLength = 1024,
    this.preferredOrder = const <ResponseCompressionCodec>[
      ResponseCompressionCodec.gzip,
      ResponseCompressionCodec.deflate,
    ],
    this.compressStreams = true,
    this.compressibleTypes,
    this.shouldCompress,
  });

  @override
  MiddlewareHandler get handler => (req, res, next) async {
    if (req.method == 'HEAD' ||
        (shouldCompress != null && !shouldCompress!(req))) {
      await next();
      return;
    }

    if (res is Response) {
      _ensureVaryAcceptEncoding(res);
      final codec = negotiateEncoding(
        req.header('Accept-Encoding'),
        preferredOrder: preferredOrder,
      );
      if (codec != null) {
        res.body.configureCompression(
          codec: codec,
          minLength: minLength,
          compressStreams: compressStreams,
          compressibleTypes: compressibleTypes,
        );
      }
    }

    await next();
  };

  @override
  String get name => 'Compression';

  @override
  MiddlewarePriority get priority => MiddlewarePriority.global;

  /// Selects the best supported codec for an `Accept-Encoding` header value.
  static ResponseCompressionCodec? negotiateEncoding(
    String? acceptEncoding, {
    List<ResponseCompressionCodec> preferredOrder =
        const <ResponseCompressionCodec>[
          ResponseCompressionCodec.gzip,
          ResponseCompressionCodec.deflate,
        ],
  }) {
    if (acceptEncoding == null || acceptEncoding.trim().isEmpty) {
      return null;
    }

    final weights = <String, double>{};
    for (final rawItem in acceptEncoding.split(',')) {
      final parts = rawItem.trim().split(';');
      if (parts.isEmpty) continue;
      final token = parts.first.trim().toLowerCase();
      if (token.isEmpty) continue;

      var q = 1.0;
      for (final param in parts.skip(1)) {
        final trimmed = param.trim().toLowerCase();
        if (trimmed.startsWith('q=')) {
          final parsed = double.tryParse(trimmed.substring(2).trim());
          if (parsed != null) {
            q = parsed.clamp(0.0, 1.0);
          }
        }
      }
      weights[token] = q;
    }

    final wildcardQ = weights['*'];
    ResponseCompressionCodec? bestCodec;
    var bestQ = 0.0;

    for (final codec in preferredOrder) {
      final token = codec.encodingName;
      final q = weights.containsKey(token)
          ? weights[token]!
          : (wildcardQ ?? 0.0);
      if (q > 0 && q > bestQ) {
        bestQ = q;
        bestCodec = codec;
      }
    }

    return bestCodec;
  }

  static void _ensureVaryAcceptEncoding(Response res) {
    final existing = res.headers.getHeader('Vary');
    final hasAcceptEncoding =
        existing?.any((v) => v.toLowerCase().contains('accept-encoding')) ??
        false;
    if (!hasAcceptEncoding) {
      res.headers.addHeader('Vary', 'Accept-Encoding');
    }
  }
}
