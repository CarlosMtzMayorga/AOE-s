/// Deterministic 32-bit PRNG (Mulberry32) so all clients generate identical maps
/// and execute identical combat/AI decisions for a given match seed.
library;

class DeterministicRng {
  int _state;

  DeterministicRng(int seed) : _state = seed & 0xFFFFFFFF;

  int nextUint32() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _state;
    t = _imul(t ^ (t >>> 15), t | 1);
    t ^= (t + _imul(t ^ (t >>> 7), t | 61)) & 0xFFFFFFFF;
    return (t ^ (t >>> 14)) & 0xFFFFFFFF;
  }

  double nextDouble() => nextUint32() / 4294967296.0;

  int nextInt(int maxExclusive) {
    if (maxExclusive <= 1) return 0;
    return nextUint32() % maxExclusive;
  }

  double range(double min, double max) => min + nextDouble() * (max - min);

  static int _imul(int a, int b) {
    final aHi = (a >>> 16) & 0xFFFF;
    final aLo = a & 0xFFFF;
    final bHi = (b >>> 16) & 0xFFFF;
    final bLo = b & 0xFFFF;
    return ((aLo * bLo) + (((aHi * bLo + aLo * bHi) << 16) & 0xFFFFFFFF)) &
        0xFFFFFFFF;
  }
}
