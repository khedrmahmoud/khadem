import 'dart:math';

import '../../../support/helpers/hash_helper.dart';
import '../seeding/seeder_exceptions.dart';

/// Deterministic, zero-dependency realistic fake data generator for seeders
/// and factories.
///
/// Provide an integer [seed] for reproducible test or CI datasets:
/// ```dart
/// final fake = FakeData(42);
/// final email = fake.unique.email();
/// ```
class FakeData {
  final Random _random;
  late final FakeUnique _unique;

  /// Creates a [FakeData] generator.
  ///
  /// When [seed] is provided, generated sequences are completely deterministic.
  FakeData([int? seed]) : _random = seed != null ? Random(seed) : Random() {
    _unique = FakeUnique._(this);
  }

  /// Helper enforcing unique generated values within this [FakeData] instance.
  FakeUnique get unique => _unique;

  /// Picks a single random element from [items].
  ///
  /// Throws [ArgumentError] if [items] is empty.
  T element<T>(List<T> items) {
    if (items.isEmpty) {
      throw ArgumentError.value(items, 'items', 'Cannot pick from empty list.');
    }
    return items[_random.nextInt(items.length)];
  }

  /// Picks up to [count] distinct elements from [items].
  List<T> elements<T>(List<T> items, int count) {
    if (count < 0) {
      throw ArgumentError.value(count, 'count', 'Must be non-negative.');
    }
    if (count == 0 || items.isEmpty) {
      return const [];
    }
    final pool = List<T>.from(items)..shuffle(_random);
    return pool.take(count).toList();
  }

  /// Generates a random integer between [min] and [max] inclusive.
  int integer({int min = 0, int max = 10000}) {
    if (min > max) {
      throw ArgumentError('min ($min) cannot exceed max ($max).');
    }
    return min + _random.nextInt(max - min + 1);
  }

  /// Generates a random double between [min] and [max], rounded to
  /// [fractionDigits] decimal places.
  double decimal({
    double min = 0.0,
    double max = 1000.0,
    int fractionDigits = 2,
  }) {
    if (min > max) {
      throw ArgumentError('min ($min) cannot exceed max ($max).');
    }
    final raw = min + _random.nextDouble() * (max - min);
    return double.parse(raw.toStringAsFixed(fractionDigits));
  }

  /// Generates a random boolean with optional [probability] of being `true`.
  bool boolean({double probability = 0.5}) {
    if (probability <= 0) return false;
    if (probability >= 1) return true;
    return _random.nextDouble() < probability;
  }

  /// Generates a realistic first name.
  String firstName() => element(_firstNames);

  /// Generates a realistic last name.
  String lastName() => element(_lastNames);

  /// Generates a full name (`"<firstName> <lastName>"`).
  String fullName() => '${firstName()} ${lastName()}';

  /// Generates a lowercase URL/login-safe username.
  String username() {
    final first = firstName().toLowerCase();
    final last = lastName().toLowerCase();
    final suffix = integer(min: 10, max: 9999);
    return '${first}_$last$suffix';
  }

  /// Generates a synthetic email address using [domain] (defaults to an RFC
  /// 2606 example domain so emails are safe for testing).
  String email({String? domain}) {
    final chosenDomain = domain ?? element(_safeDomains);
    final local = username();
    return '$local@$chosenDomain';
  }

  /// Alias for [email] using a reserved `.example` domain.
  String safeEmail() => email(domain: 'example.com');

  /// Generates a plausible international phone number.
  String phone() {
    final area = integer(min: 200, max: 989);
    final prefix = integer(min: 200, max: 999);
    final line = integer(min: 1000, max: 9999);
    return '+1-$area-$prefix-$line';
  }

  /// Generates a single lowercase lorem word.
  String word() => element(_words);

  /// Generates [count] space-separated words.
  String words([int count = 3]) {
    if (count <= 0) return '';
    return List<String>.generate(count, (_) => word()).join(' ');
  }

  /// Generates a capitalized sentence of [wordCount] words.
  String sentence([int wordCount = 8]) {
    if (wordCount <= 0) return '';
    final tokens = List<String>.generate(wordCount, (_) => word());
    final first = tokens.first;
    tokens[0] = '${first[0].toUpperCase()}${first.substring(1)}';
    return '${tokens.join(' ')}.';
  }

  /// Generates a paragraph containing [sentenceCount] sentences.
  String paragraph([int sentenceCount = 3]) {
    if (sentenceCount <= 0) return '';
    return List<String>.generate(sentenceCount, (_) => sentence()).join(' ');
  }

  /// Generates a kebab-case URL slug of [wordCount] words plus numeric suffix.
  String slug([int wordCount = 3]) {
    final parts = List<String>.generate(wordCount, (_) => word());
    parts.add('${integer(min: 100, max: 999)}');
    return parts.join('-');
  }

