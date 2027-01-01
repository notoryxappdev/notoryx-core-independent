import 'package:flutter/widgets.dart';

import '../app/range_rings.dart' show DistanceUnit, metresPerMile;
import '../app/units.dart';

/// A height or distance the person types in their own unit, read in metres.
class MeasureController {
  /// Starts at [metres], or empty. A [far] one is typed in kilometres or
  /// miles, others in metres or feet.
  MeasureController(double? metres, {this.far = false}) : _kept = metres;

  final bool far;

  /// What the text field edits.
  final field = TextEditingController();

  /// The exact value behind the text for as long as nobody changes it, so
  /// showing it in another unit never moves it.
  double? _kept;
  String _keptText = '';
  DistanceUnit _unit = DistanceUnit.metric;
  bool _written = false;

  double get _metresPerUnit => switch ((_unit, far)) {
    (DistanceUnit.metric, false) => 1,
    (DistanceUnit.metric, true) => 1000,
    (DistanceUnit.imperial, false) => metresPerFoot,
    (DistanceUnit.imperial, true) => metresPerMile,
  };

  /// "m", "ft", "km" or "mi".
  String get unitName => far
      ? (_unit == DistanceUnit.imperial ? 'mi' : 'km')
      : heightUnitName(_unit);

  /// What was typed, in metres; null when it isn't a number.
  double? get metres {
    if (!_written || field.text == _keptText) return _kept;
    final typed = double.tryParse(field.text.trim().replaceAll(',', '.'));
    return typed == null || !typed.isFinite ? null : typed * _metresPerUnit;
  }

  /// Writes the value in [unit]. Call it from build, before the field.
  void showIn(DistanceUnit unit) {
    if (_written && unit == _unit) return;
    final now = metres;
    final unreadable = _written && now == null && field.text.isNotEmpty;
    _unit = unit;
    _written = true;
    if (unreadable) return;
    _kept = now;
    _keptText = now == null ? '' : fieldNumber(now / _metresPerUnit);
    field.text = _keptText;
  }

  void dispose() => field.dispose();
}
