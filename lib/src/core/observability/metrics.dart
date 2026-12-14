import 'dart:io';

/// Prometheus-compatible monotonic counter metric.
class CounterMetric {
  /// Metric identifier (snake_case, `[a-zA-Z_:][a-zA-Z0-9_:]*`).
  final String name;

  /// Human-readable metric description rendered in `# HELP`.
  final String help;

  final Map<String, double> _values = <String, double>{};

  /// Creates a [CounterMetric].
  CounterMetric({required this.name, required this.help});

  /// Increments the counter by [amount] (must be non-negative).
  void inc([double amount = 1, Map<String, String> labels = const {}]) {
    if (amount < 0) {
      throw ArgumentError.value(
        amount,
        'amount',
        'Counter metrics cannot decrease.',
      );
    }
    final key = _encodeLabelKey(labels);
    _values[key] = (_values[key] ?? 0) + amount;
  }

  /// Current counter value for [labels].
  double value([Map<String, String> labels = const {}]) =>
      _values[_encodeLabelKey(labels)] ?? 0;

  /// Renders this counter in Prometheus exposition format `0.0.4`.
  void writePrometheus(StringBuffer buffer) {
    buffer.writeln('# HELP $name $help');
    buffer.writeln('# TYPE $name counter');
    if (_values.isEmpty) {
      buffer.writeln('$name 0');
      return;
    }
    final keys = _values.keys.toList()..sort();
    for (final key in keys) {
      buffer.writeln('$name$key ${_formatNumber(_values[key]!)}');
    }
  }
}

/// Prometheus-compatible gauge metric supporting increases and decreases.
class GaugeMetric {
  /// Metric identifier.
  final String name;

  /// Human-readable metric description rendered in `# HELP`.
  final String help;

  final Map<String, double> _values = <String, double>{};

  /// Creates a [GaugeMetric].
  GaugeMetric({required this.name, required this.help});

  /// Sets the gauge to an explicit [value].
  void set(double value, [Map<String, String> labels = const {}]) {
    _values[_encodeLabelKey(labels)] = value;
  }

  /// Increments the gauge by [amount].
  void inc([double amount = 1, Map<String, String> labels = const {}]) {
    final key = _encodeLabelKey(labels);
    _values[key] = (_values[key] ?? 0) + amount;
  }

  /// Decrements the gauge by [amount].
  void dec([double amount = 1, Map<String, String> labels = const {}]) {
    final key = _encodeLabelKey(labels);
    _values[key] = (_values[key] ?? 0) - amount;
  }

  /// Current gauge value for [labels].
  double value([Map<String, String> labels = const {}]) =>
      _values[_encodeLabelKey(labels)] ?? 0;

  /// Renders this gauge in Prometheus exposition format `0.0.4`.
  void writePrometheus(StringBuffer buffer) {
    buffer.writeln('# HELP $name $help');
    buffer.writeln('# TYPE $name gauge');
    if (_values.isEmpty) {
      buffer.writeln('$name 0');
      return;
    }
    final keys = _values.keys.toList()..sort();
    for (final key in keys) {
      buffer.writeln('$name$key ${_formatNumber(_values[key]!)}');
    }
  }
}

class _HistogramSample {
  final List<int> bucketCounts;
  int totalCount = 0;
  double sum = 0;

  _HistogramSample(int bucketLen)
    : bucketCounts = List<int>.filled(bucketLen, 0);
}

/// Prometheus-compatible histogram metric tracking observations across buckets.
class HistogramMetric {
  /// Default HTTP latency histogram buckets in seconds.
  static const List<double> defaultLatencyBuckets = <double>[
    0.005,
    0.01,
    0.025,
    0.05,
    0.1,
    0.25,
    0.5,
    1.0,
    2.5,
    5.0,
    10.0,
  ];

  /// Metric identifier.
  final String name;

  /// Human-readable metric description rendered in `# HELP`.
  final String help;

  /// Sorted upper bounds (`le`) in ascending order.
  final List<double> buckets;

  final Map<String, Map<String, String>> _labelsByKey =
      <String, Map<String, String>>{};
  final Map<String, _HistogramSample> _samples = <String, _HistogramSample>{};

  /// Creates a [HistogramMetric].
  HistogramMetric({
    required this.name,
    required this.help,
    List<double> buckets = defaultLatencyBuckets,
  }) : buckets = List<double>.unmodifiable(List<double>.from(buckets)..sort());

  /// Records a single observation [value] for the given [labels].
  void observe(double value, [Map<String, String> labels = const {}]) {
    final key = _encodeLabelKey(labels);
    _labelsByKey.putIfAbsent(key, () => Map<String, String>.from(labels));
    final sample = _samples.putIfAbsent(
      key,
      () => _HistogramSample(buckets.length),
    );
    sample.totalCount++;
    sample.sum += value;

    for (var i = 0; i < buckets.length; i++) {
      if (value <= buckets[i]) {
        sample.bucketCounts[i]++;
      }
    }
  }

  /// Total observed count for [labels].
  int count([Map<String, String> labels = const {}]) =>
      _samples[_encodeLabelKey(labels)]?.totalCount ?? 0;

