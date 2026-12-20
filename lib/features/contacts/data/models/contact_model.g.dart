// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'contact_model.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_ContactModel _$ContactModelFromJson(Map<String, dynamic> json) =>
    _ContactModel(
      id: _contactIdFromJson(json['id']),
      firstName: json['firstName'] == null
          ? ''
          : _stringFromJson(json['firstName']),
      lastName: json['lastName'] == null
          ? ''
          : _stringFromJson(json['lastName']),
      email: json['email'] == null ? '' : _stringFromJson(json['email']),
      phone: json['phone'] == null ? '' : _stringFromJson(json['phone']),
      image: json['image'] == null ? '' : _stringFromJson(json['image']),
    );

Map<String, dynamic> _$ContactModelToJson(_ContactModel instance) =>
    <String, dynamic>{
      'id': instance.id,
      'firstName': instance.firstName,
      'lastName': instance.lastName,
      'email': instance.email,
      'phone': instance.phone,
      'image': instance.image,
    };
