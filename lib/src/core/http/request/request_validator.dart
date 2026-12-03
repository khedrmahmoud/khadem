import 'dart:async';

import 'package:khadem/src/core/validation/input_validator.dart';

import '../../../support/exceptions/validation_exception.dart';
import 'body_parser.dart';

/// Handles validation of request data against specified rules.
class RequestValidator {
  final BodyParser _bodyParser;

  RequestValidator(this._bodyParser);

  /// Validates the request body input against the given rules.
  ///
  /// Throws [ValidationException] if validation fails.
  /// Returns the validated input data if validation passes.
  Future<Map<String, dynamic>> validateBody(
    Map<String, dynamic> rules, {
    Map<String, String>? messages,
  }) async {
    final input = await _bodyParser.parse();

    // Merge uploaded files into the input data for validation
    if (_bodyParser.files != null) {
      input.addAll(_bodyParser.files as Map<String, dynamic>);
    }

    final validator = InputValidator(
      input,
      rules,
      customMessages: messages ?? {},
    );

    if (!await validator.passes()) {
      throw ValidationException(validator.errors);
    }

    // Return only the validated data that match rule root keys
    return _extractValidatedData(input, rules);
  }

  /// Validates specific input data against rules.
  Future<Map<String, dynamic>> validateData(
    Map<String, dynamic> data,
    Map<String, dynamic> rules,
  ) async {
    // If no files are provided in data, try to get them from the body parser
    final validationData = Map<String, dynamic>.from(data);
    if (_bodyParser.files != null && !validationData.containsKey('files')) {
      validationData.addAll(_bodyParser.files as Map<String, dynamic>);
    }

    final validator = InputValidator(validationData, rules);

    if (!await validator.passes()) {
      throw ValidationException(validator.errors);
    }

    // Return only the validated data that match rule root keys
    return _extractValidatedData(validationData, rules);
  }

  Map<String, dynamic> _extractValidatedData(
    Map<String, dynamic> source,
    Map<String, dynamic> rules,
  ) {
    final rootKeys = <String>{};
    for (final key in rules.keys) {
      final dotIndex = key.indexOf('.');
      rootKeys.add(dotIndex == -1 ? key : key.substring(0, dotIndex));
    }

    return <String, dynamic>{
      for (final key in rootKeys)
        if (source.containsKey(key)) key: source[key],
    };
  }
}
