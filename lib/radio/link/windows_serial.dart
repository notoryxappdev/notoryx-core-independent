/// USB serial ports on Windows, through the system's own functions.
///
/// Windows keeps a COM number for each device, so a port's name is enough
/// to find it again.
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'serial_radio_link.dart';

/// A serial port that is open. All calls return at once, or nearly.
abstract interface class OpenSerialPort {
  /// What has come in since the last call, or null once the port is gone.
  Uint8List? read();

  /// Whether all of [bytes] was written.
  bool write(Uint8List bytes);

  void close();
}

/// The COM ports among [names], lowest number first. [target] gives the
/// system's own name for a port; Bluetooth ports are left out by it, since
/// opening one can hang.
List<String> radioComPorts(
  Iterable<String> names,
  String? Function(String name) target,
) {
  final ports = <(int, String)>[];
  for (final name in names) {
    final number = RegExp(r'^COM(\d+)$').firstMatch(name)?.group(1);
    if (number == null) continue;
    final device = target(name)?.toLowerCase() ?? '';
    if (device.contains('bth') || device.contains('bluetooth')) continue;
    ports.add((int.parse(number), name));
  }
  ports.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, name) in ports) name];
}

/// The names in [units], which each end with a zero.
List<String> splitNames(List<int> units) => [
  for (final part in String.fromCharCodes(units).split('\u0000'))
    if (part.isNotEmpty) part,
];

/// Windows' `DCB` for [baudRate], 8 data bits, no parity and 1 stop bit,
/// with no flow control. DTR is on and RTS off, as on the other systems.
Uint8List portSettings(int baudRate) {
  const size = 28;
  final data = ByteData(size)
    ..setUint32(0, size, Endian.little)
    ..setUint32(4, baudRate, Endian.little)
    // fBinary, and DTR_CONTROL_ENABLE in bits 4 and 5.
    ..setUint32(8, 0x1 | 0x1 << 4, Endian.little)
    ..setUint8(18, 8)
    // Never used, but Windows refuses the two being the same.
    ..setUint8(21, 0x11)
    ..setUint8(22, 0x13);
  return data.buffer.asUint8List();
}

/// Windows' `COMMTIMEOUTS`: reading gives what is there without waiting,
/// and writing gives up after [write].
Uint8List portTimeouts(Duration write) {
  final data = ByteData(20)
    ..setUint32(0, 0xffffffff, Endian.little)
    ..setUint32(16, write.inMilliseconds, Endian.little);
  return data.buffer.asUint8List();
}

/// Looks at [port] over and over and hands on what comes in, until it is
/// gone or closed.
final class SerialPump {
  SerialPump(
    this.port, {
    required this.onBytes,
    required this.onClosed,
    Duration every = const Duration(milliseconds: 15),
  }) {
    _timer = Timer.periodic(every, (_) => _look());
  }

  final OpenSerialPort port;
  final void Function(Uint8List bytes) onBytes;
  final void Function() onClosed;
  late final Timer _timer;
  bool _closed = false;

  void _look() {
    while (!_closed) {
      final bytes = port.read();
      if (bytes == null) return close();
      if (bytes.isEmpty) return;
      onBytes(bytes);
    }
  }

  /// Whether [bytes] went out. A port that won't take them is closed.
  bool write(Uint8List bytes) {
    if (_closed) return false;
    final done = port.write(bytes);
    if (!done) close();
    return done;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer.cancel();
    port.close();
    onClosed();
  }
}

/// Lists the COM ports a radio could be on.
List<String> windowsComPorts() {
  final kernel = _Kernel();
  return radioComPorts(
    splitNames(kernel.dosDevices(null)),
    (name) => splitNames(kernel.dosDevices(name)).firstOrNull,
  );
}

/// Where an isolate that looks after a port tells of it, the port's name and
/// how fast it is.
typedef PortStart = (SendPort app, String name, int baudRate);

/// A COM port on Windows. Null when it can't be opened: it is gone, or
/// another program has it.
Future<SerialByteChannel?> openWindowsPort(String name, int baudRate) =>
    openInIsolate(_work, name, baudRate);

