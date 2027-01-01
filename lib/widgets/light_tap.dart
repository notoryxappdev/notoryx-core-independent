import 'dart:async';

import 'package:flutter/services.dart';

/// The short tick under the finger when a tile or chip is tapped. Phones
/// with touch vibration turned off stay still.
void lightTap() => unawaited(HapticFeedback.selectionClick());

/// [then], with a [lightTap] first. Null stays null, so a chip that is
/// switched off still is.
ValueChanged<T>? ticked<T>(ValueChanged<T>? then) => then == null
    ? null
    : (value) {
        lightTap();
        then(value);
      };
