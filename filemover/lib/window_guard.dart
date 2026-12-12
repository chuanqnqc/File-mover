import 'package:flutter/services.dart';

/// Lets the app delay closing the window while files are being changed.
///
/// The Windows runner handles this instead of Flutter's exit request, which is
/// skipped once another window, such as the folder picker, leaves a hidden
/// helper window behind.
abstract class WindowGuard {
  /// Called when the user tries to close the window while it is busy.
  set onCloseRequested(void Function()? callback);
  Future<void> setBusy(bool busy);
  Future<void> close();
}

class WindowsWindowGuard implements WindowGuard {
  static const _channel = MethodChannel('filemover/window');

  @override
  set onCloseRequested(void Function()? callback) =>
      _channel.setMethodCallHandler(
        callback == null
            ? null
            : (call) async {
                if (call.method == 'closeRequested') callback();
              },
      );

  @override
  Future<void> setBusy(bool busy) => _channel.invokeMethod('setBusy', busy);

  @override
  Future<void> close() => _channel.invokeMethod('close');
}
