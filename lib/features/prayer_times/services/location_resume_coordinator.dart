import 'dart:async';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Coalesces foreground-resume maintenance without owning location state.
class LocationResumeCoordinator {
  static const int _maximumPassesPerResumeDrain = 3;
  LocationResumeCoordinator({
    required this.isFixedLocation,
    required this.locationRevision,
    required this.locationReconciliationKey,
    required this.checkAutomaticLocation,
    required this.reconcilePrayerNotifications,
    required this.refreshPrayerTimesForTimeZone,
    this.hasPendingPrayerReconciliation,
    this.currentTimeZoneKey,
    @visibleForTesting this.beforeDrainTeardownForTesting,
  });

  final Future<bool> Function() isFixedLocation;
  final int Function() locationRevision;
  final Future<String> Function(int revision) locationReconciliationKey;
  final Future<void> Function() checkAutomaticLocation;
  final Future<bool> Function(String coalescingKey)
  reconcilePrayerNotifications;
  final Future<bool> Function() refreshPrayerTimesForTimeZone;
  final bool Function()? hasPendingPrayerReconciliation;
  final Future<String> Function()? currentTimeZoneKey;
  @visibleForTesting
  final Future<void> Function()? beforeDrainTeardownForTesting;

  Future<bool>? _inFlight;
  Future<void>? _timeZoneBaselineInFlight;
  int _resumeSequence = 0;
  int _resumeRequestSequence = 0;
  int _handledResumeRequestSequence = 0;
  String? _lastTimeZoneKey;
  String? _pendingTimeZoneKey;
  int? _pendingLocationRevision;
  bool _resumeDrainQueued = false;
  bool _queuedResumeIsAndroid = false;

  bool get isResumeInFlight => _inFlight != null;

  /// Captures the active timezone before the app is suspended, allowing the
  /// next resume to detect a change that happened entirely in the background.
  Future<void> primeTimeZoneBaseline() {
    if (_lastTimeZoneKey != null) return Future<void>.value();
    final existing = _timeZoneBaselineInFlight;
    if (existing != null) return existing;
    final operation = _readTimeZoneKey().then((key) {
      if (_lastTimeZoneKey == null && key != null) _lastTimeZoneKey = key;
    });
    _timeZoneBaselineInFlight = operation;
    return operation.whenComplete(() {
      if (identical(_timeZoneBaselineInFlight, operation)) {
        _timeZoneBaselineInFlight = null;
      }
    });
  }

