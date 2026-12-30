part of 'user.dart';

final adapterUser = createUserAdapter();
Adapter<User> createUserAdapter({
  Map<String, FieldRule> rules = const {},
  Set<String> ignored = const {},
  Set<String> encrypted = const {},
  Map<String, Set<String>> visibleTo = const {},
  void Function(User)? validate,
}) => Adapter<User>(
  'User',
  (v) => v.id,
  (v) => v.toJson(),
  User.fromJson,
  rules: rules,
  ignored: ignored,
  encrypted: encrypted,
  visibleTo: visibleTo,
  validate: validate,
);

extension UserFilters on Query<User> {
  Query<User> whereAge(int value) => where('age', '=', value);
  Query<User> whereId(String value) => where('id', '=', value);
}

extension UserWatches on Collection<User> {
  Stream<int?> watchAge(String id) => watch(id).map((v) => v?.age).distinct();
  Stream<String?> watchId(String id) => watch(id).map((v) => v?.id).distinct();
}
