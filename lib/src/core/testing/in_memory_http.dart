import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// In-memory [HttpSession] implementation for portless HTTP testing.
class InMemoryHttpSession extends MapBase<dynamic, dynamic>
    implements HttpSession {
  final Map<dynamic, dynamic> _store = <dynamic, dynamic>{};

  @override
  final String id;

  bool _isNew;
  bool _destroyed = false;

  /// Creates an [InMemoryHttpSession].
  InMemoryHttpSession({String? id, bool isNew = true})
    : id = id ?? 'test-session-${DateTime.now().microsecondsSinceEpoch}',
      _isNew = isNew;

  @override
  bool get isNew => _isNew;

  /// Marks this session as established (no longer new) on subsequent requests.
  void markEstablished() {
    _isNew = false;
  }

  @override
  void destroy() {
    _store.clear();
    _destroyed = true;
  }

  /// Whether [destroy] has been invoked on this session.
  bool get isDestroyed => _destroyed;

  @override
  set onTimeout(void Function() callback) {
    // No timer background thread needed for synchronous in-memory requests.
  }

  @override
  dynamic operator [](Object? key) => _store[key];

  @override
  void operator []=(dynamic key, dynamic value) {
    _store[key] = value;
  }

  @override
  void clear() => _store.clear();

  @override
  Iterable<dynamic> get keys => _store.keys;

  @override
  dynamic remove(Object? key) => _store.remove(key);
}

/// In-memory [HttpHeaders] implementation for portless HTTP testing.
class InMemoryHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _values = <String, List<String>>{};
  ContentType? _contentType;
  int _contentLength = -1;
  DateTime? _date;
  DateTime? _expires;
  String? _host;
  int? _port;

  @override
  bool chunkedTransferEncoding = false;

  @override
  bool persistentConnection = true;

  @override
  ContentType? get contentType => _contentType;

  @override
  set contentType(ContentType? value) {
    _contentType = value;
    if (value != null) {
      _values[HttpHeaders.contentTypeHeader] = <String>[value.toString()];
    } else {
      _values.remove(HttpHeaders.contentTypeHeader);
    }
  }

  @override
  int get contentLength => _contentLength;

  @override
  set contentLength(int length) {
    _contentLength = length;
    if (length >= 0) {
      _values[HttpHeaders.contentLengthHeader] = <String>[length.toString()];
    } else {
      _values.remove(HttpHeaders.contentLengthHeader);
    }
  }

  @override
  DateTime? get date => _date;

  @override
  set date(DateTime? value) {
    _date = value;
    if (value != null) {
      _values[HttpHeaders.dateHeader] = <String>[HttpDate.format(value)];
    } else {
      _values.remove(HttpHeaders.dateHeader);
    }
  }

  @override
  DateTime? get expires => _expires;

  @override
  set expires(DateTime? value) {
    _expires = value;
    if (value != null) {
      _values[HttpHeaders.expiresHeader] = <String>[HttpDate.format(value)];
    } else {
      _values.remove(HttpHeaders.expiresHeader);
    }
  }

  @override
  String? get host => _host;

  @override
  set host(String? value) {
    _host = value;
  }

  @override
  int? get port => _port;

  @override
  set port(int? value) {
    _port = value;
  }

  @override
  DateTime? get ifModifiedSince {
    final raw = value(HttpHeaders.ifModifiedSinceHeader);
    if (raw == null) return null;
    return HttpDate.parse(raw);
  }

  @override
  set ifModifiedSince(DateTime? value) {
    if (value != null) {
      set(HttpHeaders.ifModifiedSinceHeader, HttpDate.format(value));
    } else {
      removeAll(HttpHeaders.ifModifiedSinceHeader);
    }
  }

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  String? value(String name) {
    final list = _values[name.toLowerCase()];
    if (list == null || list.isEmpty) return null;
    return list.first;
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    final key = name.toLowerCase();
    final str = value.toString();
    _values[key] = <String>[str];
    _syncKnownHeader(key, str);
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    final key = name.toLowerCase();
    final str = value.toString();
    _values.putIfAbsent(key, () => <String>[]).add(str);
    _syncKnownHeader(key, str);
  }

  @override
  void remove(String name, Object value) {
    final key = name.toLowerCase();
    _values[key]?.remove(value.toString());
    if (_values[key]?.isEmpty ?? false) {
      _values.remove(key);
    }
  }

  @override
  void removeAll(String name) {
    final key = name.toLowerCase();
    _values.remove(key);
    if (key == HttpHeaders.contentTypeHeader) _contentType = null;
    if (key == HttpHeaders.contentLengthHeader) _contentLength = -1;
  }

  @override
  void clear() {
    _values.clear();
    _contentType = null;
    _contentLength = -1;
    _date = null;
    _expires = null;
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _values.forEach(action);
  }

  @override
  void noFolding(String name) {}

  /// Returns an unmodifiable deep copy of stored header values.
  Map<String, List<String>> toMap() {
    return <String, List<String>>{
      for (final entry in _values.entries)
        entry.key: List<String>.unmodifiable(entry.value),
    };
  }

  void _syncKnownHeader(String key, String value) {
    if (key == HttpHeaders.contentTypeHeader) {
      try {
        _contentType = ContentType.parse(value);
      } catch (_) {
        // Ignore malformed test content type overrides.
      }
    } else if (key == HttpHeaders.contentLengthHeader) {
      _contentLength = int.tryParse(value) ?? -1;
    }
  }
}

