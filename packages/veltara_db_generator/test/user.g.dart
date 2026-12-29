part of 'user.dart';

final adapterUser = Adapter<User>(
  'User',
  (v) => v.id,
  (v) => v.toJson(),
  User.fromJson,
);

extension UserFilters on Query<User> {
  Query<User> whereAge(Object? value) => where('age', '=', value);
  Query<User> whereId(Object? value) => where('id', '=', value);
}