  /// Total observed sum for [labels].
  double sum([Map<String, String> labels = const {}]) =>
      _samples[_encodeLabelKey(labels)]?.sum ?? 0;

  /// Renders this histogram in Prometheus exposition format `0.0.4`.
  void writePrometheus(StringBuffer buffer) {
    buffer.writeln('# HELP $name $help');
    buffer.writeln('# TYPE $name histogram');

    if (_samples.isEmpty) {
      buffer.writeln('${name}_count 0');
      buffer.writeln('${name}_sum 0');
      return;
    }

    final keys = _samples.keys.toList()..sort();
    for (final key in keys) {
      final baseLabels = _labelsByKey[key]!;
      final sample = _samples[key]!;

      for (var i = 0; i < buckets.length; i++) {
        final bucketLabels = <String, String>{
          ...baseLabels,
          'le': _formatNumber(buckets[i]),
        };
        buffer.writeln(
          '${name}_bucket${_encodeLabelKey(bucketLabels)} ${sample.bucketCounts[i]}',
        );
      }

      final infLabels = <String, String>{...baseLabels, 'le': '+Inf'};
      buffer.writeln(
        '${name}_bucket${_encodeLabelKey(infLabels)} ${sample.totalCount}',
      );
      buffer.writeln('${name}_sum$key ${_formatNumber(sample.sum)}');
      buffer.writeln('${name}_count$key ${sample.totalCount}');
    }
  }
}

/// Central registry collecting application and HTTP metrics for `/metrics`.
class MetricsRegistry {
  /// Standard Prometheus text exposition Content-Type header value.
  static const String prometheusContentType =
      'text/plain; version=0.0.4; charset=utf-8';

  final Map<String, CounterMetric> _counters = <String, CounterMetric>{};
  final Map<String, GaugeMetric> _gauges = <String, GaugeMetric>{};
  final Map<String, HistogramMetric> _histograms = <String, HistogramMetric>{};
  final DateTime _startedAt = DateTime.now().toUtc();

  /// Whether built-in Dart process uptime and RSS memory gauges are emitted.
  final bool includeProcessMetrics;

  /// Creates a [MetricsRegistry].
  MetricsRegistry({this.includeProcessMetrics = true});

  /// Returns an existing or newly registered [CounterMetric].
  CounterMetric counter(String name, {String help = ''}) {
    return _counters.putIfAbsent(
      name,
      () => CounterMetric(name: name, help: help),
    );
  }

  /// Returns an existing or newly registered [GaugeMetric].
  GaugeMetric gauge(String name, {String help = ''}) {
    return _gauges.putIfAbsent(name, () => GaugeMetric(name: name, help: help));
  }

  /// Returns an existing or newly registered [HistogramMetric].
  HistogramMetric histogram(
    String name, {
    String help = '',
    List<double> buckets = HistogramMetric.defaultLatencyBuckets,
  }) {
    return _histograms.putIfAbsent(
      name,
      () => HistogramMetric(name: name, help: help, buckets: buckets),
    );
  }

  /// Renders all registered metrics in Prometheus exposition text format (`0.0.4`).
  String renderPrometheus() {
    final buffer = StringBuffer();

    final counterNames = _counters.keys.toList()..sort();
    for (final name in counterNames) {
      _counters[name]!.writePrometheus(buffer);
    }

    final gaugeNames = _gauges.keys.toList()..sort();
    for (final name in gaugeNames) {
      _gauges[name]!.writePrometheus(buffer);
    }

    final histogramNames = _histograms.keys.toList()..sort();
    for (final name in histogramNames) {
      _histograms[name]!.writePrometheus(buffer);
    }

    if (includeProcessMetrics) {
      final uptimeSeconds =
          DateTime.now().toUtc().difference(_startedAt).inMilliseconds / 1000.0;
      buffer.writeln(
        '# HELP khadem_process_uptime_seconds Process uptime in seconds',
      );
      buffer.writeln('# TYPE khadem_process_uptime_seconds gauge');
      buffer.writeln(
        'khadem_process_uptime_seconds ${_formatNumber(uptimeSeconds)}',
      );

      buffer.writeln(
        '# HELP khadem_process_resident_memory_bytes Process resident set size in bytes',
      );
      buffer.writeln('# TYPE khadem_process_resident_memory_bytes gauge');
      buffer.writeln(
        'khadem_process_resident_memory_bytes ${ProcessInfo.currentRss}',
      );
    }

    return buffer.toString();
  }
}

String _encodeLabelKey(Map<String, String> labels) {
  if (labels.isEmpty) return '';
  final sortedKeys = labels.keys.toList()..sort();
  final parts = sortedKeys
      .map((k) => '$k="${_escapeLabelValue(labels[k]!)}"')
      .join(',');
  return '{$parts}';
}

String _escapeLabelValue(String value) {
  return value
      .replaceAll('\\', '\\\\')
      .replaceAll('\n', '\\n')
      .replaceAll('"', '\\"');
}

String _formatNumber(double value) {
  if (value == value.roundToDouble()) {
    return value.toInt().toString();
  }
  return value.toString();
}
