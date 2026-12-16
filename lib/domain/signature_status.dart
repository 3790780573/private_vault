enum SignatureExpiryOrigin {
  embeddedProvisioningProfile('embedded_profile'),
  installEstimate('install_estimate'),
  unknown('unknown');

  const SignatureExpiryOrigin(this.wire);
  final String wire;
}

class SignatureStatus {
  const SignatureStatus._(this.expiresAtUtcMs, this.origin)
    : assert(expiresAtUtcMs == null || expiresAtUtcMs > 0);

  const SignatureStatus.unknown()
    : expiresAtUtcMs = null,
      origin = SignatureExpiryOrigin.unknown;

  static const Duration backupLeadTime = Duration(hours: 27);

  final int? expiresAtUtcMs;
  final SignatureExpiryOrigin origin;

  factory SignatureStatus.embeddedProfile(int expiresAtUtcMs) {
    if (expiresAtUtcMs <= 0) {
      throw ArgumentError.value(expiresAtUtcMs, 'expiresAtUtcMs');
    }
    return SignatureStatus._(
      expiresAtUtcMs,
      SignatureExpiryOrigin.embeddedProvisioningProfile,
    );
  }

  factory SignatureStatus.installEstimate(int expiresAtUtcMs) {
    if (expiresAtUtcMs <= 0) {
      throw ArgumentError.value(expiresAtUtcMs, 'expiresAtUtcMs');
    }
    return SignatureStatus._(
      expiresAtUtcMs,
      SignatureExpiryOrigin.installEstimate,
    );
  }

  factory SignatureStatus.fromNative({
    required String origin,
    int? expiresAtUtcMs,
  }) {
    if (expiresAtUtcMs != null && expiresAtUtcMs > 0) {
      if (origin == SignatureExpiryOrigin.embeddedProvisioningProfile.wire) {
        return SignatureStatus.embeddedProfile(expiresAtUtcMs);
      }
      if (origin == SignatureExpiryOrigin.installEstimate.wire) {
        return SignatureStatus.installEstimate(expiresAtUtcMs);
      }
    }
    return const SignatureStatus.unknown();
  }

  bool get isEstimate => origin == SignatureExpiryOrigin.installEstimate;

  Duration? remainingAt(int nowUtcMs) {
    final expiry = expiresAtUtcMs;
    if (expiry == null) return null;
    return Duration(milliseconds: expiry - nowUtcMs);
  }

  bool backupDueAt(int nowUtcMs) {
    final remaining = remainingAt(nowUtcMs);
    return remaining != null && remaining <= backupLeadTime;
  }

  String remainingLabelAt(int nowUtcMs) {
    final remaining = remainingAt(nowUtcMs);
    if (remaining == null) return '未知';
    if (remaining <= Duration.zero) return '已过期';

    final totalSeconds = remaining.inSeconds;
    final days = totalSeconds ~/ 86400;
    final hours = (totalSeconds % 86400) ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final suffix = isEstimate ? '（估算）' : '';
    return '剩余 $days天$hours小时$minutes分钟$suffix';
  }
}