  Future<bool> onResume({required bool isAndroid}) {
    final current = _inFlight;
    if (current != null) {
      _resumeRequestSequence++;
      _queuedResumeIsAndroid = isAndroid;
      return current;
    }
    final drain = _drain(isAndroid: isAndroid);
    late final Future<bool> sharedOperation;
    sharedOperation = drain.then(
      (result) => _completeSuccessfulDrain(result, sharedOperation),
      onError: (Object error, StackTrace stackTrace) {
        _finishDrain(sharedOperation);
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _inFlight = sharedOperation;
    return sharedOperation;
  }

  Future<bool> _completeSuccessfulDrain(bool result, Future<bool> owner) async {
    var queuedFollowUp = false;
    try {
      await beforeDrainTeardownForTesting?.call();
    } finally {
      queuedFollowUp = _finishDrain(owner);
    }
    // The current drain's Future remains false while its queued follow-up is
    // still running; it never claims the follow-up completed successfully.
    return queuedFollowUp ? false : result;
  }

  bool _finishDrain(Future<bool> owner) {
    if (!identical(_inFlight, owner)) return false;
    _inFlight = null;

    final shouldStartQueuedDrain =
        _resumeDrainQueued ||
        _resumeRequestSequence > _handledResumeRequestSequence;
    _resumeDrainQueued = false;
    if (!shouldStartQueuedDrain) return false;

    _handledResumeRequestSequence = _resumeRequestSequence;
    unawaited(
      onResume(isAndroid: _queuedResumeIsAndroid).catchError((_) => false),
    );
    return true;
  }

  /// Retains a location revision whose direct reconciliation failed. The next
  /// resume will reconcile using the latest saved snapshot and current zone.
  void markLocationReconciliationPending(int revision) {
    final pending = _pendingLocationRevision;
    if (pending == null || revision > pending) {
      _pendingLocationRevision = revision;
    }
  }

  void resolveLocationReconciliation(int revision, {required bool succeeded}) {
    if (!succeeded || locationRevision() != revision) return;
    final pending = _pendingLocationRevision;
    if (pending != null && pending <= revision) {
      _pendingLocationRevision = null;
    }
  }

  Future<bool> reconcileLocationRevision(
    int revision,
    Future<bool> Function() reconcile,
  ) async {
    markLocationReconciliationPending(revision);
    try {
      final succeeded = await reconcile();
      resolveLocationReconciliation(revision, succeeded: succeeded);
      return succeeded;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _drain({required bool isAndroid}) async {
    var lastSucceeded = false;
    for (var pass = 0; pass < _maximumPassesPerResumeDrain; pass++) {
      final requestSequenceAtPassStart = _resumeRequestSequence;
      _handledResumeRequestSequence = requestSequenceAtPassStart;
      final outcome = await _run(isAndroid: isAndroid);
      lastSucceeded = outcome.succeeded;

      var needsTrailingPass = outcome.newerStateObserved;
      final pendingLocation = _pendingLocationRevision;
      if (pendingLocation != null &&
          pendingLocation != outcome.completedState.locationRevision) {
        needsTrailingPass = true;
      }
      final pendingTimeZone = _pendingTimeZoneKey;
      if (pendingTimeZone != null &&
          pendingTimeZone != outcome.completedState.timeZoneKey) {
        needsTrailingPass = true;
      }
      var resumeRequestedDuringPass =
          _resumeRequestSequence > requestSequenceAtPassStart;
      if (resumeRequestedDuringPass) {
        final requestSequenceBeforeStateRead = _resumeRequestSequence;
        final latest = await _readStateSignature();
        needsTrailingPass =
            needsTrailingPass ||
            (latest != null && latest != outcome.completedState);
        final requestSequenceAfterStateRead = _resumeRequestSequence;
        if (requestSequenceAfterStateRead > requestSequenceBeforeStateRead) {
          // A resume that arrived while the final state read was suspended
          // must not be folded into a pass that has already failed or ended.
          needsTrailingPass = true;
        }
        resumeRequestedDuringPass =
            requestSequenceAfterStateRead > requestSequenceAtPassStart;
        _handledResumeRequestSequence = requestSequenceAfterStateRead;
        if (!outcome.succeeded) needsTrailingPass = true;
      }
      if (pass == _maximumPassesPerResumeDrain - 1 &&
          resumeRequestedDuringPass) {
        _resumeDrainQueued = true;
      }
      if (!needsTrailingPass) {
        // A capped drain reports incomplete while its queued follow-up is
        // pending; callers must not interpret this Future as final success.
        return _resumeDrainQueued ? false : lastSucceeded;
      }
      if (pass == _maximumPassesPerResumeDrain - 1) {
        return false;
      }
    }

    // Each drain is finite. A new explicit resume received during the final
    // pass is started as one separate, equally bounded drain after teardown.
    return false;
  }

  Future<_ResumePassOutcome> _run({required bool isAndroid}) async {
    await _timeZoneBaselineInFlight;
    final previousTimeZone = _lastTimeZoneKey;
    final timeZoneBefore = await _readTimeZoneKey();
    final locationRevisionBefore = locationRevision();
    if (!await _isFixedSafely()) {
      try {
        await checkAutomaticLocation();
      } catch (_) {
        // A saved location may still support timezone refresh/reconciliation.
      }
    }

    final revisionAfterCheck = locationRevision();
    var locationChanged =
        revisionAfterCheck != locationRevisionBefore ||
        _pendingLocationRevision != null;
    final timeZoneAfterCheck = await _readTimeZoneKey();
    final transitionTarget = timeZoneAfterCheck ?? timeZoneBefore;
    final timeZoneChanged =
        _pendingTimeZoneKey != null ||
        (previousTimeZone != null &&
            transitionTarget != null &&
            previousTimeZone != transitionTarget) ||
        (timeZoneBefore != null &&
            timeZoneAfterCheck != null &&
            timeZoneBefore != timeZoneAfterCheck);

    var timeZoneRefreshSucceeded = true;
    var transitionStillCurrent = true;
    if (timeZoneChanged && transitionTarget != null) {
      _pendingTimeZoneKey = transitionTarget;
      try {
        timeZoneRefreshSucceeded = await refreshPrayerTimesForTimeZone();
      } catch (_) {
        timeZoneRefreshSucceeded = false;
      }
      final zoneBeforeReconciliation = await _readTimeZoneKey();
      transitionStillCurrent = zoneBeforeReconciliation == transitionTarget;
      if (!transitionStillCurrent) {
        _pendingTimeZoneKey = zoneBeforeReconciliation ?? transitionTarget;
      }
    }

    final revisionForReconciliation = locationRevision();
    locationChanged =
        locationChanged || revisionForReconciliation != locationRevisionBefore;
    final mustReconcile =
        locationChanged ||
        isAndroid ||
        (timeZoneChanged && transitionStillCurrent) ||
        (hasPendingPrayerReconciliation?.call() ?? false);
    var reconciliationSucceeded = true;
    if (mustReconcile) {
      try {
        final key = isAndroid && !locationChanged && !timeZoneChanged
            ? 'resume:${++_resumeSequence}'
            : await locationReconciliationKey(revisionForReconciliation);
        reconciliationSucceeded = await reconcilePrayerNotifications(key);
      } catch (_) {
        reconciliationSucceeded = false;
      }
    }

    final finalTimeZone = await _readTimeZoneKey();
    final finalLocationRevision = locationRevision();
    final locationStayedCurrent =
        finalLocationRevision == revisionForReconciliation;
    final transitionStayedCurrent =
        !timeZoneChanged || finalTimeZone == transitionTarget;

    final newerTimeZoneObserved =
        transitionTarget != null && finalTimeZone != null
        ? finalTimeZone != transitionTarget
        : false;
    final newerLocationObserved = finalLocationRevision != revisionAfterCheck;
    if (newerLocationObserved) {
      markLocationReconciliationPending(finalLocationRevision);
    } else if (locationChanged &&
        reconciliationSucceeded &&
        _pendingLocationRevision != null &&
        _pendingLocationRevision! <= revisionForReconciliation) {
      _pendingLocationRevision = null;
    }

    if (timeZoneChanged) {
      if (timeZoneRefreshSucceeded &&
          reconciliationSucceeded &&
          transitionStillCurrent &&
          transitionStayedCurrent &&
          locationStayedCurrent &&
          transitionTarget != null) {
        _lastTimeZoneKey = transitionTarget;
        _pendingTimeZoneKey = null;
      } else {
        _pendingTimeZoneKey = finalTimeZone ?? transitionTarget;
      }
    } else if (previousTimeZone == null &&
        finalTimeZone != null &&
        reconciliationSucceeded &&
        locationStayedCurrent) {
      _lastTimeZoneKey = finalTimeZone;
    }

    return _ResumePassOutcome(
      succeeded:
          timeZoneRefreshSucceeded &&
          reconciliationSucceeded &&
          transitionStillCurrent &&
          transitionStayedCurrent &&
          locationStayedCurrent,
      newerStateObserved: newerTimeZoneObserved || newerLocationObserved,
      completedState: _ResumeStateSignature(
        timeZoneKey: finalTimeZone,
        locationRevision: finalLocationRevision,
      ),
    );
  }

  Future<bool> _isFixedSafely() async {
    try {
      return await isFixedLocation();
    } catch (_) {
      return true;
    }
  }

  Future<String?> _readTimeZoneKey() async {
    final read = currentTimeZoneKey;
    if (read == null) return null;
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  Future<_ResumeStateSignature?> _readStateSignature() async {
    final timeZone = await _readTimeZoneKey();
    if (timeZone == null) return null;
    return _ResumeStateSignature(
      timeZoneKey: timeZone,
      locationRevision: locationRevision(),
    );
  }
}

class _ResumePassOutcome {
  const _ResumePassOutcome({
    required this.succeeded,
    required this.newerStateObserved,
    required this.completedState,
  });

  final bool succeeded;
  final bool newerStateObserved;
  final _ResumeStateSignature completedState;
}

class _ResumeStateSignature {
  const _ResumeStateSignature({
    required this.timeZoneKey,
    required this.locationRevision,
  });

  final String? timeZoneKey;
  final int locationRevision;

  @override
  bool operator ==(Object other) =>
      other is _ResumeStateSignature &&
      other.timeZoneKey == timeZoneKey &&
      other.locationRevision == locationRevision;

  @override
  int get hashCode => Object.hash(timeZoneKey, locationRevision);
}