/// Opens a port by [work], in an isolate of its own so that a slow port
/// never holds up the app. Null when [work] ends without a port.
Future<SerialByteChannel?> openInIsolate(
  void Function(PortStart start) work,
  String name,
  int baudRate,
) async {
  final messages = ReceivePort();
  final events = messages.asBroadcastStream();
  final first = events.first;
  try {
    await Isolate.spawn(work, (
      messages.sendPort,
      name,
      baudRate,
    ), onExit: messages.sendPort);
  } on Object {
    messages.close();
    rethrow;
  }
  final answer = await first;
  if (answer is! SendPort) {
    messages.close();
    return null;
  }
  return PumpedChannel(answer, events, messages.close);
}

/// The app's end of a port that an isolate looks after. What comes from
/// there is bytes, `(number, done)` for a write, or null once it is closed.
final class PumpedChannel implements SerialByteChannel {
  PumpedChannel(this._worker, Stream<Object?> events, this._done) {
    _events = events.listen((event) {
      switch (event) {
        case final Uint8List bytes:
          _bytes.add(bytes);
        case (final int number, final bool done):
          final waiting = _writes.remove(number);
          done
              ? waiting?.complete()
              : waiting?.completeError(const SerialWriteFailed());
        case null:
          _end();
      }
    });
  }

  final SendPort _worker;
  final void Function() _done;
  late final StreamSubscription<Object?> _events;
  final _bytes = StreamController<Uint8List>();
  final _writes = <int, Completer<void>>{};
  final _over = Completer<void>();
  int _number = 0;
  bool _closing = false;

  @override
  Stream<Uint8List> get input => _bytes.stream;

  @override
  Future<void> write(Uint8List bytes) {
    if (_over.isCompleted || _closing) {
      return Future.error(const SerialWriteFailed());
    }
    final done = _writes[++_number] = Completer<void>();
    _worker.send((_number, bytes));
    return done.future;
  }

  @override
  Future<void> close() {
    if (!_closing && !_over.isCompleted) _worker.send(null);
    _closing = true;
    return _over.future;
  }

  void _end() {
    if (_over.isCompleted) return;
    for (final waiting in _writes.values) {
      waiting.completeError(const SerialWriteFailed());
    }
    _writes.clear();
    unawaited(_events.cancel());
    _done();
    unawaited(_bytes.close());
    _over.complete();
  }
}

final class SerialWriteFailed implements Exception {
  const SerialWriteFailed();

  @override
  String toString() => 'The serial port did not take the data';
}

void _work(PortStart start) {
  final (app, name, baudRate) = start;
  final OpenSerialPort? port;
  try {
    port = _WindowsPort.open(name, baudRate);
  } on Object {
    app.send(null);
    return;
  }
  if (port == null) return app.send(null);
  pumpPort(port, app);
}

/// Serves [port] to the [PumpedChannel] at [app].
void pumpPort(OpenSerialPort port, SendPort app) {
  final orders = ReceivePort();
  final pump = SerialPump(
    port,
    onBytes: app.send,
    onClosed: () {
      orders.close();
      app.send(null);
    },
  );
  app.send(orders.sendPort);
  orders.listen((order) {
    switch (order) {
      case (final int number, final Uint8List bytes):
        app.send((number, pump.write(bytes)));
      case null:
        pump.close();
    }
  });
}

final class _WindowsPort implements OpenSerialPort {
  _WindowsPort._(this._kernel, this._handle)
    : _buffer = _kernel.take(_size + 4);

  static const _size = 1024;
  static const _invalid = -1;

  static _WindowsPort? open(String name, int baudRate) {
    final kernel = _Kernel();
    final path = kernel.text('\\\\.\\$name');
    // To read and write, by nobody else, and only if it is there.
    final handle = kernel.createFile(path, 0xC0000000, 0, 0, 3, 0, 0);
    kernel.give(path.cast());
    if (handle == _invalid) return null;
    bool set(Uint8List settings, int Function(int, Pointer<Uint8>) use) {
      final memory = kernel.take(settings.length);
      memory.asTypedList(settings.length).setAll(0, settings);
      final ok = use(handle, memory) != 0;
      kernel.give(memory);
      return ok;
    }

    if (!set(portSettings(baudRate), kernel.setCommState) ||
        !set(
          portTimeouts(const Duration(seconds: 2)),
          kernel.setCommTimeouts,
        )) {
      kernel.closeHandle(handle);
      return null;
    }
    return _WindowsPort._(kernel, handle);
  }

