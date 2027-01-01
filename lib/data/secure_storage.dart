/// The phone's secure storage, as everything in the app uses it.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The one way into the phone's secure storage.
///
/// By default the package answers a failed read on Android by deleting what
/// it could not read, or everything, and then says there was nothing. A phone
/// that can't read its keys for a moment would lose the key to the saved
/// chats that way. So a read that fails is an error here, and nothing is
/// deleted: whoever reads has to tell "nothing saved" from "can't be read".
///
/// Only this option differs from the package's own, so what earlier versions
/// saved is found and read as before. The package goes by the options of
/// whoever uses it first, which is why there is only this one.
const secureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
);
