/// Reading version names and telling which of two is newer.
library;

/// A version such as "0.1.0-test.59": three numbers, for a test version its
/// kind and number, and the build number where it is known.
final class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion(
    this.major,
    this.minor,
    this.patch, {
    this.stage,
    this.stageNumber = 0,
    this.build,
  });

  final int major;
  final int minor;
  final int patch;

  /// "test", "beta", "rc" and so on, in lower case. Null for a full release.
  final String? stage;
  final int stageNumber;

  /// The number every build has, which only goes up.
  final int? build;

  /// Kinds of test version, the roughest first.
  static const _stages = ['dev', 'test', 'alpha', 'beta', 'rc'];

  static final _pattern = RegExp(
    r'^[vV]?(\d{1,6})\.(\d{1,6})(?:\.(\d{1,6}))?'
    r'(?:-([A-Za-z]+)(?:\.?(\d{1,9}))?)?(?:\+(\d{1,9}))?$',
  );

  /// Reads "v0.1.0-test.59" or "1.2.0+80". [build] is used when the name
  /// has none. Null for anything else.
  static ReleaseVersion? parse(String text, {int? build}) {
    final m = _pattern.firstMatch(text.trim());
    if (m == null) return null;
    return ReleaseVersion(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3] ?? '0'),
      stage: m[4]?.toLowerCase(),
      stageNumber: int.parse(m[5] ?? '0'),
      build: m[6] == null ? build : int.parse(m[6]!),
    );
  }

  /// The three numbers at the start of a radio's firmware name, which can
  /// have anything after them, such as "v1.18.0-8f2a1c3".
  static ReleaseVersion? parseFirmware(String? text) {
    final m = RegExp(
      r'^\s*[vV]?(\d{1,6})\.(\d{1,6})(?:\.(\d{1,6}))?',
    ).firstMatch(text ?? '');
    if (m == null) return null;
    return ReleaseVersion(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3] ?? '0'),
    );
  }

  static int _rank(String? stage) => switch (stage) {
    null => _stages.length + 1,
    // One this app doesn't know goes below the ones it does.
    final s => _stages.indexOf(s),
  };

  @override
  int compareTo(ReleaseVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    // Two builds of the same version: the build number settles it.
    if ((build, other.build) case (final a?, final b?) when a != b) {
      return a.compareTo(b);
    }
    // A build made by hand is called just "0.1.0", with its number beside
    // it. Test versions are numbered by their build, so the two compare.
    if (stage == null && other.stage != null && build != null) {
      return build!.compareTo(other.stageNumber);
    }
    if (other.stage == null && stage != null && other.build != null) {
      return stageNumber.compareTo(other.build!);
    }
    final kind = _rank(stage).compareTo(_rank(other.stage));
    return kind != 0 ? kind : stageNumber.compareTo(other.stageNumber);
  }

  bool operator >(ReleaseVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.stage == stage &&
      other.stageNumber == stageNumber &&
      other.build == build;

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, stage, stageNumber, build);

  @override
  String toString() => [
    '$major.$minor.$patch',
    if (stage != null) '-$stage.$stageNumber',
    if (build != null) '+$build',
  ].join();
}
