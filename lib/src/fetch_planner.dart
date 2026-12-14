import 'dart:convert';

enum FetchKind { refresh, discovery, resources }

class FetchJob {
  final String id, source;
  final FetchKind kind;
  final int gaps;
  final DateTime? lastSuccess;
  final Duration interval;

  /// Purpose: Describe one eligible background operation.
  /// Inputs: Stable item and source, missing fields and freshness window.
  /// Returns: Immutable candidate.
  /// Side effects: None.
  /// Notes: Manual actions never need a reservation.
  const FetchJob(
    this.id,
    this.kind, {
    this.source = '',
    this.gaps = 0,
    this.lastSuccess,
    required this.interval,
  });

  /// Purpose: Isolate clocks across operations and providers.
  /// Inputs: Job identity.
  /// Returns: Collision-free ledger key.
  /// Side effects: None.
  /// Notes: Components may include separators.
  String get key => jsonEncode([id, kind.name, source]);
}

class FetchPlanner {
  final Map<String, dynamic> _jobs = {};
  final List<Map<String, dynamic>> _recent = [];
  final DateTime now;

  /// Purpose: Restore local scheduling state after a restart.
  /// Inputs: UTC clock and previously serialized ledger.
  /// Returns: Planner with expired reservations removed.
  /// Side effects: None.
  /// Notes: Future timestamps after a clock correction are ignored.
  FetchPlanner(this.now, Object? saved) {
    if (saved case {'jobs': Map<String, dynamic> jobs, 'recent': List recent}) {
      _jobs.addAll(jobs);
      for (final row in recent.whereType<Map<String, dynamic>>()) {
        final at = _date(row['at']);
        if (at != null && now.difference(at) < const Duration(days: 1))
          _recent.add(row);
      }
    }
  }

  /// Purpose: Validate a stored attempt time.
  /// Inputs: ISO timestamp.
  /// Returns: UTC instant or null.
  /// Side effects: None.
  /// Notes: Tolerates malformed records.
  DateTime? _date(Object? value) {
    final time = DateTime.tryParse('$value')?.toUtc();
    return time != null && !time.isAfter(now) ? time : null;
  }

  /// Purpose: Compute a bounded retry delay.
  /// Inputs: Consecutive failures.
  /// Returns: Retry interval.
  /// Side effects: None.
  /// Notes: A successful request clears failures.
  static Duration retry(int failures) =>
      Duration(hours: const [1, 6, 24, 168][(failures - 1).clamp(0, 3)]);

  /// Purpose: Choose freshness from broadcast and coverage facts.
  /// Inputs: Job type and observed state.
  /// Returns: Minimum interval between successful attempts.
  /// Side effects: None.
  /// Notes: Discovery and refresh use independent clocks.
  static Duration interval(
    FetchKind kind, {
    bool ended = false,
    bool watched = false,
    bool missing = false,
    bool justAired = false,
  }) => switch (kind) {
    FetchKind.discovery => const Duration(days: 30),
    FetchKind.refresh => Duration(days: ended ? 14 : 1),
    FetchKind.resources when watched => const Duration(days: 14),
    FetchKind.resources when ended => Duration(days: missing ? 1 : 7),
    FetchKind.resources when justAired && missing => const Duration(
      minutes: 30,
    ),
    FetchKind.resources => Duration(hours: missing ? 1 : 6),
  };

  /// Purpose: Pick and reserve one task before starting network work.
  /// Inputs: Eligible jobs and live record IDs.
  /// Returns: Highest priority due task, or null when throttled.
  /// Side effects: Updates local attempt, wait and rolling budget state.
  /// Notes: Waiting earns priority so a large library still rotates.
  FetchJob? reserve(Iterable<FetchJob> candidates, Set<String> live) {
    _jobs.removeWhere((_, v) => v is! Map || !live.contains(v['id']));
    if (_recent.length >= 48 ||
        _recent
                .where(
                  (r) =>
                      now.difference(_date(r['at'])!) <
                      const Duration(minutes: 15),
                )
                .length >=
            12)
      return null;
    final cooling = {
      for (final r in _recent)
        if (now.difference(_date(r['at'])!) < const Duration(minutes: 30))
          r['id'],
    };
    FetchJob? best;
    int? high;
    for (final job in candidates) {
      if (cooling.contains(job.id)) continue;
      final state = _jobs[job.key] as Map?;
      final at = _date(state?['at']);
      final failures = state?['failures'] is int
          ? state!['failures'] as int
          : 0;
      final last = job.lastSuccess;
      if (last != null &&
          !last.isAfter(now) &&
          now.difference(last) < job.interval)
        continue;
      final delay = state?['reserved'] == true
          ? retry(failures + 1)
          : failures > 0
          ? retry(failures)
          : job.interval;
      if (at != null && now.difference(at) < delay) continue;
      final since = _date(state?['waiting']) ?? now;
      _jobs[job.key] = {
        'id': job.id,
        ...?state,
        'waiting': since.toUtc().toIso8601String(),
      };
      final score =
          job.gaps.clamp(0, 8) * 12 +
          now.difference(since).inHours +
          (last == null ? 8 : now.difference(last).inDays.clamp(0, 7)) +
          (job.kind == FetchKind.refresh ? 2 : 0);
      if (high == null ||
          score > high ||
          (score == high &&
              last != null &&
              best?.lastSuccess != null &&
              last.isBefore(best!.lastSuccess!))) {
        best = job;
        high = score;
      }
    }
    if (best != null) {
      final row = {'id': best.id, 'at': now.toUtc().toIso8601String()};
      _recent.add(row);
      _jobs[best.key] = {
        ...row,
        'reserved': true,
        'failures': (_jobs[best.key] as Map)['failures'] ?? 0,
      };
    }
    return best;
  }

  /// Purpose: Record the outcome of a reservation.
  /// Inputs: Reserved job and request result.
  /// Returns: None.
  /// Side effects: Changes only this job's backoff.
  /// Notes: An empty valid result counts as success.
  void finish(FetchJob job, bool success) {
    final row = _jobs[job.key] as Map;
    row.remove('reserved');
    row['failures'] = success
        ? 0
        : (row['failures'] is int ? row['failures'] as int : 0) + 1;
  }

  /// Purpose: Serialize local scheduling state.
  /// Inputs: None.
  /// Returns: JSON value for device-local persistence.
  /// Side effects: None.
  /// Notes: Never add this ledger to sync modules.
  Map<String, dynamic> toJson() => {'jobs': _jobs, 'recent': _recent};
}
