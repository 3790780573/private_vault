enum WipePhase { normal, pending, recoveryOpen, wiping, wiped }

class WipePolicy {
  WipePolicy._();

  static const int maximumPendingMs = 10800000;
  static const int rollbackToleranceMs = 2000;
}

class WipeClockSample {
  const WipeClockSample({
    required this.wallUtcMs,
    required this.uptimeMs,
    required this.bootToken,
  });

  final int wallUtcMs;
  final int uptimeMs;
  final String bootToken;
}

class WipeSnapshot {
  const WipeSnapshot._({
    required this.phase,
    required this.recoveryLaunches,
    required this.deadlineWallMs,
    required this.triggeredUptimeMs,
    required this.lastObservedWallMs,
    required this.bootToken,
  });

  const WipeSnapshot.normal()
    : phase = WipePhase.normal,
      recoveryLaunches = 0,
      deadlineWallMs = null,
      triggeredUptimeMs = null,
      lastObservedWallMs = null,
      bootToken = null;

  const WipeSnapshot.wiped()
    : phase = WipePhase.wiped,
      recoveryLaunches = 0,
      deadlineWallMs = null,
      triggeredUptimeMs = null,
      lastObservedWallMs = null,
      bootToken = null;

  final WipePhase phase;
  final int recoveryLaunches;
  final int? deadlineWallMs;
  final int? triggeredUptimeMs;
  final int? lastObservedWallMs;
  final String? bootToken;

  bool get wipePending =>
      phase == WipePhase.pending ||
      phase == WipePhase.recoveryOpen ||
      phase == WipePhase.wiping;

  bool get requiresRecoveryScreen => phase == WipePhase.recoveryOpen;

  WipeSnapshot trigger(WipeClockSample sample) {
    if (phase != WipePhase.normal) {
      throw StateError('Emergency wipe can only be triggered from normal');
    }
    return WipeSnapshot._(
      phase: WipePhase.pending,
      recoveryLaunches: 0,
      deadlineWallMs: sample.wallUtcMs + WipePolicy.maximumPendingMs,
      triggeredUptimeMs: sample.uptimeMs,
      lastObservedWallMs: sample.wallUtcMs,
      bootToken: sample.bootToken,
    );
  }

  WipeSnapshot onColdStart(WipeClockSample sample) {
    final checked = _guard(sample);
    if (checked.phase == WipePhase.pending) {
      if (checked.recoveryLaunches > 0) return checked._wipeNow();
      return checked._copy(
        phase: WipePhase.recoveryOpen,
        recoveryLaunches: 1,
      );
    }
    if (checked.phase == WipePhase.recoveryOpen) {
      return checked._wipeNow();
    }
    return checked;
  }

  WipeSnapshot onTick(WipeClockSample sample) => _guard(sample);

  WipeSnapshot onRecoveryCommitted() {
    if (phase != WipePhase.recoveryOpen) {
      throw StateError('Recovery commit is not allowed in $phase');
    }
    return const WipeSnapshot.normal();
  }

  WipeSnapshot onWipeFinished() {
    if (phase != WipePhase.wiping) {
      throw StateError('Wipe completion is not allowed in $phase');
    }
    return const WipeSnapshot.wiped();
  }

  WipeSnapshot beginNewVault() {
    if (phase != WipePhase.wiped) {
      throw StateError('New vault is not allowed in $phase');
    }
    return const WipeSnapshot.normal();
  }

  WipeSnapshot _guard(WipeClockSample sample) {
    if (phase != WipePhase.pending && phase != WipePhase.recoveryOpen) {
      return this;
    }
    final deadline = deadlineWallMs;
    final triggerUptime = triggeredUptimeMs;
    final lastWall = lastObservedWallMs;
    final token = bootToken;
    if (deadline == null ||
        triggerUptime == null ||
        lastWall == null ||
        token == null ||
        token.isEmpty) {
      return _wipeNow();
    }

    final clockRolledBack =
        sample.wallUtcMs + WipePolicy.rollbackToleranceMs < lastWall;
    final bootChanged =
        sample.bootToken != token || sample.uptimeMs < triggerUptime;
    final wallExpired = sample.wallUtcMs >= deadline;
    final monotonicExpired =
        sample.uptimeMs - triggerUptime >= WipePolicy.maximumPendingMs;
    if (clockRolledBack || bootChanged || wallExpired || monotonicExpired) {
      return _wipeNow();
    }
    if (sample.wallUtcMs > lastWall) {
      return _copy(lastObservedWallMs: sample.wallUtcMs);
    }
    return this;
  }

  WipeSnapshot _wipeNow() => _copy(phase: WipePhase.wiping);

  WipeSnapshot _copy({
    WipePhase? phase,
    int? recoveryLaunches,
    int? lastObservedWallMs,
  }) {
    return WipeSnapshot._(
      phase: phase ?? this.phase,
      recoveryLaunches: recoveryLaunches ?? this.recoveryLaunches,
      deadlineWallMs: deadlineWallMs,
      triggeredUptimeMs: triggeredUptimeMs,
      lastObservedWallMs: lastObservedWallMs ?? this.lastObservedWallMs,
      bootToken: bootToken,
    );
  }

  Map<String, Object?> toJson() => {
    'phase': phase.name,
    'recovery_launches': recoveryLaunches,
    'deadline_wall_ms': deadlineWallMs,
    'triggered_uptime_ms': triggeredUptimeMs,
    'last_observed_wall_ms': lastObservedWallMs,
    'boot_token': bootToken,
  };

  factory WipeSnapshot.fromJson(Map<String, Object?> json) {
    final rawPhase = json['phase'];
    WipePhase? parsedPhase;
    for (final candidate in WipePhase.values) {
      if (candidate.name == rawPhase) parsedPhase = candidate;
    }
    if (parsedPhase == null) {
      throw FormatException('Unknown wipe phase: $rawPhase');
    }
    if (parsedPhase == WipePhase.normal) {
      return const WipeSnapshot.normal();
    }
    if (parsedPhase == WipePhase.wiped) {
      return const WipeSnapshot.wiped();
    }

    final launches = _intField(json, 'recovery_launches');
    final deadline = _nullableIntField(json, 'deadline_wall_ms');
    final triggerUptime = _nullableIntField(json, 'triggered_uptime_ms');
    final lastWall = _nullableIntField(json, 'last_observed_wall_ms');
    final token = _nullableStringField(json, 'boot_token');
    if (launches < 0 ||
        launches > 1 ||
        deadline == null ||
        triggerUptime == null ||
        lastWall == null ||
        token == null ||
        token.isEmpty) {
      throw const FormatException('Incomplete persisted wipe snapshot');
    }
    return WipeSnapshot._(
      phase: parsedPhase,
      recoveryLaunches: launches,
      deadlineWallMs: deadline,
      triggeredUptimeMs: triggerUptime,
      lastObservedWallMs: lastWall,
      bootToken: token,
    );
  }
}

int _intField(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  throw FormatException('$key must be an integer');
}

int? _nullableIntField(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is int) return value;
  throw FormatException('$key must be an integer or null');
}

String? _nullableStringField(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is String) return value;
  throw FormatException('$key must be a string or null');
}
