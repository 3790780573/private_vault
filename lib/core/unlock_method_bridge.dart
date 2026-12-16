import 'package:flutter/services.dart';

class UnlockMethodBridge {
  UnlockMethodBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/security');

  final MethodChannel _channel;

  Future<String> read() async {
    try {
      return await _channel.invokeMethod<String>('vault.unlockMethod') ?? 'pin6';
    } on PlatformException {
      return 'pin6';
    }
  }
}
