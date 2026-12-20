// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'contact_page_model.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ContactPageModel {

 List<ContactModel> get users; int get total; int get skip; int get limit;
/// Create a copy of ContactPageModel
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ContactPageModelCopyWith<ContactPageModel> get copyWith => _$ContactPageModelCopyWithImpl<ContactPageModel>(this as ContactPageModel, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ContactPageModel&&const DeepCollectionEquality().equals(other.users, users)&&(identical(other.total, total) || other.total == total)&&(identical(other.skip, skip) || other.skip == skip)&&(identical(other.limit, limit) || other.limit == limit));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(users),total,skip,limit);

@override
String toString() {
  return 'ContactPageModel(users: $users, total: $total, skip: $skip, limit: $limit)';
}


}

/// @nodoc
abstract mixin class $ContactPageModelCopyWith<$Res>  {
  factory $ContactPageModelCopyWith(ContactPageModel value, $Res Function(ContactPageModel) _then) = _$ContactPageModelCopyWithImpl;
@useResult
$Res call({
 List<ContactModel> users, int total, int skip, int limit
});




}
/// @nodoc
class _$ContactPageModelCopyWithImpl<$Res>
    implements $ContactPageModelCopyWith<$Res> {
  _$ContactPageModelCopyWithImpl(this._self, this._then);

  final ContactPageModel _self;
  final $Res Function(ContactPageModel) _then;

/// Create a copy of ContactPageModel
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? users = null,Object? total = null,Object? skip = null,Object? limit = null,}) {
  return _then(ContactPageModel(
users: null == users ? _self.users : users // ignore: cast_nullable_to_non_nullable
as List<ContactModel>,total: null == total ? _self.total : total // ignore: cast_nullable_to_non_nullable
as int,skip: null == skip ? _self.skip : skip // ignore: cast_nullable_to_non_nullable
as int,limit: null == limit ? _self.limit : limit // ignore: cast_nullable_to_non_nullable
as int,
  ));
}

}


/// Adds pattern-matching-related methods to [ContactPageModel].
extension ContactPageModelPatterns on ContactPageModel {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ContactPageModel value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ContactPageModel() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ContactPageModel value)  $default,){
final _that = this;
switch (_that) {
case _ContactPageModel():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ContactPageModel value)?  $default,){
final _that = this;
switch (_that) {
case _ContactPageModel() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<ContactModel> users,  int total,  int skip,  int limit)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ContactPageModel() when $default != null:
return $default(_that.users,_that.total,_that.skip,_that.limit);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<ContactModel> users,  int total,  int skip,  int limit)  $default,) {final _that = this;
switch (_that) {
case _ContactPageModel():
return $default(_that.users,_that.total,_that.skip,_that.limit);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<ContactModel> users,  int total,  int skip,  int limit)?  $default,) {final _that = this;
switch (_that) {
case _ContactPageModel() when $default != null:
return $default(_that.users,_that.total,_that.skip,_that.limit);case _:
  return null;

}
}

}

/// @nodoc


class _ContactPageModel implements ContactPageModel {
  const _ContactPageModel({required  List<ContactModel> users, required this.total, required this.skip, required this.limit}): _users = users;
  

 final  List<ContactModel> _users;
@override List<ContactModel> get users {
  if (_users is EqualUnmodifiableListView) return _users;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_users);
}

@override final  int total;
@override final  int skip;
@override final  int limit;

/// Create a copy of ContactPageModel
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ContactPageModelCopyWith<_ContactPageModel> get copyWith => __$ContactPageModelCopyWithImpl<_ContactPageModel>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is _ContactPageModel&&const DeepCollectionEquality().equals(other._users, _users)&&(identical(other.total, total) || other.total == total)&&(identical(other.skip, skip) || other.skip == skip)&&(identical(other.limit, limit) || other.limit == limit));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(_users),total,skip,limit);

@override
String toString() {
  return 'ContactPageModel(users: $users, total: $total, skip: $skip, limit: $limit)';
}


}

/// @nodoc
abstract mixin class _$ContactPageModelCopyWith<$Res> implements $ContactPageModelCopyWith<$Res> {
  factory _$ContactPageModelCopyWith(_ContactPageModel value, $Res Function(_ContactPageModel) _then) = __$ContactPageModelCopyWithImpl;
@override @useResult
$Res call({
 List<ContactModel> users, int total, int skip, int limit
});




}
/// @nodoc
class __$ContactPageModelCopyWithImpl<$Res>
    implements _$ContactPageModelCopyWith<$Res> {
  __$ContactPageModelCopyWithImpl(this._self, this._then);

  final _ContactPageModel _self;
  final $Res Function(_ContactPageModel) _then;

/// Create a copy of ContactPageModel
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? users = null,Object? total = null,Object? skip = null,Object? limit = null,}) {
  return _then(_ContactPageModel(
users: null == users ? _self._users : users // ignore: cast_nullable_to_non_nullable
as List<ContactModel>,total: null == total ? _self.total : total // ignore: cast_nullable_to_non_nullable
as int,skip: null == skip ? _self.skip : skip // ignore: cast_nullable_to_non_nullable
as int,limit: null == limit ? _self.limit : limit // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

// dart format on