  final _Kernel _kernel;
  final int _handle;

  /// Room for the data, and before it for how much there is of it.
  final Pointer<Uint8> _buffer;

  Pointer<Uint8> get _data => _buffer + 4;

  int get _count => _buffer.cast<Uint32>().value;

  @override
  Uint8List? read() =>
      _kernel.readFile(_handle, _data, _size, _buffer.cast(), 0) == 0
      ? null
      : Uint8List.fromList(_data.asTypedList(_count));

  @override
  bool write(Uint8List bytes) {
    for (var from = 0; from < bytes.length;) {
      final left = bytes.length - from;
      final now = left < _size ? left : _size;
      _data.asTypedList(now).setRange(0, now, bytes, from);
      final ok = _kernel.writeFile(_handle, _data, now, _buffer.cast(), 0) != 0;
      if (!ok || _count == 0) return false;
      from += _count;
    }
    return true;
  }

  @override
  void close() {
    _kernel
      ..closeHandle(_handle)
      ..give(_buffer);
  }
}

typedef _SetNative = Int32 Function(IntPtr, Pointer<Uint8>);
typedef _MoveNative = Int32 Function(
  IntPtr,
  Pointer<Uint8>,
  Uint32,
  Pointer<Uint32>,
  IntPtr,
);
typedef _Move = int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, int);

/// The few functions of Windows that this needs.
final class _Kernel {
  final _library = DynamicLibrary.open('kernel32.dll');

  late final createFile = _library
      .lookupFunction<
        IntPtr Function(
          Pointer<Uint16>,
          Uint32,
          Uint32,
          IntPtr,
          Uint32,
          Uint32,
          IntPtr,
        ),
        int Function(Pointer<Uint16>, int, int, int, int, int, int)
      >('CreateFileW');
  late final closeHandle = _library
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  late final setCommState = _library
      .lookupFunction<_SetNative, int Function(int, Pointer<Uint8>)>(
        'SetCommState',
      );
  late final setCommTimeouts = _library
      .lookupFunction<_SetNative, int Function(int, Pointer<Uint8>)>(
        'SetCommTimeouts',
      );
  late final readFile = _library.lookupFunction<_MoveNative, _Move>('ReadFile');
  late final writeFile = _library.lookupFunction<_MoveNative, _Move>(
    'WriteFile',
  );
  late final _queryDosDevice = _library
      .lookupFunction<
        Uint32 Function(Pointer<Uint16>, Pointer<Uint16>, Uint32),
        int Function(Pointer<Uint16>, Pointer<Uint16>, int)
      >('QueryDosDeviceW');
  late final _localAlloc = _library
      .lookupFunction<
        Pointer<Uint8> Function(Uint32, IntPtr),
        Pointer<Uint8> Function(int, int)
      >('LocalAlloc');
  late final _localFree = _library
      .lookupFunction<
        IntPtr Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)
      >('LocalFree');

  /// Memory for [bytes] bytes, all zero, until it is given back.
  Pointer<Uint8> take(int bytes) {
    final memory = _localAlloc(0x40, bytes);
    if (memory == nullptr) throw StateError('no memory');
    return memory;
  }

  void give(Pointer<Uint8> memory) => _localFree(memory);

  Pointer<Uint16> text(String text) {
    final memory = take((text.length + 1) * 2).cast<Uint16>();
    memory.asTypedList(text.length).setAll(0, text.codeUnits);
    return memory;
  }

  /// The names of all devices, or what stands behind [name].
  List<int> dosDevices(String? name) {
    const room = 65536;
    final asked = name == null ? nullptr : text(name);
    final answer = take(room * 2);
    try {
      final units = answer.cast<Uint16>();
      final count = _queryDosDevice(asked.cast(), units, room);
      return [...units.asTypedList(count)];
    } finally {
      give(answer);
      if (asked != nullptr) give(asked.cast());
    }
  }
}
