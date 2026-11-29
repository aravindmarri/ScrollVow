/// A source of the current local time, injected so tests can control it.
///
/// This clock is only ever used for presentation (what to show, which day a
/// statistic belongs to). Enforcement decisions - whether a shield is up,
/// whether a cooldown has elapsed - are made natively against a monotonic
/// clock and are never derived from this.
abstract interface class Clock {
  DateTime now();
}

class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now();
}

/// A clock that only moves when told to.
class ManualClock implements Clock {
  ManualClock(this._now);

  DateTime _now;

  @override
  DateTime now() => _now;

  void set(DateTime value) => _now = value;

  void advance(Duration duration) => _now = _now.add(duration);
}
