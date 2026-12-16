import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

const String _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

String? _normalize(String input) {
  final buffer = StringBuffer();
  for (final raw in input.toUpperCase().split('')) {
    if (raw.trim().isEmpty || raw == '-') continue;
    final char = switch (raw) { 'O' => '0', 'I' || 'L' => '1', _ => raw };
    if (!_alphabet.contains(char)) return null;
    buffer.write(char);
  }
  final value = buffer.toString();
  return value.length == 16 ? value : null;
}

bool isValidRecoveryKey(String input) {
  final compact = _normalize(input);
  if (compact == null) return false;
  final values = [for (final char in compact.split('')) _alphabet.indexOf(char)];
  var crc = 0x1F;
  for (final value in values.take(15)) {
    crc ^= value;
    for (var bit = 0; bit < 5; bit++) {
      final high = crc & 0x10;
      crc = ((crc << 1) ^ (high != 0 ? 0x05 : 0)) & 0x1F;
    }
  }
  return values.last == crc;
}

class RecoveryKeyInputFormatter extends TextInputFormatter {
  const RecoveryKeyInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final chars = <String>[];
    for (var raw in newValue.text.toUpperCase().split('')) {
      if (raw.trim().isEmpty || raw == '-') continue;
      raw = switch (raw) { 'O' => '0', 'I' || 'L' => '1', _ => raw };
      if (!_alphabet.contains(raw)) continue;
      chars.add(raw);
      if (chars.length == 16) break;
    }
    final compact = chars.join();
    final groups = <String>[];
    for (var index = 0; index < compact.length; index += 4) {
      final end = index + 4 < compact.length ? index + 4 : compact.length;
      groups.add(compact.substring(index, end));
    }
    final text = groups.join('-');
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class RecoveryKeyField extends StatelessWidget {
  const RecoveryKeyField({
    super.key,
    required this.controller,
    this.onChanged,
    this.enabled = true,
    this.autofocus = false,
    this.label = '重新输入恢复密钥',
  });

  final TextEditingController controller;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final bool autofocus;
  final String label;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      onChanged: onChanged,
      enabled: enabled,
      autofocus: autofocus,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.characters,
      inputFormatters: const [RecoveryKeyInputFormatter()],
      decoration: InputDecoration(
        labelText: label,
        hintText: 'XXXX-XXXX-XXXX-XXXX',
        border: const OutlineInputBorder(),
      ),
      validator: (value) {
        return isValidRecoveryKey(value ?? '') ? null : '恢复密钥不完整或有抄写错误';
      },
    );
  }
}