/// In-memory [HttpConnectionInfo] for deterministic test client IPs.
class InMemoryHttpConnectionInfo implements HttpConnectionInfo {
  @override
  final InternetAddress remoteAddress;

  @override
  final int remotePort;

  @override
  final int localPort;

  /// Creates an [InMemoryHttpConnectionInfo].
  InMemoryHttpConnectionInfo({
    InternetAddress? remoteAddress,
    this.remotePort = 54321,
    this.localPort = 80,
  }) : remoteAddress = remoteAddress ?? InternetAddress.loopbackIPv4;
}

/// In-memory [HttpResponse] capturing status, headers, cookies, and streamed body bytes.
class InMemoryHttpResponse implements HttpResponse {
  final InMemoryHttpHeaders _headers = InMemoryHttpHeaders();
  final List<Cookie> _cookies = <Cookie>[];
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  final Completer<dynamic> _doneCompleter = Completer<dynamic>();
  Encoding _encoding = utf8;
  bool _closed = false;

  @override
  bool bufferOutput = true;

  @override
  int statusCode = HttpStatus.ok;

  @override
  String reasonPhrase = 'OK';

  @override
  Duration? deadline;

  @override
  bool persistentConnection = true;

  @override
  int get contentLength => _headers.contentLength;

  @override
  set contentLength(int value) => _headers.contentLength = value;

  @override
  Encoding get encoding => _encoding;

  @override
  set encoding(Encoding value) => _encoding = value;

  @override
  HttpHeaders get headers => _headers;

  @override
  List<Cookie> get cookies => _cookies;

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  Future<dynamic> get done => _doneCompleter.future;

  /// Captured header map keyed in lowercase.
  Map<String, List<String>> get capturedHeaders => _headers.toMap();

  /// Captured body bytes.
  Uint8List get bytes => _buffer.toBytes();

  @override
  void add(List<int> data) {
    if (_closed) return;
    _buffer.add(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  void write(Object? object) {
    if (object == null) return;
    add(_encoding.encode(object.toString()));
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    write(objects.join(separator));
  }

  @override
  void writeln([Object? object = '']) {
    write('${object ?? ''}\n');
  }

  @override
  void writeCharCode(int charCode) {
    add(<int>[charCode]);
  }

  @override
  Future<void> flush() async {}

  @override
  Future<dynamic> close() async {
    if (!_closed) {
      _closed = true;
      if (!_doneCompleter.isCompleted) {
        _doneCompleter.complete(this);
      }
    }
    return this;
  }

  @override
  Future<Socket> detachSocket({bool writeHeaders = true}) {
    throw UnsupportedError('detachSocket is not supported in TestClient.');
  }

  @override
  Future<dynamic> redirect(
    Uri location, {
    int status = HttpStatus.movedTemporarily,
  }) async {
    statusCode = status;
    _headers.set(HttpHeaders.locationHeader, location.toString());
    return close();
  }
}

/// In-memory [HttpRequest] implementation backed by a single byte stream.
class InMemoryHttpRequest extends Stream<Uint8List> implements HttpRequest {
  @override
  final String method;

  @override
  final Uri uri;

  @override
  final Uri requestedUri;

  @override
  final String protocolVersion;

  @override
  final InMemoryHttpHeaders headers;

  @override
  final List<Cookie> cookies;

  @override
  final HttpConnectionInfo connectionInfo;

  @override
  final InMemoryHttpResponse response;

  @override
  final X509Certificate? certificate;

  final List<int> _bodyBytes;

  @override
  final HttpSession session;

  /// Creates an [InMemoryHttpRequest].
  InMemoryHttpRequest({
    required this.method,
    required this.uri,
    Uri? requestedUri,
    this.protocolVersion = '1.1',
    InMemoryHttpHeaders? headers,
    List<Cookie>? cookies,
    HttpConnectionInfo? connectionInfo,
    InMemoryHttpResponse? response,
    HttpSession? session,
    this.certificate,
    List<int> bodyBytes = const <int>[],
  }) : requestedUri = requestedUri ?? uri,
       headers = headers ?? InMemoryHttpHeaders(),
       cookies = cookies ?? <Cookie>[],
       connectionInfo = connectionInfo ?? InMemoryHttpConnectionInfo(),
       response = response ?? InMemoryHttpResponse(),
       session = session ?? InMemoryHttpSession(),
       _bodyBytes = bodyBytes;

  @override
  int get contentLength =>
      headers.contentLength >= 0 ? headers.contentLength : _bodyBytes.length;

  @override
  bool get persistentConnection => headers.persistentConnection;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final stream = _bodyBytes.isEmpty
        ? const Stream<Uint8List>.empty()
        : Stream<Uint8List>.value(Uint8List.fromList(_bodyBytes));
    return stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}