  /// Generates a formatted RFC 4122 version-4 UUID string.
  String uuid() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final buf = StringBuffer();
    for (var i = 0; i < 16; i++) {
      if (i == 4 || i == 6 || i == 8 || i == 10) {
        buf.write('-');
      }
      buf.write(hex(bytes[i]));
    }
    return buf.toString();
  }

  /// Generates a realistic HTTPS URL.
  String url({String? path}) {
    final chosenDomain = element(_safeDomains);
    final cleanPath = path ?? slug(2);
    return 'https://$chosenDomain/$cleanPath';
  }

  /// Generates an RFC 5737 TEST-NET / random-looking IPv4 string.
  String ipv4() =>
      '${integer(min: 10, max: 223)}.${integer(max: 255)}.'
      '${integer(max: 255)}.${integer(min: 1, max: 254)}';

  /// Picks a realistic company name.
  String company() =>
      '${lastName()} ${element(const ['Technologies', 'Systems', 'Labs', 'Group', 'Cloud', 'Ventures'])}';

  /// Picks a city name.
  String city() => element(_cities);

  /// Picks a country name.
  String country() => element(_countries);

  /// Generates a monetary price between [min] and [max].
  double price({double min = 5.0, double max = 999.99}) =>
      decimal(min: min, max: max);

  /// Generates a UTC [DateTime] uniformly between [start] and [end].
  DateTime dateBetween(DateTime start, DateTime end) {
    final startMs = start.toUtc().millisecondsSinceEpoch;
    final endMs = end.toUtc().millisecondsSinceEpoch;
    if (startMs > endMs) {
      throw ArgumentError('start ($start) cannot be after end ($end).');
    }
    final span = endMs - startMs;
    if (span == 0) return start.toUtc();
    final offset = (_random.nextDouble() * span).floor();
    return DateTime.fromMillisecondsSinceEpoch(startMs + offset, isUtc: true);
  }

  /// Generates a UTC [DateTime] within the past [maxDays] days.
  DateTime pastDate({int maxDays = 365}) {
    final now = DateTime.now().toUtc();
    return dateBetween(now.subtract(Duration(days: maxDays)), now);
  }

  /// Generates a UTC [DateTime] within the next [maxDays] days.
  DateTime futureDate({int maxDays = 90}) {
    final now = DateTime.now().toUtc();
    return dateBetween(now, now.add(Duration(days: maxDays)));
  }

  /// Generates a salted PBKDF2-HMAC-SHA256 hash using [HashHelper].
  String passwordHash({String plainText = 'password123', int? iterations}) {
    if (iterations != null) {
      return HashHelper.hash(plainText, iterations: iterations);
    }
    return HashHelper.hash(plainText);
  }

  static const List<String> _firstNames = [
    'Omar',
    'Youssef',
    'Kareem',
    'Tariq',
    'Nadia',
    'Layla',
    'Salma',
    'Mariam',
    'Alice',
    'Liam',
    'Noah',
    'Emma',
    'Sophia',
    'Maya',
    'Ziad',
    'Hana',
  ];

  static const List<String> _lastNames = [
    'Hassan',
    'Mahmoud',
    'Ibrahim',
    'Farouk',
    'Mansour',
    'Nasser',
    'Walker',
    'Bennett',
    'Hayes',
    'Carter',
    'Morgan',
    'Parker',
    'Reed',
    'Kamel',
    'Saeed',
    'Adel',
  ];

  static const List<String> _safeDomains = [
    'example.com',
    'example.org',
    'example.net',
    'khadem.test',
  ];

  static const List<String> _cities = [
    'Cairo',
    'Alexandria',
    'Riyadh',
    'Dubai',
    'London',
    'Berlin',
    'Toronto',
    'Austin',
    'Singapore',
    'Tokyo',
  ];

  static const List<String> _countries = [
    'Egypt',
    'Saudi Arabia',
    'United Arab Emirates',
    'United Kingdom',
    'Germany',
    'Canada',
    'United States',
    'Singapore',
    'Japan',
    'France',
  ];

  static const List<String> _words = [
    'khadem',
    'aurora',
    'beacon',
    'cascade',
    'delta',
    'ember',
    'falcon',
    'granite',
    'harbor',
    'horizon',
    'kernel',
    'lantern',
    'matrix',
    'nebula',
    'nexus',
    'oasis',
    'orbit',
    'prism',
    'pulse',
    'quartz',
    'rapid',
    'summit',
    'timber',
    'vector',
    'vertex',
    'zenith',
  ];
}

/// Guarantees unique generated values per logical bucket on a [FakeData].
class FakeUnique {
  final FakeData _fake;
  final Map<String, Set<Object?>> _seen = {};
  final int _maxRetries;

  FakeUnique._(this._fake, [int maxRetries = 1000]) : _maxRetries = maxRetries;

  /// Generates a unique value in [bucket] by repeatedly invoking [generator].
  ///
  /// Throws [SeederException] after exceeding maximum retries.
  T next<T>(String bucket, T Function(FakeData fake) generator) {
    final seenSet = _seen.putIfAbsent(bucket, () => <Object?>{});
    for (var attempt = 0; attempt < _maxRetries; attempt++) {
      final candidate = generator(_fake);
      if (seenSet.add(candidate)) {
        return candidate;
      }
    }
    throw SeederException(
      'Unable to generate a unique value for "$bucket" after $_maxRetries attempts.',
    );
  }

  /// Generates a unique email address.
  String email({String? domain}) =>
      next('email', (f) => f.email(domain: domain));

  /// Generates a unique username.
  String username() => next('username', (f) => f.username());

  /// Generates a unique slug.
  String slug([int wordCount = 3]) => next('slug', (f) => f.slug(wordCount));

  /// Generates a unique UUID string.
  String uuid() => next('uuid', (f) => f.uuid());

  /// Generates a unique integer within [min]..[max].
  int integer({int min = 0, int max = 10000}) =>
      next('integer:$min:$max', (f) => f.integer(min: min, max: max));

  /// Clears uniqueness history for [bucket] or all buckets when omitted.
  void reset([String? bucket]) {
    if (bucket != null) {
      _seen.remove(bucket);
    } else {
      _seen.clear();
    }
  }
}
