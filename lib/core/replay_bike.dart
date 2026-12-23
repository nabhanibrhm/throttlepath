/// The motorcycles a replay can be ridden on.
enum ReplayBike {
  roadster('Roadster'),
  sport('Sport'),
  scooter('Scooter');

  const ReplayBike(this.label);

  final String label;

  /// 72 pictures of the bike, one for every 5 degrees.
  String get sheet => 'assets/bikes/$name.webp';

  /// One small picture, for choosing by.
  String get thumbnail => 'assets/bikes/${name}_thumb.webp';

  static ReplayBike fromTag(String? tag) =>
      values.asNameMap()[tag] ?? ReplayBike.roadster;
}
