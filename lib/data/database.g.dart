// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $RadiosTable extends Radios with TableInfo<$RadiosTable, Radio> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RadiosTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _publicKeyMeta = const VerificationMeta(
    'publicKey',
  );
  @override
  late final GeneratedColumn<String> publicKey = GeneratedColumn<String>(
    'public_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastConnectedAtMeta = const VerificationMeta(
    'lastConnectedAt',
  );
  @override
  late final GeneratedColumn<int> lastConnectedAt = GeneratedColumn<int>(
    'last_connected_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contactsSinceMeta = const VerificationMeta(
    'contactsSince',
  );
  @override
  late final GeneratedColumn<int> contactsSince = GeneratedColumn<int>(
    'contacts_since',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    publicKey,
    name,
    lastConnectedAt,
    contactsSince,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'radios';
  @override
  VerificationContext validateIntegrity(
    Insertable<Radio> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('public_key')) {
      context.handle(
        _publicKeyMeta,
        publicKey.isAcceptableOrUnknown(data['public_key']!, _publicKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_publicKeyMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('last_connected_at')) {
      context.handle(
        _lastConnectedAtMeta,
        lastConnectedAt.isAcceptableOrUnknown(
          data['last_connected_at']!,
          _lastConnectedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastConnectedAtMeta);
    }
    if (data.containsKey('contacts_since')) {
      context.handle(
        _contactsSinceMeta,
        contactsSince.isAcceptableOrUnknown(
          data['contacts_since']!,
          _contactsSinceMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {publicKey};
  @override
  Radio map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Radio(
      publicKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}public_key'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      lastConnectedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_connected_at'],
      )!,
      contactsSince: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}contacts_since'],
      )!,
    );
  }

  @override
  $RadiosTable createAlias(String alias) {
    return $RadiosTable(attachedDatabase, alias);
  }
}

class Radio extends DataClass implements Insertable<Radio> {
  /// The radio's public key, hex.
  final String publicKey;
  final String name;
  final int lastConnectedAt;

  /// Newest contact `lastModified` seen, so the next sync only fetches
  /// changes. Zero means fetch everything.
  final int contactsSince;
  const Radio({
    required this.publicKey,
    required this.name,
    required this.lastConnectedAt,
    required this.contactsSince,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['public_key'] = Variable<String>(publicKey);
    map['name'] = Variable<String>(name);
    map['last_connected_at'] = Variable<int>(lastConnectedAt);
    map['contacts_since'] = Variable<int>(contactsSince);
    return map;
  }

  RadiosCompanion toCompanion(bool nullToAbsent) {
    return RadiosCompanion(
      publicKey: Value(publicKey),
      name: Value(name),
      lastConnectedAt: Value(lastConnectedAt),
      contactsSince: Value(contactsSince),
    );
  }

  factory Radio.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Radio(
      publicKey: serializer.fromJson<String>(json['publicKey']),
      name: serializer.fromJson<String>(json['name']),
      lastConnectedAt: serializer.fromJson<int>(json['lastConnectedAt']),
      contactsSince: serializer.fromJson<int>(json['contactsSince']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'publicKey': serializer.toJson<String>(publicKey),
      'name': serializer.toJson<String>(name),
      'lastConnectedAt': serializer.toJson<int>(lastConnectedAt),
      'contactsSince': serializer.toJson<int>(contactsSince),
    };
  }

  Radio copyWith({
    String? publicKey,
    String? name,
    int? lastConnectedAt,
    int? contactsSince,
  }) => Radio(
    publicKey: publicKey ?? this.publicKey,
    name: name ?? this.name,
    lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
    contactsSince: contactsSince ?? this.contactsSince,
  );
  Radio copyWithCompanion(RadiosCompanion data) {
    return Radio(
      publicKey: data.publicKey.present ? data.publicKey.value : this.publicKey,
      name: data.name.present ? data.name.value : this.name,
      lastConnectedAt: data.lastConnectedAt.present
          ? data.lastConnectedAt.value
          : this.lastConnectedAt,
      contactsSince: data.contactsSince.present
          ? data.contactsSince.value
          : this.contactsSince,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Radio(')
          ..write('publicKey: $publicKey, ')
          ..write('name: $name, ')
          ..write('lastConnectedAt: $lastConnectedAt, ')
          ..write('contactsSince: $contactsSince')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(publicKey, name, lastConnectedAt, contactsSince);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Radio &&
          other.publicKey == this.publicKey &&
          other.name == this.name &&
          other.lastConnectedAt == this.lastConnectedAt &&
          other.contactsSince == this.contactsSince);
}

class RadiosCompanion extends UpdateCompanion<Radio> {
  final Value<String> publicKey;
  final Value<String> name;
  final Value<int> lastConnectedAt;
  final Value<int> contactsSince;
  final Value<int> rowid;
  const RadiosCompanion({
    this.publicKey = const Value.absent(),
    this.name = const Value.absent(),
    this.lastConnectedAt = const Value.absent(),
    this.contactsSince = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RadiosCompanion.insert({
    required String publicKey,
    required String name,
    required int lastConnectedAt,
    this.contactsSince = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : publicKey = Value(publicKey),
       name = Value(name),
       lastConnectedAt = Value(lastConnectedAt);
  static Insertable<Radio> custom({
    Expression<String>? publicKey,
    Expression<String>? name,
    Expression<int>? lastConnectedAt,
    Expression<int>? contactsSince,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (publicKey != null) 'public_key': publicKey,
      if (name != null) 'name': name,
      if (lastConnectedAt != null) 'last_connected_at': lastConnectedAt,
      if (contactsSince != null) 'contacts_since': contactsSince,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RadiosCompanion copyWith({
    Value<String>? publicKey,
    Value<String>? name,
    Value<int>? lastConnectedAt,
    Value<int>? contactsSince,
    Value<int>? rowid,
  }) {
    return RadiosCompanion(
      publicKey: publicKey ?? this.publicKey,
      name: name ?? this.name,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
      contactsSince: contactsSince ?? this.contactsSince,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (publicKey.present) {
      map['public_key'] = Variable<String>(publicKey.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (lastConnectedAt.present) {
      map['last_connected_at'] = Variable<int>(lastConnectedAt.value);
    }
    if (contactsSince.present) {
      map['contacts_since'] = Variable<int>(contactsSince.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RadiosCompanion(')
          ..write('publicKey: $publicKey, ')
          ..write('name: $name, ')
          ..write('lastConnectedAt: $lastConnectedAt, ')
          ..write('contactsSince: $contactsSince, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ContactsTable extends Contacts with TableInfo<$ContactsTable, Contact> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ContactsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES radios (public_key)',
    ),
  );
  static const VerificationMeta _publicKeyMeta = const VerificationMeta(
    'publicKey',
  );
  @override
  late final GeneratedColumn<String> publicKey = GeneratedColumn<String>(
    'public_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<int> type = GeneratedColumn<int>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _flagsMeta = const VerificationMeta('flags');
  @override
  late final GeneratedColumn<int> flags = GeneratedColumn<int>(
    'flags',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _outPathLengthMeta = const VerificationMeta(
    'outPathLength',
  );
  @override
  late final GeneratedColumn<int> outPathLength = GeneratedColumn<int>(
    'out_path_length',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _outPathMeta = const VerificationMeta(
    'outPath',
  );
  @override
  late final GeneratedColumn<Uint8List> outPath = GeneratedColumn<Uint8List>(
    'out_path',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastAdvertMeta = const VerificationMeta(
    'lastAdvert',
  );
  @override
  late final GeneratedColumn<int> lastAdvert = GeneratedColumn<int>(
    'last_advert',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _latitudeMeta = const VerificationMeta(
    'latitude',
  );
  @override
  late final GeneratedColumn<double> latitude = GeneratedColumn<double>(
    'latitude',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _longitudeMeta = const VerificationMeta(
    'longitude',
  );
  @override
  late final GeneratedColumn<double> longitude = GeneratedColumn<double>(
    'longitude',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastModifiedMeta = const VerificationMeta(
    'lastModified',
  );
  @override
  late final GeneratedColumn<int> lastModified = GeneratedColumn<int>(
    'last_modified',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    radioKey,
    publicKey,
    name,
    type,
    flags,
    outPathLength,
    outPath,
    lastAdvert,
    latitude,
    longitude,
    lastModified,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'contacts';
  @override
  VerificationContext validateIntegrity(
    Insertable<Contact> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('public_key')) {
      context.handle(
        _publicKeyMeta,
        publicKey.isAcceptableOrUnknown(data['public_key']!, _publicKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_publicKeyMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('flags')) {
      context.handle(
        _flagsMeta,
        flags.isAcceptableOrUnknown(data['flags']!, _flagsMeta),
      );
    } else if (isInserting) {
      context.missing(_flagsMeta);
    }
    if (data.containsKey('out_path_length')) {
      context.handle(
        _outPathLengthMeta,
        outPathLength.isAcceptableOrUnknown(
          data['out_path_length']!,
          _outPathLengthMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_outPathLengthMeta);
    }
    if (data.containsKey('out_path')) {
      context.handle(
        _outPathMeta,
        outPath.isAcceptableOrUnknown(data['out_path']!, _outPathMeta),
      );
    } else if (isInserting) {
      context.missing(_outPathMeta);
    }
    if (data.containsKey('last_advert')) {
      context.handle(
        _lastAdvertMeta,
        lastAdvert.isAcceptableOrUnknown(data['last_advert']!, _lastAdvertMeta),
      );
    } else if (isInserting) {
      context.missing(_lastAdvertMeta);
    }
    if (data.containsKey('latitude')) {
      context.handle(
        _latitudeMeta,
        latitude.isAcceptableOrUnknown(data['latitude']!, _latitudeMeta),
      );
    }
    if (data.containsKey('longitude')) {
      context.handle(
        _longitudeMeta,
        longitude.isAcceptableOrUnknown(data['longitude']!, _longitudeMeta),
      );
    }
    if (data.containsKey('last_modified')) {
      context.handle(
        _lastModifiedMeta,
        lastModified.isAcceptableOrUnknown(
          data['last_modified']!,
          _lastModifiedMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastModifiedMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {radioKey, publicKey};
  @override
  Contact map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Contact(
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      publicKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}public_key'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}type'],
      )!,
      flags: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}flags'],
      )!,
      outPathLength: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}out_path_length'],
      )!,
      outPath: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}out_path'],
      )!,
      lastAdvert: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_advert'],
      )!,
      latitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}latitude'],
      ),
      longitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}longitude'],
      ),
      lastModified: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_modified'],
      )!,
    );
  }

  @override
  $ContactsTable createAlias(String alias) {
    return $ContactsTable(attachedDatabase, alias);
  }
}

class Contact extends DataClass implements Insertable<Contact> {
  final String radioKey;
  final String publicKey;
  final String name;

  /// `NodeType.value`: chat, repeater, room or sensor.
  final int type;
  final int flags;

  /// Encoded route length, 0xFF for none.
  final int outPathLength;
  final Uint8List outPath;
  final int lastAdvert;
  final double? latitude;
  final double? longitude;
  final int lastModified;
  const Contact({
    required this.radioKey,
    required this.publicKey,
    required this.name,
    required this.type,
    required this.flags,
    required this.outPathLength,
    required this.outPath,
    required this.lastAdvert,
    this.latitude,
    this.longitude,
    required this.lastModified,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['radio_key'] = Variable<String>(radioKey);
    map['public_key'] = Variable<String>(publicKey);
    map['name'] = Variable<String>(name);
    map['type'] = Variable<int>(type);
    map['flags'] = Variable<int>(flags);
    map['out_path_length'] = Variable<int>(outPathLength);
    map['out_path'] = Variable<Uint8List>(outPath);
    map['last_advert'] = Variable<int>(lastAdvert);
    if (!nullToAbsent || latitude != null) {
      map['latitude'] = Variable<double>(latitude);
    }
    if (!nullToAbsent || longitude != null) {
      map['longitude'] = Variable<double>(longitude);
    }
    map['last_modified'] = Variable<int>(lastModified);
    return map;
  }

  ContactsCompanion toCompanion(bool nullToAbsent) {
    return ContactsCompanion(
      radioKey: Value(radioKey),
      publicKey: Value(publicKey),
      name: Value(name),
      type: Value(type),
      flags: Value(flags),
      outPathLength: Value(outPathLength),
      outPath: Value(outPath),
      lastAdvert: Value(lastAdvert),
      latitude: latitude == null && nullToAbsent
          ? const Value.absent()
          : Value(latitude),
      longitude: longitude == null && nullToAbsent
          ? const Value.absent()
          : Value(longitude),
      lastModified: Value(lastModified),
    );
  }

  factory Contact.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Contact(
      radioKey: serializer.fromJson<String>(json['radioKey']),
      publicKey: serializer.fromJson<String>(json['publicKey']),
      name: serializer.fromJson<String>(json['name']),
      type: serializer.fromJson<int>(json['type']),
      flags: serializer.fromJson<int>(json['flags']),
      outPathLength: serializer.fromJson<int>(json['outPathLength']),
      outPath: serializer.fromJson<Uint8List>(json['outPath']),
      lastAdvert: serializer.fromJson<int>(json['lastAdvert']),
      latitude: serializer.fromJson<double?>(json['latitude']),
      longitude: serializer.fromJson<double?>(json['longitude']),
      lastModified: serializer.fromJson<int>(json['lastModified']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'radioKey': serializer.toJson<String>(radioKey),
      'publicKey': serializer.toJson<String>(publicKey),
      'name': serializer.toJson<String>(name),
      'type': serializer.toJson<int>(type),
      'flags': serializer.toJson<int>(flags),
      'outPathLength': serializer.toJson<int>(outPathLength),
      'outPath': serializer.toJson<Uint8List>(outPath),
      'lastAdvert': serializer.toJson<int>(lastAdvert),
      'latitude': serializer.toJson<double?>(latitude),
      'longitude': serializer.toJson<double?>(longitude),
      'lastModified': serializer.toJson<int>(lastModified),
    };
  }

  Contact copyWith({
    String? radioKey,
    String? publicKey,
    String? name,
    int? type,
    int? flags,
    int? outPathLength,
    Uint8List? outPath,
    int? lastAdvert,
    Value<double?> latitude = const Value.absent(),
    Value<double?> longitude = const Value.absent(),
    int? lastModified,
  }) => Contact(
    radioKey: radioKey ?? this.radioKey,
    publicKey: publicKey ?? this.publicKey,
    name: name ?? this.name,
    type: type ?? this.type,
    flags: flags ?? this.flags,
    outPathLength: outPathLength ?? this.outPathLength,
    outPath: outPath ?? this.outPath,
    lastAdvert: lastAdvert ?? this.lastAdvert,
    latitude: latitude.present ? latitude.value : this.latitude,
    longitude: longitude.present ? longitude.value : this.longitude,
    lastModified: lastModified ?? this.lastModified,
  );
  Contact copyWithCompanion(ContactsCompanion data) {
    return Contact(
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      publicKey: data.publicKey.present ? data.publicKey.value : this.publicKey,
      name: data.name.present ? data.name.value : this.name,
      type: data.type.present ? data.type.value : this.type,
      flags: data.flags.present ? data.flags.value : this.flags,
      outPathLength: data.outPathLength.present
          ? data.outPathLength.value
          : this.outPathLength,
      outPath: data.outPath.present ? data.outPath.value : this.outPath,
      lastAdvert: data.lastAdvert.present
          ? data.lastAdvert.value
          : this.lastAdvert,
      latitude: data.latitude.present ? data.latitude.value : this.latitude,
      longitude: data.longitude.present ? data.longitude.value : this.longitude,
      lastModified: data.lastModified.present
          ? data.lastModified.value
          : this.lastModified,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Contact(')
          ..write('radioKey: $radioKey, ')
          ..write('publicKey: $publicKey, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('flags: $flags, ')
          ..write('outPathLength: $outPathLength, ')
          ..write('outPath: $outPath, ')
          ..write('lastAdvert: $lastAdvert, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('lastModified: $lastModified')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    radioKey,
    publicKey,
    name,
    type,
    flags,
    outPathLength,
    $driftBlobEquality.hash(outPath),
    lastAdvert,
    latitude,
    longitude,
    lastModified,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Contact &&
          other.radioKey == this.radioKey &&
          other.publicKey == this.publicKey &&
          other.name == this.name &&
          other.type == this.type &&
          other.flags == this.flags &&
          other.outPathLength == this.outPathLength &&
          $driftBlobEquality.equals(other.outPath, this.outPath) &&
          other.lastAdvert == this.lastAdvert &&
          other.latitude == this.latitude &&
          other.longitude == this.longitude &&
          other.lastModified == this.lastModified);
}

class ContactsCompanion extends UpdateCompanion<Contact> {
  final Value<String> radioKey;
  final Value<String> publicKey;
  final Value<String> name;
  final Value<int> type;
  final Value<int> flags;
  final Value<int> outPathLength;
  final Value<Uint8List> outPath;
  final Value<int> lastAdvert;
  final Value<double?> latitude;
  final Value<double?> longitude;
  final Value<int> lastModified;
  final Value<int> rowid;
  const ContactsCompanion({
    this.radioKey = const Value.absent(),
    this.publicKey = const Value.absent(),
    this.name = const Value.absent(),
    this.type = const Value.absent(),
    this.flags = const Value.absent(),
    this.outPathLength = const Value.absent(),
    this.outPath = const Value.absent(),
    this.lastAdvert = const Value.absent(),
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
    this.lastModified = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ContactsCompanion.insert({
    required String radioKey,
    required String publicKey,
    required String name,
    required int type,
    required int flags,
    required int outPathLength,
    required Uint8List outPath,
    required int lastAdvert,
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
    required int lastModified,
    this.rowid = const Value.absent(),
  }) : radioKey = Value(radioKey),
       publicKey = Value(publicKey),
       name = Value(name),
       type = Value(type),
       flags = Value(flags),
       outPathLength = Value(outPathLength),
       outPath = Value(outPath),
       lastAdvert = Value(lastAdvert),
       lastModified = Value(lastModified);
  static Insertable<Contact> custom({
    Expression<String>? radioKey,
    Expression<String>? publicKey,
    Expression<String>? name,
    Expression<int>? type,
    Expression<int>? flags,
    Expression<int>? outPathLength,
    Expression<Uint8List>? outPath,
    Expression<int>? lastAdvert,
    Expression<double>? latitude,
    Expression<double>? longitude,
    Expression<int>? lastModified,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (radioKey != null) 'radio_key': radioKey,
      if (publicKey != null) 'public_key': publicKey,
      if (name != null) 'name': name,
      if (type != null) 'type': type,
      if (flags != null) 'flags': flags,
      if (outPathLength != null) 'out_path_length': outPathLength,
      if (outPath != null) 'out_path': outPath,
      if (lastAdvert != null) 'last_advert': lastAdvert,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (lastModified != null) 'last_modified': lastModified,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ContactsCompanion copyWith({
    Value<String>? radioKey,
    Value<String>? publicKey,
    Value<String>? name,
    Value<int>? type,
    Value<int>? flags,
    Value<int>? outPathLength,
    Value<Uint8List>? outPath,
    Value<int>? lastAdvert,
    Value<double?>? latitude,
    Value<double?>? longitude,
    Value<int>? lastModified,
    Value<int>? rowid,
  }) {
    return ContactsCompanion(
      radioKey: radioKey ?? this.radioKey,
      publicKey: publicKey ?? this.publicKey,
      name: name ?? this.name,
      type: type ?? this.type,
      flags: flags ?? this.flags,
      outPathLength: outPathLength ?? this.outPathLength,
      outPath: outPath ?? this.outPath,
      lastAdvert: lastAdvert ?? this.lastAdvert,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      lastModified: lastModified ?? this.lastModified,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (publicKey.present) {
      map['public_key'] = Variable<String>(publicKey.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (type.present) {
      map['type'] = Variable<int>(type.value);
    }
    if (flags.present) {
      map['flags'] = Variable<int>(flags.value);
    }
    if (outPathLength.present) {
      map['out_path_length'] = Variable<int>(outPathLength.value);
    }
    if (outPath.present) {
      map['out_path'] = Variable<Uint8List>(outPath.value);
    }
    if (lastAdvert.present) {
      map['last_advert'] = Variable<int>(lastAdvert.value);
    }
    if (latitude.present) {
      map['latitude'] = Variable<double>(latitude.value);
    }
    if (longitude.present) {
      map['longitude'] = Variable<double>(longitude.value);
    }
    if (lastModified.present) {
      map['last_modified'] = Variable<int>(lastModified.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ContactsCompanion(')
          ..write('radioKey: $radioKey, ')
          ..write('publicKey: $publicKey, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('flags: $flags, ')
          ..write('outPathLength: $outPathLength, ')
          ..write('outPath: $outPath, ')
          ..write('lastAdvert: $lastAdvert, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('lastModified: $lastModified, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ChannelsTable extends Channels with TableInfo<$ChannelsTable, Channel> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChannelsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES radios (public_key)',
    ),
  );
  static const VerificationMeta _slotMeta = const VerificationMeta('slot');
  @override
  late final GeneratedColumn<int> slot = GeneratedColumn<int>(
    'slot',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _secretMeta = const VerificationMeta('secret');
  @override
  late final GeneratedColumn<Uint8List> secret = GeneratedColumn<Uint8List>(
    'secret',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [radioKey, slot, name, secret];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'channels';
  @override
  VerificationContext validateIntegrity(
    Insertable<Channel> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('slot')) {
      context.handle(
        _slotMeta,
        slot.isAcceptableOrUnknown(data['slot']!, _slotMeta),
      );
    } else if (isInserting) {
      context.missing(_slotMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('secret')) {
      context.handle(
        _secretMeta,
        secret.isAcceptableOrUnknown(data['secret']!, _secretMeta),
      );
    } else if (isInserting) {
      context.missing(_secretMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {radioKey, slot};
  @override
  Channel map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Channel(
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      slot: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}slot'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      secret: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}secret'],
      )!,
    );
  }

  @override
  $ChannelsTable createAlias(String alias) {
    return $ChannelsTable(attachedDatabase, alias);
  }
}

class Channel extends DataClass implements Insertable<Channel> {
  final String radioKey;
  final int slot;
  final String name;
  final Uint8List secret;
  const Channel({
    required this.radioKey,
    required this.slot,
    required this.name,
    required this.secret,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['radio_key'] = Variable<String>(radioKey);
    map['slot'] = Variable<int>(slot);
    map['name'] = Variable<String>(name);
    map['secret'] = Variable<Uint8List>(secret);
    return map;
  }

  ChannelsCompanion toCompanion(bool nullToAbsent) {
    return ChannelsCompanion(
      radioKey: Value(radioKey),
      slot: Value(slot),
      name: Value(name),
      secret: Value(secret),
    );
  }

  factory Channel.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Channel(
      radioKey: serializer.fromJson<String>(json['radioKey']),
      slot: serializer.fromJson<int>(json['slot']),
      name: serializer.fromJson<String>(json['name']),
      secret: serializer.fromJson<Uint8List>(json['secret']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'radioKey': serializer.toJson<String>(radioKey),
      'slot': serializer.toJson<int>(slot),
      'name': serializer.toJson<String>(name),
      'secret': serializer.toJson<Uint8List>(secret),
    };
  }

  Channel copyWith({
    String? radioKey,
    int? slot,
    String? name,
    Uint8List? secret,
  }) => Channel(
    radioKey: radioKey ?? this.radioKey,
    slot: slot ?? this.slot,
    name: name ?? this.name,
    secret: secret ?? this.secret,
  );
  Channel copyWithCompanion(ChannelsCompanion data) {
    return Channel(
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      slot: data.slot.present ? data.slot.value : this.slot,
      name: data.name.present ? data.name.value : this.name,
      secret: data.secret.present ? data.secret.value : this.secret,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Channel(')
          ..write('radioKey: $radioKey, ')
          ..write('slot: $slot, ')
          ..write('name: $name, ')
          ..write('secret: $secret')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(radioKey, slot, name, $driftBlobEquality.hash(secret));
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Channel &&
          other.radioKey == this.radioKey &&
          other.slot == this.slot &&
          other.name == this.name &&
          $driftBlobEquality.equals(other.secret, this.secret));
}

class ChannelsCompanion extends UpdateCompanion<Channel> {
  final Value<String> radioKey;
  final Value<int> slot;
  final Value<String> name;
  final Value<Uint8List> secret;
  final Value<int> rowid;
  const ChannelsCompanion({
    this.radioKey = const Value.absent(),
    this.slot = const Value.absent(),
    this.name = const Value.absent(),
    this.secret = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ChannelsCompanion.insert({
    required String radioKey,
    required int slot,
    required String name,
    required Uint8List secret,
    this.rowid = const Value.absent(),
  }) : radioKey = Value(radioKey),
       slot = Value(slot),
       name = Value(name),
       secret = Value(secret);
  static Insertable<Channel> custom({
    Expression<String>? radioKey,
    Expression<int>? slot,
    Expression<String>? name,
    Expression<Uint8List>? secret,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (radioKey != null) 'radio_key': radioKey,
      if (slot != null) 'slot': slot,
      if (name != null) 'name': name,
      if (secret != null) 'secret': secret,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ChannelsCompanion copyWith({
    Value<String>? radioKey,
    Value<int>? slot,
    Value<String>? name,
    Value<Uint8List>? secret,
    Value<int>? rowid,
  }) {
    return ChannelsCompanion(
      radioKey: radioKey ?? this.radioKey,
      slot: slot ?? this.slot,
      name: name ?? this.name,
      secret: secret ?? this.secret,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (slot.present) {
      map['slot'] = Variable<int>(slot.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (secret.present) {
      map['secret'] = Variable<Uint8List>(secret.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChannelsCompanion(')
          ..write('radioKey: $radioKey, ')
          ..write('slot: $slot, ')
          ..write('name: $name, ')
          ..write('secret: $secret, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MessagesTable extends Messages with TableInfo<$MessagesTable, Message> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES radios (public_key)',
    ),
  );
  @override
  late final GeneratedColumnWithTypeConverter<MessageKind, int> kind =
      GeneratedColumn<int>(
        'kind',
        aliasedName,
        false,
        type: DriftSqlType.int,
        requiredDuringInsert: true,
      ).withConverter<MessageKind>($MessagesTable.$converterkind);
  static const VerificationMeta _threadMeta = const VerificationMeta('thread');
  @override
  late final GeneratedColumn<String> thread = GeneratedColumn<String>(
    'thread',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _outgoingMeta = const VerificationMeta(
    'outgoing',
  );
  @override
  late final GeneratedColumn<bool> outgoing = GeneratedColumn<bool>(
    'outgoing',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("outgoing" IN (0, 1))',
    ),
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _senderNameMeta = const VerificationMeta(
    'senderName',
  );
  @override
  late final GeneratedColumn<String> senderName = GeneratedColumn<String>(
    'sender_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sentAtMeta = const VerificationMeta('sentAt');
  @override
  late final GeneratedColumn<int> sentAt = GeneratedColumn<int>(
    'sent_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _storedAtMeta = const VerificationMeta(
    'storedAt',
  );
  @override
  late final GeneratedColumn<int> storedAt = GeneratedColumn<int>(
    'stored_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  late final GeneratedColumnWithTypeConverter<MessageStatus, int> status =
      GeneratedColumn<int>(
        'status',
        aliasedName,
        false,
        type: DriftSqlType.int,
        requiredDuringInsert: true,
      ).withConverter<MessageStatus>($MessagesTable.$converterstatus);
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _ackCodeMeta = const VerificationMeta(
    'ackCode',
  );
  @override
  late final GeneratedColumn<int> ackCode = GeneratedColumn<int>(
    'ack_code',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _floodedMeta = const VerificationMeta(
    'flooded',
  );
  @override
  late final GeneratedColumn<bool> flooded = GeneratedColumn<bool>(
    'flooded',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("flooded" IN (0, 1))',
    ),
  );
  static const VerificationMeta _pathLengthMeta = const VerificationMeta(
    'pathLength',
  );
  @override
  late final GeneratedColumn<int> pathLength = GeneratedColumn<int>(
    'path_length',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _snrMeta = const VerificationMeta('snr');
  @override
  late final GeneratedColumn<double> snr = GeneratedColumn<double>(
    'snr',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _textTypeMeta = const VerificationMeta(
    'textType',
  );
  @override
  late final GeneratedColumn<int> textType = GeneratedColumn<int>(
    'text_type',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _authorPrefixMeta = const VerificationMeta(
    'authorPrefix',
  );
  @override
  late final GeneratedColumn<String> authorPrefix = GeneratedColumn<String>(
    'author_prefix',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _regionMeta = const VerificationMeta('region');
  @override
  late final GeneratedColumn<String> region = GeneratedColumn<String>(
    'region',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _signerMeta = const VerificationMeta('signer');
  @override
  late final GeneratedColumn<String> signer = GeneratedColumn<String>(
    'signer',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _signatureValidMeta = const VerificationMeta(
    'signatureValid',
  );
  @override
  late final GeneratedColumn<bool> signatureValid = GeneratedColumn<bool>(
    'signature_valid',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("signature_valid" IN (0, 1))',
    ),
  );
  static const VerificationMeta _dedupeKeyMeta = const VerificationMeta(
    'dedupeKey',
  );
  @override
  late final GeneratedColumn<String> dedupeKey = GeneratedColumn<String>(
    'dedupe_key',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _hiddenByMeta = const VerificationMeta(
    'hiddenBy',
  );
  @override
  late final GeneratedColumn<String> hiddenBy = GeneratedColumn<String>(
    'hidden_by',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    radioKey,
    kind,
    thread,
    outgoing,
    body,
    senderName,
    sentAt,
    storedAt,
    status,
    attempts,
    ackCode,
    flooded,
    pathLength,
    snr,
    textType,
    authorPrefix,
    region,
    signer,
    signatureValid,
    dedupeKey,
    hiddenBy,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<Message> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('thread')) {
      context.handle(
        _threadMeta,
        thread.isAcceptableOrUnknown(data['thread']!, _threadMeta),
      );
    } else if (isInserting) {
      context.missing(_threadMeta);
    }
    if (data.containsKey('outgoing')) {
      context.handle(
        _outgoingMeta,
        outgoing.isAcceptableOrUnknown(data['outgoing']!, _outgoingMeta),
      );
    } else if (isInserting) {
      context.missing(_outgoingMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('sender_name')) {
      context.handle(
        _senderNameMeta,
        senderName.isAcceptableOrUnknown(data['sender_name']!, _senderNameMeta),
      );
    }
    if (data.containsKey('sent_at')) {
      context.handle(
        _sentAtMeta,
        sentAt.isAcceptableOrUnknown(data['sent_at']!, _sentAtMeta),
      );
    } else if (isInserting) {
      context.missing(_sentAtMeta);
    }
    if (data.containsKey('stored_at')) {
      context.handle(
        _storedAtMeta,
        storedAt.isAcceptableOrUnknown(data['stored_at']!, _storedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_storedAtMeta);
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('ack_code')) {
      context.handle(
        _ackCodeMeta,
        ackCode.isAcceptableOrUnknown(data['ack_code']!, _ackCodeMeta),
      );
    }
    if (data.containsKey('flooded')) {
      context.handle(
        _floodedMeta,
        flooded.isAcceptableOrUnknown(data['flooded']!, _floodedMeta),
      );
    }
    if (data.containsKey('path_length')) {
      context.handle(
        _pathLengthMeta,
        pathLength.isAcceptableOrUnknown(data['path_length']!, _pathLengthMeta),
      );
    }
    if (data.containsKey('snr')) {
      context.handle(
        _snrMeta,
        snr.isAcceptableOrUnknown(data['snr']!, _snrMeta),
      );
    }
    if (data.containsKey('text_type')) {
      context.handle(
        _textTypeMeta,
        textType.isAcceptableOrUnknown(data['text_type']!, _textTypeMeta),
      );
    }
    if (data.containsKey('author_prefix')) {
      context.handle(
        _authorPrefixMeta,
        authorPrefix.isAcceptableOrUnknown(
          data['author_prefix']!,
          _authorPrefixMeta,
        ),
      );
    }
    if (data.containsKey('region')) {
      context.handle(
        _regionMeta,
        region.isAcceptableOrUnknown(data['region']!, _regionMeta),
      );
    }
    if (data.containsKey('signer')) {
      context.handle(
        _signerMeta,
        signer.isAcceptableOrUnknown(data['signer']!, _signerMeta),
      );
    }
    if (data.containsKey('signature_valid')) {
      context.handle(
        _signatureValidMeta,
        signatureValid.isAcceptableOrUnknown(
          data['signature_valid']!,
          _signatureValidMeta,
        ),
      );
    }
    if (data.containsKey('dedupe_key')) {
      context.handle(
        _dedupeKeyMeta,
        dedupeKey.isAcceptableOrUnknown(data['dedupe_key']!, _dedupeKeyMeta),
      );
    }
    if (data.containsKey('hidden_by')) {
      context.handle(
        _hiddenByMeta,
        hiddenBy.isAcceptableOrUnknown(data['hidden_by']!, _hiddenByMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Message map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Message(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      kind: $MessagesTable.$converterkind.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}kind'],
        )!,
      ),
      thread: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}thread'],
      )!,
      outgoing: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}outgoing'],
      )!,
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      senderName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sender_name'],
      ),
      sentAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sent_at'],
      )!,
      storedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}stored_at'],
      )!,
      status: $MessagesTable.$converterstatus.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}status'],
        )!,
      ),
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      ackCode: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ack_code'],
      ),
      flooded: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}flooded'],
      ),
      pathLength: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}path_length'],
      ),
      snr: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}snr'],
      ),
      textType: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}text_type'],
      )!,
      authorPrefix: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}author_prefix'],
      ),
      region: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}region'],
      ),
      signer: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}signer'],
      ),
      signatureValid: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}signature_valid'],
      ),
      dedupeKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}dedupe_key'],
      ),
      hiddenBy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}hidden_by'],
      ),
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }

  static JsonTypeConverter2<MessageKind, int, int> $converterkind =
      const EnumIndexConverter<MessageKind>(MessageKind.values);
  static JsonTypeConverter2<MessageStatus, int, int> $converterstatus =
      const EnumIndexConverter<MessageStatus>(MessageStatus.values);
}

class Message extends DataClass implements Insertable<Message> {
  final int id;
  final String radioKey;
  final MessageKind kind;

  /// The conversation, built by `Threads`: `d:` plus the contact key (or key
  /// prefix) in hex, or `c:` plus the channel slot.
  final String thread;
  final bool outgoing;
  final String body;

  /// Channel messages: the name the sender put before the text.
  final String? senderName;

  /// Sender's clock, Unix seconds.
  final int sentAt;

  /// This phone's clock when stored, Unix milliseconds.
  final int storedAt;
  final MessageStatus status;

  /// Outgoing direct messages: how many times it has been sent so far.
  final int attempts;

  /// Outgoing direct messages: the code the delivery ack will carry.
  final int? ackCode;
  final bool? flooded;
  final int? pathLength;
  final double? snr;

  /// `TextType.value`: plain chat, or command text exchanged with a
  /// repeater or room server's console.
  final int textType;

  /// Room posts: the first 4 bytes of the writer's key, in hex.
  final String? authorPrefix;

  /// Channel posts: the region it was scoped to, when known.
  final String? region;

  /// Channel posts with a signature: the signer's public key, in hex.
  final String? signer;

  /// Whether that signature checked out.
  final bool? signatureValid;

  /// Incoming only: identifies a message so a repeat delivery is dropped.
  final String? dedupeKey;

  /// Incoming channel posts: why the filters hid it. Null when they didn't,
  /// empty when the person said to show it all the same.
  final String? hiddenBy;
  const Message({
    required this.id,
    required this.radioKey,
    required this.kind,
    required this.thread,
    required this.outgoing,
    required this.body,
    this.senderName,
    required this.sentAt,
    required this.storedAt,
    required this.status,
    required this.attempts,
    this.ackCode,
    this.flooded,
    this.pathLength,
    this.snr,
    required this.textType,
    this.authorPrefix,
    this.region,
    this.signer,
    this.signatureValid,
    this.dedupeKey,
    this.hiddenBy,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['radio_key'] = Variable<String>(radioKey);
    {
      map['kind'] = Variable<int>($MessagesTable.$converterkind.toSql(kind));
    }
    map['thread'] = Variable<String>(thread);
    map['outgoing'] = Variable<bool>(outgoing);
    map['body'] = Variable<String>(body);
    if (!nullToAbsent || senderName != null) {
      map['sender_name'] = Variable<String>(senderName);
    }
    map['sent_at'] = Variable<int>(sentAt);
    map['stored_at'] = Variable<int>(storedAt);
    {
      map['status'] = Variable<int>(
        $MessagesTable.$converterstatus.toSql(status),
      );
    }
    map['attempts'] = Variable<int>(attempts);
    if (!nullToAbsent || ackCode != null) {
      map['ack_code'] = Variable<int>(ackCode);
    }
    if (!nullToAbsent || flooded != null) {
      map['flooded'] = Variable<bool>(flooded);
    }
    if (!nullToAbsent || pathLength != null) {
      map['path_length'] = Variable<int>(pathLength);
    }
    if (!nullToAbsent || snr != null) {
      map['snr'] = Variable<double>(snr);
    }
    map['text_type'] = Variable<int>(textType);
    if (!nullToAbsent || authorPrefix != null) {
      map['author_prefix'] = Variable<String>(authorPrefix);
    }
    if (!nullToAbsent || region != null) {
      map['region'] = Variable<String>(region);
    }
    if (!nullToAbsent || signer != null) {
      map['signer'] = Variable<String>(signer);
    }
    if (!nullToAbsent || signatureValid != null) {
      map['signature_valid'] = Variable<bool>(signatureValid);
    }
    if (!nullToAbsent || dedupeKey != null) {
      map['dedupe_key'] = Variable<String>(dedupeKey);
    }
    if (!nullToAbsent || hiddenBy != null) {
      map['hidden_by'] = Variable<String>(hiddenBy);
    }
    return map;
  }

  MessagesCompanion toCompanion(bool nullToAbsent) {
    return MessagesCompanion(
      id: Value(id),
      radioKey: Value(radioKey),
      kind: Value(kind),
      thread: Value(thread),
      outgoing: Value(outgoing),
      body: Value(body),
      senderName: senderName == null && nullToAbsent
          ? const Value.absent()
          : Value(senderName),
      sentAt: Value(sentAt),
      storedAt: Value(storedAt),
      status: Value(status),
      attempts: Value(attempts),
      ackCode: ackCode == null && nullToAbsent
          ? const Value.absent()
          : Value(ackCode),
      flooded: flooded == null && nullToAbsent
          ? const Value.absent()
          : Value(flooded),
      pathLength: pathLength == null && nullToAbsent
          ? const Value.absent()
          : Value(pathLength),
      snr: snr == null && nullToAbsent ? const Value.absent() : Value(snr),
      textType: Value(textType),
      authorPrefix: authorPrefix == null && nullToAbsent
          ? const Value.absent()
          : Value(authorPrefix),
      region: region == null && nullToAbsent
          ? const Value.absent()
          : Value(region),
      signer: signer == null && nullToAbsent
          ? const Value.absent()
          : Value(signer),
      signatureValid: signatureValid == null && nullToAbsent
          ? const Value.absent()
          : Value(signatureValid),
      dedupeKey: dedupeKey == null && nullToAbsent
          ? const Value.absent()
          : Value(dedupeKey),
      hiddenBy: hiddenBy == null && nullToAbsent
          ? const Value.absent()
          : Value(hiddenBy),
    );
  }

  factory Message.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Message(
      id: serializer.fromJson<int>(json['id']),
      radioKey: serializer.fromJson<String>(json['radioKey']),
      kind: $MessagesTable.$converterkind.fromJson(
        serializer.fromJson<int>(json['kind']),
      ),
      thread: serializer.fromJson<String>(json['thread']),
      outgoing: serializer.fromJson<bool>(json['outgoing']),
      body: serializer.fromJson<String>(json['body']),
      senderName: serializer.fromJson<String?>(json['senderName']),
      sentAt: serializer.fromJson<int>(json['sentAt']),
      storedAt: serializer.fromJson<int>(json['storedAt']),
      status: $MessagesTable.$converterstatus.fromJson(
        serializer.fromJson<int>(json['status']),
      ),
      attempts: serializer.fromJson<int>(json['attempts']),
      ackCode: serializer.fromJson<int?>(json['ackCode']),
      flooded: serializer.fromJson<bool?>(json['flooded']),
      pathLength: serializer.fromJson<int?>(json['pathLength']),
      snr: serializer.fromJson<double?>(json['snr']),
      textType: serializer.fromJson<int>(json['textType']),
      authorPrefix: serializer.fromJson<String?>(json['authorPrefix']),
      region: serializer.fromJson<String?>(json['region']),
      signer: serializer.fromJson<String?>(json['signer']),
      signatureValid: serializer.fromJson<bool?>(json['signatureValid']),
      dedupeKey: serializer.fromJson<String?>(json['dedupeKey']),
      hiddenBy: serializer.fromJson<String?>(json['hiddenBy']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'radioKey': serializer.toJson<String>(radioKey),
      'kind': serializer.toJson<int>(
        $MessagesTable.$converterkind.toJson(kind),
      ),
      'thread': serializer.toJson<String>(thread),
      'outgoing': serializer.toJson<bool>(outgoing),
      'body': serializer.toJson<String>(body),
      'senderName': serializer.toJson<String?>(senderName),
      'sentAt': serializer.toJson<int>(sentAt),
      'storedAt': serializer.toJson<int>(storedAt),
      'status': serializer.toJson<int>(
        $MessagesTable.$converterstatus.toJson(status),
      ),
      'attempts': serializer.toJson<int>(attempts),
      'ackCode': serializer.toJson<int?>(ackCode),
      'flooded': serializer.toJson<bool?>(flooded),
      'pathLength': serializer.toJson<int?>(pathLength),
      'snr': serializer.toJson<double?>(snr),
      'textType': serializer.toJson<int>(textType),
      'authorPrefix': serializer.toJson<String?>(authorPrefix),
      'region': serializer.toJson<String?>(region),
      'signer': serializer.toJson<String?>(signer),
      'signatureValid': serializer.toJson<bool?>(signatureValid),
      'dedupeKey': serializer.toJson<String?>(dedupeKey),
      'hiddenBy': serializer.toJson<String?>(hiddenBy),
    };
  }

  Message copyWith({
    int? id,
    String? radioKey,
    MessageKind? kind,
    String? thread,
    bool? outgoing,
    String? body,
    Value<String?> senderName = const Value.absent(),
    int? sentAt,
    int? storedAt,
    MessageStatus? status,
    int? attempts,
    Value<int?> ackCode = const Value.absent(),
    Value<bool?> flooded = const Value.absent(),
    Value<int?> pathLength = const Value.absent(),
    Value<double?> snr = const Value.absent(),
    int? textType,
    Value<String?> authorPrefix = const Value.absent(),
    Value<String?> region = const Value.absent(),
    Value<String?> signer = const Value.absent(),
    Value<bool?> signatureValid = const Value.absent(),
    Value<String?> dedupeKey = const Value.absent(),
    Value<String?> hiddenBy = const Value.absent(),
  }) => Message(
    id: id ?? this.id,
    radioKey: radioKey ?? this.radioKey,
    kind: kind ?? this.kind,
    thread: thread ?? this.thread,
    outgoing: outgoing ?? this.outgoing,
    body: body ?? this.body,
    senderName: senderName.present ? senderName.value : this.senderName,
    sentAt: sentAt ?? this.sentAt,
    storedAt: storedAt ?? this.storedAt,
    status: status ?? this.status,
    attempts: attempts ?? this.attempts,
    ackCode: ackCode.present ? ackCode.value : this.ackCode,
    flooded: flooded.present ? flooded.value : this.flooded,
    pathLength: pathLength.present ? pathLength.value : this.pathLength,
    snr: snr.present ? snr.value : this.snr,
    textType: textType ?? this.textType,
    authorPrefix: authorPrefix.present ? authorPrefix.value : this.authorPrefix,
    region: region.present ? region.value : this.region,
    signer: signer.present ? signer.value : this.signer,
    signatureValid: signatureValid.present
        ? signatureValid.value
        : this.signatureValid,
    dedupeKey: dedupeKey.present ? dedupeKey.value : this.dedupeKey,
    hiddenBy: hiddenBy.present ? hiddenBy.value : this.hiddenBy,
  );
  Message copyWithCompanion(MessagesCompanion data) {
    return Message(
      id: data.id.present ? data.id.value : this.id,
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      kind: data.kind.present ? data.kind.value : this.kind,
      thread: data.thread.present ? data.thread.value : this.thread,
      outgoing: data.outgoing.present ? data.outgoing.value : this.outgoing,
      body: data.body.present ? data.body.value : this.body,
      senderName: data.senderName.present
          ? data.senderName.value
          : this.senderName,
      sentAt: data.sentAt.present ? data.sentAt.value : this.sentAt,
      storedAt: data.storedAt.present ? data.storedAt.value : this.storedAt,
      status: data.status.present ? data.status.value : this.status,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      ackCode: data.ackCode.present ? data.ackCode.value : this.ackCode,
      flooded: data.flooded.present ? data.flooded.value : this.flooded,
      pathLength: data.pathLength.present
          ? data.pathLength.value
          : this.pathLength,
      snr: data.snr.present ? data.snr.value : this.snr,
      textType: data.textType.present ? data.textType.value : this.textType,
      authorPrefix: data.authorPrefix.present
          ? data.authorPrefix.value
          : this.authorPrefix,
      region: data.region.present ? data.region.value : this.region,
      signer: data.signer.present ? data.signer.value : this.signer,
      signatureValid: data.signatureValid.present
          ? data.signatureValid.value
          : this.signatureValid,
      dedupeKey: data.dedupeKey.present ? data.dedupeKey.value : this.dedupeKey,
      hiddenBy: data.hiddenBy.present ? data.hiddenBy.value : this.hiddenBy,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Message(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('kind: $kind, ')
          ..write('thread: $thread, ')
          ..write('outgoing: $outgoing, ')
          ..write('body: $body, ')
          ..write('senderName: $senderName, ')
          ..write('sentAt: $sentAt, ')
          ..write('storedAt: $storedAt, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('ackCode: $ackCode, ')
          ..write('flooded: $flooded, ')
          ..write('pathLength: $pathLength, ')
          ..write('snr: $snr, ')
          ..write('textType: $textType, ')
          ..write('authorPrefix: $authorPrefix, ')
          ..write('region: $region, ')
          ..write('signer: $signer, ')
          ..write('signatureValid: $signatureValid, ')
          ..write('dedupeKey: $dedupeKey, ')
          ..write('hiddenBy: $hiddenBy')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    radioKey,
    kind,
    thread,
    outgoing,
    body,
    senderName,
    sentAt,
    storedAt,
    status,
    attempts,
    ackCode,
    flooded,
    pathLength,
    snr,
    textType,
    authorPrefix,
    region,
    signer,
    signatureValid,
    dedupeKey,
    hiddenBy,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Message &&
          other.id == this.id &&
          other.radioKey == this.radioKey &&
          other.kind == this.kind &&
          other.thread == this.thread &&
          other.outgoing == this.outgoing &&
          other.body == this.body &&
          other.senderName == this.senderName &&
          other.sentAt == this.sentAt &&
          other.storedAt == this.storedAt &&
          other.status == this.status &&
          other.attempts == this.attempts &&
          other.ackCode == this.ackCode &&
          other.flooded == this.flooded &&
          other.pathLength == this.pathLength &&
          other.snr == this.snr &&
          other.textType == this.textType &&
          other.authorPrefix == this.authorPrefix &&
          other.region == this.region &&
          other.signer == this.signer &&
          other.signatureValid == this.signatureValid &&
          other.dedupeKey == this.dedupeKey &&
          other.hiddenBy == this.hiddenBy);
}

class MessagesCompanion extends UpdateCompanion<Message> {
  final Value<int> id;
  final Value<String> radioKey;
  final Value<MessageKind> kind;
  final Value<String> thread;
  final Value<bool> outgoing;
  final Value<String> body;
  final Value<String?> senderName;
  final Value<int> sentAt;
  final Value<int> storedAt;
  final Value<MessageStatus> status;
  final Value<int> attempts;
  final Value<int?> ackCode;
  final Value<bool?> flooded;
  final Value<int?> pathLength;
  final Value<double?> snr;
  final Value<int> textType;
  final Value<String?> authorPrefix;
  final Value<String?> region;
  final Value<String?> signer;
  final Value<bool?> signatureValid;
  final Value<String?> dedupeKey;
  final Value<String?> hiddenBy;
  const MessagesCompanion({
    this.id = const Value.absent(),
    this.radioKey = const Value.absent(),
    this.kind = const Value.absent(),
    this.thread = const Value.absent(),
    this.outgoing = const Value.absent(),
    this.body = const Value.absent(),
    this.senderName = const Value.absent(),
    this.sentAt = const Value.absent(),
    this.storedAt = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.ackCode = const Value.absent(),
    this.flooded = const Value.absent(),
    this.pathLength = const Value.absent(),
    this.snr = const Value.absent(),
    this.textType = const Value.absent(),
    this.authorPrefix = const Value.absent(),
    this.region = const Value.absent(),
    this.signer = const Value.absent(),
    this.signatureValid = const Value.absent(),
    this.dedupeKey = const Value.absent(),
    this.hiddenBy = const Value.absent(),
  });
  MessagesCompanion.insert({
    this.id = const Value.absent(),
    required String radioKey,
    required MessageKind kind,
    required String thread,
    required bool outgoing,
    required String body,
    this.senderName = const Value.absent(),
    required int sentAt,
    required int storedAt,
    required MessageStatus status,
    this.attempts = const Value.absent(),
    this.ackCode = const Value.absent(),
    this.flooded = const Value.absent(),
    this.pathLength = const Value.absent(),
    this.snr = const Value.absent(),
    this.textType = const Value.absent(),
    this.authorPrefix = const Value.absent(),
    this.region = const Value.absent(),
    this.signer = const Value.absent(),
    this.signatureValid = const Value.absent(),
    this.dedupeKey = const Value.absent(),
    this.hiddenBy = const Value.absent(),
  }) : radioKey = Value(radioKey),
       kind = Value(kind),
       thread = Value(thread),
       outgoing = Value(outgoing),
       body = Value(body),
       sentAt = Value(sentAt),
       storedAt = Value(storedAt),
       status = Value(status);
  static Insertable<Message> custom({
    Expression<int>? id,
    Expression<String>? radioKey,
    Expression<int>? kind,
    Expression<String>? thread,
    Expression<bool>? outgoing,
    Expression<String>? body,
    Expression<String>? senderName,
    Expression<int>? sentAt,
    Expression<int>? storedAt,
    Expression<int>? status,
    Expression<int>? attempts,
    Expression<int>? ackCode,
    Expression<bool>? flooded,
    Expression<int>? pathLength,
    Expression<double>? snr,
    Expression<int>? textType,
    Expression<String>? authorPrefix,
    Expression<String>? region,
    Expression<String>? signer,
    Expression<bool>? signatureValid,
    Expression<String>? dedupeKey,
    Expression<String>? hiddenBy,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (radioKey != null) 'radio_key': radioKey,
      if (kind != null) 'kind': kind,
      if (thread != null) 'thread': thread,
      if (outgoing != null) 'outgoing': outgoing,
      if (body != null) 'body': body,
      if (senderName != null) 'sender_name': senderName,
      if (sentAt != null) 'sent_at': sentAt,
      if (storedAt != null) 'stored_at': storedAt,
      if (status != null) 'status': status,
      if (attempts != null) 'attempts': attempts,
      if (ackCode != null) 'ack_code': ackCode,
      if (flooded != null) 'flooded': flooded,
      if (pathLength != null) 'path_length': pathLength,
      if (snr != null) 'snr': snr,
      if (textType != null) 'text_type': textType,
      if (authorPrefix != null) 'author_prefix': authorPrefix,
      if (region != null) 'region': region,
      if (signer != null) 'signer': signer,
      if (signatureValid != null) 'signature_valid': signatureValid,
      if (dedupeKey != null) 'dedupe_key': dedupeKey,
      if (hiddenBy != null) 'hidden_by': hiddenBy,
    });
  }

  MessagesCompanion copyWith({
    Value<int>? id,
    Value<String>? radioKey,
    Value<MessageKind>? kind,
    Value<String>? thread,
    Value<bool>? outgoing,
    Value<String>? body,
    Value<String?>? senderName,
    Value<int>? sentAt,
    Value<int>? storedAt,
    Value<MessageStatus>? status,
    Value<int>? attempts,
    Value<int?>? ackCode,
    Value<bool?>? flooded,
    Value<int?>? pathLength,
    Value<double?>? snr,
    Value<int>? textType,
    Value<String?>? authorPrefix,
    Value<String?>? region,
    Value<String?>? signer,
    Value<bool?>? signatureValid,
    Value<String?>? dedupeKey,
    Value<String?>? hiddenBy,
  }) {
    return MessagesCompanion(
      id: id ?? this.id,
      radioKey: radioKey ?? this.radioKey,
      kind: kind ?? this.kind,
      thread: thread ?? this.thread,
      outgoing: outgoing ?? this.outgoing,
      body: body ?? this.body,
      senderName: senderName ?? this.senderName,
      sentAt: sentAt ?? this.sentAt,
      storedAt: storedAt ?? this.storedAt,
      status: status ?? this.status,
      attempts: attempts ?? this.attempts,
      ackCode: ackCode ?? this.ackCode,
      flooded: flooded ?? this.flooded,
      pathLength: pathLength ?? this.pathLength,
      snr: snr ?? this.snr,
      textType: textType ?? this.textType,
      authorPrefix: authorPrefix ?? this.authorPrefix,
      region: region ?? this.region,
      signer: signer ?? this.signer,
      signatureValid: signatureValid ?? this.signatureValid,
      dedupeKey: dedupeKey ?? this.dedupeKey,
      hiddenBy: hiddenBy ?? this.hiddenBy,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (kind.present) {
      map['kind'] = Variable<int>(
        $MessagesTable.$converterkind.toSql(kind.value),
      );
    }
    if (thread.present) {
      map['thread'] = Variable<String>(thread.value);
    }
    if (outgoing.present) {
      map['outgoing'] = Variable<bool>(outgoing.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (senderName.present) {
      map['sender_name'] = Variable<String>(senderName.value);
    }
    if (sentAt.present) {
      map['sent_at'] = Variable<int>(sentAt.value);
    }
    if (storedAt.present) {
      map['stored_at'] = Variable<int>(storedAt.value);
    }
    if (status.present) {
      map['status'] = Variable<int>(
        $MessagesTable.$converterstatus.toSql(status.value),
      );
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (ackCode.present) {
      map['ack_code'] = Variable<int>(ackCode.value);
    }
    if (flooded.present) {
      map['flooded'] = Variable<bool>(flooded.value);
    }
    if (pathLength.present) {
      map['path_length'] = Variable<int>(pathLength.value);
    }
    if (snr.present) {
      map['snr'] = Variable<double>(snr.value);
    }
    if (textType.present) {
      map['text_type'] = Variable<int>(textType.value);
    }
    if (authorPrefix.present) {
      map['author_prefix'] = Variable<String>(authorPrefix.value);
    }
    if (region.present) {
      map['region'] = Variable<String>(region.value);
    }
    if (signer.present) {
      map['signer'] = Variable<String>(signer.value);
    }
    if (signatureValid.present) {
      map['signature_valid'] = Variable<bool>(signatureValid.value);
    }
    if (dedupeKey.present) {
      map['dedupe_key'] = Variable<String>(dedupeKey.value);
    }
    if (hiddenBy.present) {
      map['hidden_by'] = Variable<String>(hiddenBy.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('kind: $kind, ')
          ..write('thread: $thread, ')
          ..write('outgoing: $outgoing, ')
          ..write('body: $body, ')
          ..write('senderName: $senderName, ')
          ..write('sentAt: $sentAt, ')
          ..write('storedAt: $storedAt, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('ackCode: $ackCode, ')
          ..write('flooded: $flooded, ')
          ..write('pathLength: $pathLength, ')
          ..write('snr: $snr, ')
          ..write('textType: $textType, ')
          ..write('authorPrefix: $authorPrefix, ')
          ..write('region: $region, ')
          ..write('signer: $signer, ')
          ..write('signatureValid: $signatureValid, ')
          ..write('dedupeKey: $dedupeKey, ')
          ..write('hiddenBy: $hiddenBy')
          ..write(')'))
        .toString();
  }
}

class $SettingsTable extends Settings with TableInfo<$SettingsTable, Setting> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<Setting> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  Setting map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Setting(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $SettingsTable createAlias(String alias) {
    return $SettingsTable(attachedDatabase, alias);
  }
}

class Setting extends DataClass implements Insertable<Setting> {
  final String key;
  final String value;
  const Setting({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  SettingsCompanion toCompanion(bool nullToAbsent) {
    return SettingsCompanion(key: Value(key), value: Value(value));
  }

  factory Setting.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Setting(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  Setting copyWith({String? key, String? value}) =>
      Setting(key: key ?? this.key, value: value ?? this.value);
  Setting copyWithCompanion(SettingsCompanion data) {
    return Setting(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Setting(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Setting && other.key == this.key && other.value == this.value);
}

class SettingsCompanion extends UpdateCompanion<Setting> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const SettingsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SettingsCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<Setting> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SettingsCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return SettingsCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SettingsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ThreadStatesTable extends ThreadStates
    with TableInfo<$ThreadStatesTable, ThreadState> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ThreadStatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES radios (public_key)',
    ),
  );
  static const VerificationMeta _threadMeta = const VerificationMeta('thread');
  @override
  late final GeneratedColumn<String> thread = GeneratedColumn<String>(
    'thread',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastReadIdMeta = const VerificationMeta(
    'lastReadId',
  );
  @override
  late final GeneratedColumn<int> lastReadId = GeneratedColumn<int>(
    'last_read_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _mutedMeta = const VerificationMeta('muted');
  @override
  late final GeneratedColumn<bool> muted = GeneratedColumn<bool>(
    'muted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("muted" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _silentMeta = const VerificationMeta('silent');
  @override
  late final GeneratedColumn<bool> silent = GeneratedColumn<bool>(
    'silent',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("silent" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    radioKey,
    thread,
    lastReadId,
    muted,
    silent,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'thread_states';
  @override
  VerificationContext validateIntegrity(
    Insertable<ThreadState> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('thread')) {
      context.handle(
        _threadMeta,
        thread.isAcceptableOrUnknown(data['thread']!, _threadMeta),
      );
    } else if (isInserting) {
      context.missing(_threadMeta);
    }
    if (data.containsKey('last_read_id')) {
      context.handle(
        _lastReadIdMeta,
        lastReadId.isAcceptableOrUnknown(
          data['last_read_id']!,
          _lastReadIdMeta,
        ),
      );
    }
    if (data.containsKey('muted')) {
      context.handle(
        _mutedMeta,
        muted.isAcceptableOrUnknown(data['muted']!, _mutedMeta),
      );
    }
    if (data.containsKey('silent')) {
      context.handle(
        _silentMeta,
        silent.isAcceptableOrUnknown(data['silent']!, _silentMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {radioKey, thread};
  @override
  ThreadState map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ThreadState(
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      thread: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}thread'],
      )!,
      lastReadId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_read_id'],
      )!,
      muted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}muted'],
      )!,
      silent: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}silent'],
      )!,
    );
  }

  @override
  $ThreadStatesTable createAlias(String alias) {
    return $ThreadStatesTable(attachedDatabase, alias);
  }
}

class ThreadState extends DataClass implements Insertable<ThreadState> {
  final String radioKey;
  final String thread;

  /// Newest message id seen; incoming messages above it are unread.
  final int lastReadId;

  /// Only messages that mention you notify.
  final bool muted;

  /// With [muted]: not even those do.
  final bool silent;
  const ThreadState({
    required this.radioKey,
    required this.thread,
    required this.lastReadId,
    required this.muted,
    required this.silent,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['radio_key'] = Variable<String>(radioKey);
    map['thread'] = Variable<String>(thread);
    map['last_read_id'] = Variable<int>(lastReadId);
    map['muted'] = Variable<bool>(muted);
    map['silent'] = Variable<bool>(silent);
    return map;
  }

  ThreadStatesCompanion toCompanion(bool nullToAbsent) {
    return ThreadStatesCompanion(
      radioKey: Value(radioKey),
      thread: Value(thread),
      lastReadId: Value(lastReadId),
      muted: Value(muted),
      silent: Value(silent),
    );
  }

  factory ThreadState.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ThreadState(
      radioKey: serializer.fromJson<String>(json['radioKey']),
      thread: serializer.fromJson<String>(json['thread']),
      lastReadId: serializer.fromJson<int>(json['lastReadId']),
      muted: serializer.fromJson<bool>(json['muted']),
      silent: serializer.fromJson<bool>(json['silent']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'radioKey': serializer.toJson<String>(radioKey),
      'thread': serializer.toJson<String>(thread),
      'lastReadId': serializer.toJson<int>(lastReadId),
      'muted': serializer.toJson<bool>(muted),
      'silent': serializer.toJson<bool>(silent),
    };
  }

  ThreadState copyWith({
    String? radioKey,
    String? thread,
    int? lastReadId,
    bool? muted,
    bool? silent,
  }) => ThreadState(
    radioKey: radioKey ?? this.radioKey,
    thread: thread ?? this.thread,
    lastReadId: lastReadId ?? this.lastReadId,
    muted: muted ?? this.muted,
    silent: silent ?? this.silent,
  );
  ThreadState copyWithCompanion(ThreadStatesCompanion data) {
    return ThreadState(
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      thread: data.thread.present ? data.thread.value : this.thread,
      lastReadId: data.lastReadId.present
          ? data.lastReadId.value
          : this.lastReadId,
      muted: data.muted.present ? data.muted.value : this.muted,
      silent: data.silent.present ? data.silent.value : this.silent,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ThreadState(')
          ..write('radioKey: $radioKey, ')
          ..write('thread: $thread, ')
          ..write('lastReadId: $lastReadId, ')
          ..write('muted: $muted, ')
          ..write('silent: $silent')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(radioKey, thread, lastReadId, muted, silent);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ThreadState &&
          other.radioKey == this.radioKey &&
          other.thread == this.thread &&
          other.lastReadId == this.lastReadId &&
          other.muted == this.muted &&
          other.silent == this.silent);
}

class ThreadStatesCompanion extends UpdateCompanion<ThreadState> {
  final Value<String> radioKey;
  final Value<String> thread;
  final Value<int> lastReadId;
  final Value<bool> muted;
  final Value<bool> silent;
  final Value<int> rowid;
  const ThreadStatesCompanion({
    this.radioKey = const Value.absent(),
    this.thread = const Value.absent(),
    this.lastReadId = const Value.absent(),
    this.muted = const Value.absent(),
    this.silent = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ThreadStatesCompanion.insert({
    required String radioKey,
    required String thread,
    this.lastReadId = const Value.absent(),
    this.muted = const Value.absent(),
    this.silent = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : radioKey = Value(radioKey),
       thread = Value(thread);
  static Insertable<ThreadState> custom({
    Expression<String>? radioKey,
    Expression<String>? thread,
    Expression<int>? lastReadId,
    Expression<bool>? muted,
    Expression<bool>? silent,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (radioKey != null) 'radio_key': radioKey,
      if (thread != null) 'thread': thread,
      if (lastReadId != null) 'last_read_id': lastReadId,
      if (muted != null) 'muted': muted,
      if (silent != null) 'silent': silent,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ThreadStatesCompanion copyWith({
    Value<String>? radioKey,
    Value<String>? thread,
    Value<int>? lastReadId,
    Value<bool>? muted,
    Value<bool>? silent,
    Value<int>? rowid,
  }) {
    return ThreadStatesCompanion(
      radioKey: radioKey ?? this.radioKey,
      thread: thread ?? this.thread,
      lastReadId: lastReadId ?? this.lastReadId,
      muted: muted ?? this.muted,
      silent: silent ?? this.silent,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (thread.present) {
      map['thread'] = Variable<String>(thread.value);
    }
    if (lastReadId.present) {
      map['last_read_id'] = Variable<int>(lastReadId.value);
    }
    if (muted.present) {
      map['muted'] = Variable<bool>(muted.value);
    }
    if (silent.present) {
      map['silent'] = Variable<bool>(silent.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ThreadStatesCompanion(')
          ..write('radioKey: $radioKey, ')
          ..write('thread: $thread, ')
          ..write('lastReadId: $lastReadId, ')
          ..write('muted: $muted, ')
          ..write('silent: $silent, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DiscoveredTable extends Discovered
    with TableInfo<$DiscoveredTable, DiscoveredData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DiscoveredTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES radios (public_key)',
    ),
  );
  static const VerificationMeta _publicKeyMeta = const VerificationMeta(
    'publicKey',
  );
  @override
  late final GeneratedColumn<String> publicKey = GeneratedColumn<String>(
    'public_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<int> type = GeneratedColumn<int>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _latitudeMeta = const VerificationMeta(
    'latitude',
  );
  @override
  late final GeneratedColumn<double> latitude = GeneratedColumn<double>(
    'latitude',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _longitudeMeta = const VerificationMeta(
    'longitude',
  );
  @override
  late final GeneratedColumn<double> longitude = GeneratedColumn<double>(
    'longitude',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastAdvertMeta = const VerificationMeta(
    'lastAdvert',
  );
  @override
  late final GeneratedColumn<int> lastAdvert = GeneratedColumn<int>(
    'last_advert',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _heardAtMeta = const VerificationMeta(
    'heardAt',
  );
  @override
  late final GeneratedColumn<int> heardAt = GeneratedColumn<int>(
    'heard_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    radioKey,
    publicKey,
    name,
    type,
    latitude,
    longitude,
    lastAdvert,
    heardAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'discovered';
  @override
  VerificationContext validateIntegrity(
    Insertable<DiscoveredData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('public_key')) {
      context.handle(
        _publicKeyMeta,
        publicKey.isAcceptableOrUnknown(data['public_key']!, _publicKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_publicKeyMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('latitude')) {
      context.handle(
        _latitudeMeta,
        latitude.isAcceptableOrUnknown(data['latitude']!, _latitudeMeta),
      );
    }
    if (data.containsKey('longitude')) {
      context.handle(
        _longitudeMeta,
        longitude.isAcceptableOrUnknown(data['longitude']!, _longitudeMeta),
      );
    }
    if (data.containsKey('last_advert')) {
      context.handle(
        _lastAdvertMeta,
        lastAdvert.isAcceptableOrUnknown(data['last_advert']!, _lastAdvertMeta),
      );
    } else if (isInserting) {
      context.missing(_lastAdvertMeta);
    }
    if (data.containsKey('heard_at')) {
      context.handle(
        _heardAtMeta,
        heardAt.isAcceptableOrUnknown(data['heard_at']!, _heardAtMeta),
      );
    } else if (isInserting) {
      context.missing(_heardAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {radioKey, publicKey};
  @override
  DiscoveredData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DiscoveredData(
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      publicKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}public_key'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}type'],
      )!,
      latitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}latitude'],
      ),
      longitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}longitude'],
      ),
      lastAdvert: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_advert'],
      )!,
      heardAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}heard_at'],
      )!,
    );
  }

  @override
  $DiscoveredTable createAlias(String alias) {
    return $DiscoveredTable(attachedDatabase, alias);
  }
}

class DiscoveredData extends DataClass implements Insertable<DiscoveredData> {
  final String radioKey;
  final String publicKey;
  final String name;
  final int type;
  final double? latitude;
  final double? longitude;

  /// When the node last advertised, by its own clock.
  final int lastAdvert;

  /// When this phone heard it, Unix milliseconds.
  final int heardAt;
  const DiscoveredData({
    required this.radioKey,
    required this.publicKey,
    required this.name,
    required this.type,
    this.latitude,
    this.longitude,
    required this.lastAdvert,
    required this.heardAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['radio_key'] = Variable<String>(radioKey);
    map['public_key'] = Variable<String>(publicKey);
    map['name'] = Variable<String>(name);
    map['type'] = Variable<int>(type);
    if (!nullToAbsent || latitude != null) {
      map['latitude'] = Variable<double>(latitude);
    }
    if (!nullToAbsent || longitude != null) {
      map['longitude'] = Variable<double>(longitude);
    }
    map['last_advert'] = Variable<int>(lastAdvert);
    map['heard_at'] = Variable<int>(heardAt);
    return map;
  }

  DiscoveredCompanion toCompanion(bool nullToAbsent) {
    return DiscoveredCompanion(
      radioKey: Value(radioKey),
      publicKey: Value(publicKey),
      name: Value(name),
      type: Value(type),
      latitude: latitude == null && nullToAbsent
          ? const Value.absent()
          : Value(latitude),
      longitude: longitude == null && nullToAbsent
          ? const Value.absent()
          : Value(longitude),
      lastAdvert: Value(lastAdvert),
      heardAt: Value(heardAt),
    );
  }

  factory DiscoveredData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DiscoveredData(
      radioKey: serializer.fromJson<String>(json['radioKey']),
      publicKey: serializer.fromJson<String>(json['publicKey']),
      name: serializer.fromJson<String>(json['name']),
      type: serializer.fromJson<int>(json['type']),
      latitude: serializer.fromJson<double?>(json['latitude']),
      longitude: serializer.fromJson<double?>(json['longitude']),
      lastAdvert: serializer.fromJson<int>(json['lastAdvert']),
      heardAt: serializer.fromJson<int>(json['heardAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'radioKey': serializer.toJson<String>(radioKey),
      'publicKey': serializer.toJson<String>(publicKey),
      'name': serializer.toJson<String>(name),
      'type': serializer.toJson<int>(type),
      'latitude': serializer.toJson<double?>(latitude),
      'longitude': serializer.toJson<double?>(longitude),
      'lastAdvert': serializer.toJson<int>(lastAdvert),
      'heardAt': serializer.toJson<int>(heardAt),
    };
  }

  DiscoveredData copyWith({
    String? radioKey,
    String? publicKey,
    String? name,
    int? type,
    Value<double?> latitude = const Value.absent(),
    Value<double?> longitude = const Value.absent(),
    int? lastAdvert,
    int? heardAt,
  }) => DiscoveredData(
    radioKey: radioKey ?? this.radioKey,
    publicKey: publicKey ?? this.publicKey,
    name: name ?? this.name,
    type: type ?? this.type,
    latitude: latitude.present ? latitude.value : this.latitude,
    longitude: longitude.present ? longitude.value : this.longitude,
    lastAdvert: lastAdvert ?? this.lastAdvert,
    heardAt: heardAt ?? this.heardAt,
  );
  DiscoveredData copyWithCompanion(DiscoveredCompanion data) {
    return DiscoveredData(
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      publicKey: data.publicKey.present ? data.publicKey.value : this.publicKey,
      name: data.name.present ? data.name.value : this.name,
      type: data.type.present ? data.type.value : this.type,
      latitude: data.latitude.present ? data.latitude.value : this.latitude,
      longitude: data.longitude.present ? data.longitude.value : this.longitude,
      lastAdvert: data.lastAdvert.present
          ? data.lastAdvert.value
          : this.lastAdvert,
      heardAt: data.heardAt.present ? data.heardAt.value : this.heardAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DiscoveredData(')
          ..write('radioKey: $radioKey, ')
          ..write('publicKey: $publicKey, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('lastAdvert: $lastAdvert, ')
          ..write('heardAt: $heardAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    radioKey,
    publicKey,
    name,
    type,
    latitude,
    longitude,
    lastAdvert,
    heardAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DiscoveredData &&
          other.radioKey == this.radioKey &&
          other.publicKey == this.publicKey &&
          other.name == this.name &&
          other.type == this.type &&
          other.latitude == this.latitude &&
          other.longitude == this.longitude &&
          other.lastAdvert == this.lastAdvert &&
          other.heardAt == this.heardAt);
}

class DiscoveredCompanion extends UpdateCompanion<DiscoveredData> {
  final Value<String> radioKey;
  final Value<String> publicKey;
  final Value<String> name;
  final Value<int> type;
  final Value<double?> latitude;
  final Value<double?> longitude;
  final Value<int> lastAdvert;
  final Value<int> heardAt;
  final Value<int> rowid;
  const DiscoveredCompanion({
    this.radioKey = const Value.absent(),
    this.publicKey = const Value.absent(),
    this.name = const Value.absent(),
    this.type = const Value.absent(),
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
    this.lastAdvert = const Value.absent(),
    this.heardAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DiscoveredCompanion.insert({
    required String radioKey,
    required String publicKey,
    required String name,
    required int type,
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
    required int lastAdvert,
    required int heardAt,
    this.rowid = const Value.absent(),
  }) : radioKey = Value(radioKey),
       publicKey = Value(publicKey),
       name = Value(name),
       type = Value(type),
       lastAdvert = Value(lastAdvert),
       heardAt = Value(heardAt);
  static Insertable<DiscoveredData> custom({
    Expression<String>? radioKey,
    Expression<String>? publicKey,
    Expression<String>? name,
    Expression<int>? type,
    Expression<double>? latitude,
    Expression<double>? longitude,
    Expression<int>? lastAdvert,
    Expression<int>? heardAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (radioKey != null) 'radio_key': radioKey,
      if (publicKey != null) 'public_key': publicKey,
      if (name != null) 'name': name,
      if (type != null) 'type': type,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (lastAdvert != null) 'last_advert': lastAdvert,
      if (heardAt != null) 'heard_at': heardAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DiscoveredCompanion copyWith({
    Value<String>? radioKey,
    Value<String>? publicKey,
    Value<String>? name,
    Value<int>? type,
    Value<double?>? latitude,
    Value<double?>? longitude,
    Value<int>? lastAdvert,
    Value<int>? heardAt,
    Value<int>? rowid,
  }) {
    return DiscoveredCompanion(
      radioKey: radioKey ?? this.radioKey,
      publicKey: publicKey ?? this.publicKey,
      name: name ?? this.name,
      type: type ?? this.type,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      lastAdvert: lastAdvert ?? this.lastAdvert,
      heardAt: heardAt ?? this.heardAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (publicKey.present) {
      map['public_key'] = Variable<String>(publicKey.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (type.present) {
      map['type'] = Variable<int>(type.value);
    }
    if (latitude.present) {
      map['latitude'] = Variable<double>(latitude.value);
    }
    if (longitude.present) {
      map['longitude'] = Variable<double>(longitude.value);
    }
    if (lastAdvert.present) {
      map['last_advert'] = Variable<int>(lastAdvert.value);
    }
    if (heardAt.present) {
      map['heard_at'] = Variable<int>(heardAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DiscoveredCompanion(')
          ..write('radioKey: $radioKey, ')
          ..write('publicKey: $publicKey, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('lastAdvert: $lastAdvert, ')
          ..write('heardAt: $heardAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TelemetrySamplesTable extends TelemetrySamples
    with TableInfo<$TelemetrySamplesTable, TelemetrySample> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TelemetrySamplesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES radios (public_key)',
    ),
  );
  static const VerificationMeta _nodeKeyMeta = const VerificationMeta(
    'nodeKey',
  );
  @override
  late final GeneratedColumn<String> nodeKey = GeneratedColumn<String>(
    'node_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<int> at = GeneratedColumn<int>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dataMeta = const VerificationMeta('data');
  @override
  late final GeneratedColumn<Uint8List> data = GeneratedColumn<Uint8List>(
    'data',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, radioKey, nodeKey, at, data];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'telemetry_samples';
  @override
  VerificationContext validateIntegrity(
    Insertable<TelemetrySample> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('node_key')) {
      context.handle(
        _nodeKeyMeta,
        nodeKey.isAcceptableOrUnknown(data['node_key']!, _nodeKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_nodeKeyMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    if (data.containsKey('data')) {
      context.handle(
        _dataMeta,
        this.data.isAcceptableOrUnknown(data['data']!, _dataMeta),
      );
    } else if (isInserting) {
      context.missing(_dataMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TelemetrySample map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TelemetrySample(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      nodeKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}node_key'],
      )!,
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}at'],
      )!,
      data: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}data'],
      )!,
    );
  }

  @override
  $TelemetrySamplesTable createAlias(String alias) {
    return $TelemetrySamplesTable(attachedDatabase, alias);
  }
}

class TelemetrySample extends DataClass implements Insertable<TelemetrySample> {
  final int id;
  final String radioKey;

  /// The node's public key, hex.
  final String nodeKey;

  /// When it arrived, Unix milliseconds.
  final int at;
  final Uint8List data;
  const TelemetrySample({
    required this.id,
    required this.radioKey,
    required this.nodeKey,
    required this.at,
    required this.data,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['radio_key'] = Variable<String>(radioKey);
    map['node_key'] = Variable<String>(nodeKey);
    map['at'] = Variable<int>(at);
    map['data'] = Variable<Uint8List>(data);
    return map;
  }

  TelemetrySamplesCompanion toCompanion(bool nullToAbsent) {
    return TelemetrySamplesCompanion(
      id: Value(id),
      radioKey: Value(radioKey),
      nodeKey: Value(nodeKey),
      at: Value(at),
      data: Value(data),
    );
  }

  factory TelemetrySample.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TelemetrySample(
      id: serializer.fromJson<int>(json['id']),
      radioKey: serializer.fromJson<String>(json['radioKey']),
      nodeKey: serializer.fromJson<String>(json['nodeKey']),
      at: serializer.fromJson<int>(json['at']),
      data: serializer.fromJson<Uint8List>(json['data']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'radioKey': serializer.toJson<String>(radioKey),
      'nodeKey': serializer.toJson<String>(nodeKey),
      'at': serializer.toJson<int>(at),
      'data': serializer.toJson<Uint8List>(data),
    };
  }

  TelemetrySample copyWith({
    int? id,
    String? radioKey,
    String? nodeKey,
    int? at,
    Uint8List? data,
  }) => TelemetrySample(
    id: id ?? this.id,
    radioKey: radioKey ?? this.radioKey,
    nodeKey: nodeKey ?? this.nodeKey,
    at: at ?? this.at,
    data: data ?? this.data,
  );
  TelemetrySample copyWithCompanion(TelemetrySamplesCompanion data) {
    return TelemetrySample(
      id: data.id.present ? data.id.value : this.id,
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      nodeKey: data.nodeKey.present ? data.nodeKey.value : this.nodeKey,
      at: data.at.present ? data.at.value : this.at,
      data: data.data.present ? data.data.value : this.data,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TelemetrySample(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('nodeKey: $nodeKey, ')
          ..write('at: $at, ')
          ..write('data: $data')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, radioKey, nodeKey, at, $driftBlobEquality.hash(data));
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TelemetrySample &&
          other.id == this.id &&
          other.radioKey == this.radioKey &&
          other.nodeKey == this.nodeKey &&
          other.at == this.at &&
          $driftBlobEquality.equals(other.data, this.data));
}

class TelemetrySamplesCompanion extends UpdateCompanion<TelemetrySample> {
  final Value<int> id;
  final Value<String> radioKey;
  final Value<String> nodeKey;
  final Value<int> at;
  final Value<Uint8List> data;
  const TelemetrySamplesCompanion({
    this.id = const Value.absent(),
    this.radioKey = const Value.absent(),
    this.nodeKey = const Value.absent(),
    this.at = const Value.absent(),
    this.data = const Value.absent(),
  });
  TelemetrySamplesCompanion.insert({
    this.id = const Value.absent(),
    required String radioKey,
    required String nodeKey,
    required int at,
    required Uint8List data,
  }) : radioKey = Value(radioKey),
       nodeKey = Value(nodeKey),
       at = Value(at),
       data = Value(data);
  static Insertable<TelemetrySample> custom({
    Expression<int>? id,
    Expression<String>? radioKey,
    Expression<String>? nodeKey,
    Expression<int>? at,
    Expression<Uint8List>? data,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (radioKey != null) 'radio_key': radioKey,
      if (nodeKey != null) 'node_key': nodeKey,
      if (at != null) 'at': at,
      if (data != null) 'data': data,
    });
  }

  TelemetrySamplesCompanion copyWith({
    Value<int>? id,
    Value<String>? radioKey,
    Value<String>? nodeKey,
    Value<int>? at,
    Value<Uint8List>? data,
  }) {
    return TelemetrySamplesCompanion(
      id: id ?? this.id,
      radioKey: radioKey ?? this.radioKey,
      nodeKey: nodeKey ?? this.nodeKey,
      at: at ?? this.at,
      data: data ?? this.data,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (nodeKey.present) {
      map['node_key'] = Variable<String>(nodeKey.value);
    }
    if (at.present) {
      map['at'] = Variable<int>(at.value);
    }
    if (data.present) {
      map['data'] = Variable<Uint8List>(data.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TelemetrySamplesCompanion(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('nodeKey: $nodeKey, ')
          ..write('at: $at, ')
          ..write('data: $data')
          ..write(')'))
        .toString();
  }
}

class $RadioStatsSamplesTable extends RadioStatsSamples
    with TableInfo<$RadioStatsSamplesTable, RadioStatsSample> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RadioStatsSamplesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES radios (public_key)',
    ),
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<int> at = GeneratedColumn<int>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _noiseFloorMeta = const VerificationMeta(
    'noiseFloor',
  );
  @override
  late final GeneratedColumn<int> noiseFloor = GeneratedColumn<int>(
    'noise_floor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastRssiMeta = const VerificationMeta(
    'lastRssi',
  );
  @override
  late final GeneratedColumn<int> lastRssi = GeneratedColumn<int>(
    'last_rssi',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastSnrMeta = const VerificationMeta(
    'lastSnr',
  );
  @override
  late final GeneratedColumn<double> lastSnr = GeneratedColumn<double>(
    'last_snr',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _txAirSecondsMeta = const VerificationMeta(
    'txAirSeconds',
  );
  @override
  late final GeneratedColumn<int> txAirSeconds = GeneratedColumn<int>(
    'tx_air_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rxAirSecondsMeta = const VerificationMeta(
    'rxAirSeconds',
  );
  @override
  late final GeneratedColumn<int> rxAirSeconds = GeneratedColumn<int>(
    'rx_air_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    radioKey,
    at,
    noiseFloor,
    lastRssi,
    lastSnr,
    txAirSeconds,
    rxAirSeconds,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'radio_stats_samples';
  @override
  VerificationContext validateIntegrity(
    Insertable<RadioStatsSample> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    if (data.containsKey('noise_floor')) {
      context.handle(
        _noiseFloorMeta,
        noiseFloor.isAcceptableOrUnknown(data['noise_floor']!, _noiseFloorMeta),
      );
    } else if (isInserting) {
      context.missing(_noiseFloorMeta);
    }
    if (data.containsKey('last_rssi')) {
      context.handle(
        _lastRssiMeta,
        lastRssi.isAcceptableOrUnknown(data['last_rssi']!, _lastRssiMeta),
      );
    } else if (isInserting) {
      context.missing(_lastRssiMeta);
    }
    if (data.containsKey('last_snr')) {
      context.handle(
        _lastSnrMeta,
        lastSnr.isAcceptableOrUnknown(data['last_snr']!, _lastSnrMeta),
      );
    } else if (isInserting) {
      context.missing(_lastSnrMeta);
    }
    if (data.containsKey('tx_air_seconds')) {
      context.handle(
        _txAirSecondsMeta,
        txAirSeconds.isAcceptableOrUnknown(
          data['tx_air_seconds']!,
          _txAirSecondsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_txAirSecondsMeta);
    }
    if (data.containsKey('rx_air_seconds')) {
      context.handle(
        _rxAirSecondsMeta,
        rxAirSeconds.isAcceptableOrUnknown(
          data['rx_air_seconds']!,
          _rxAirSecondsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_rxAirSecondsMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RadioStatsSample map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RadioStatsSample(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}at'],
      )!,
      noiseFloor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}noise_floor'],
      )!,
      lastRssi: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_rssi'],
      )!,
      lastSnr: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}last_snr'],
      )!,
      txAirSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}tx_air_seconds'],
      )!,
      rxAirSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}rx_air_seconds'],
      )!,
    );
  }

  @override
  $RadioStatsSamplesTable createAlias(String alias) {
    return $RadioStatsSamplesTable(attachedDatabase, alias);
  }
}

class RadioStatsSample extends DataClass
    implements Insertable<RadioStatsSample> {
  final int id;
  final String radioKey;

  /// When it was read, Unix milliseconds.
  final int at;

  /// dBm.
  final int noiseFloor;
  final int lastRssi;
  final double lastSnr;
  final int txAirSeconds;
  final int rxAirSeconds;
  const RadioStatsSample({
    required this.id,
    required this.radioKey,
    required this.at,
    required this.noiseFloor,
    required this.lastRssi,
    required this.lastSnr,
    required this.txAirSeconds,
    required this.rxAirSeconds,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['radio_key'] = Variable<String>(radioKey);
    map['at'] = Variable<int>(at);
    map['noise_floor'] = Variable<int>(noiseFloor);
    map['last_rssi'] = Variable<int>(lastRssi);
    map['last_snr'] = Variable<double>(lastSnr);
    map['tx_air_seconds'] = Variable<int>(txAirSeconds);
    map['rx_air_seconds'] = Variable<int>(rxAirSeconds);
    return map;
  }

  RadioStatsSamplesCompanion toCompanion(bool nullToAbsent) {
    return RadioStatsSamplesCompanion(
      id: Value(id),
      radioKey: Value(radioKey),
      at: Value(at),
      noiseFloor: Value(noiseFloor),
      lastRssi: Value(lastRssi),
      lastSnr: Value(lastSnr),
      txAirSeconds: Value(txAirSeconds),
      rxAirSeconds: Value(rxAirSeconds),
    );
  }

  factory RadioStatsSample.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RadioStatsSample(
      id: serializer.fromJson<int>(json['id']),
      radioKey: serializer.fromJson<String>(json['radioKey']),
      at: serializer.fromJson<int>(json['at']),
      noiseFloor: serializer.fromJson<int>(json['noiseFloor']),
      lastRssi: serializer.fromJson<int>(json['lastRssi']),
      lastSnr: serializer.fromJson<double>(json['lastSnr']),
      txAirSeconds: serializer.fromJson<int>(json['txAirSeconds']),
      rxAirSeconds: serializer.fromJson<int>(json['rxAirSeconds']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'radioKey': serializer.toJson<String>(radioKey),
      'at': serializer.toJson<int>(at),
      'noiseFloor': serializer.toJson<int>(noiseFloor),
      'lastRssi': serializer.toJson<int>(lastRssi),
      'lastSnr': serializer.toJson<double>(lastSnr),
      'txAirSeconds': serializer.toJson<int>(txAirSeconds),
      'rxAirSeconds': serializer.toJson<int>(rxAirSeconds),
    };
  }

  RadioStatsSample copyWith({
    int? id,
    String? radioKey,
    int? at,
    int? noiseFloor,
    int? lastRssi,
    double? lastSnr,
    int? txAirSeconds,
    int? rxAirSeconds,
  }) => RadioStatsSample(
    id: id ?? this.id,
    radioKey: radioKey ?? this.radioKey,
    at: at ?? this.at,
    noiseFloor: noiseFloor ?? this.noiseFloor,
    lastRssi: lastRssi ?? this.lastRssi,
    lastSnr: lastSnr ?? this.lastSnr,
    txAirSeconds: txAirSeconds ?? this.txAirSeconds,
    rxAirSeconds: rxAirSeconds ?? this.rxAirSeconds,
  );
  RadioStatsSample copyWithCompanion(RadioStatsSamplesCompanion data) {
    return RadioStatsSample(
      id: data.id.present ? data.id.value : this.id,
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      at: data.at.present ? data.at.value : this.at,
      noiseFloor: data.noiseFloor.present
          ? data.noiseFloor.value
          : this.noiseFloor,
      lastRssi: data.lastRssi.present ? data.lastRssi.value : this.lastRssi,
      lastSnr: data.lastSnr.present ? data.lastSnr.value : this.lastSnr,
      txAirSeconds: data.txAirSeconds.present
          ? data.txAirSeconds.value
          : this.txAirSeconds,
      rxAirSeconds: data.rxAirSeconds.present
          ? data.rxAirSeconds.value
          : this.rxAirSeconds,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RadioStatsSample(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('at: $at, ')
          ..write('noiseFloor: $noiseFloor, ')
          ..write('lastRssi: $lastRssi, ')
          ..write('lastSnr: $lastSnr, ')
          ..write('txAirSeconds: $txAirSeconds, ')
          ..write('rxAirSeconds: $rxAirSeconds')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    radioKey,
    at,
    noiseFloor,
    lastRssi,
    lastSnr,
    txAirSeconds,
    rxAirSeconds,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RadioStatsSample &&
          other.id == this.id &&
          other.radioKey == this.radioKey &&
          other.at == this.at &&
          other.noiseFloor == this.noiseFloor &&
          other.lastRssi == this.lastRssi &&
          other.lastSnr == this.lastSnr &&
          other.txAirSeconds == this.txAirSeconds &&
          other.rxAirSeconds == this.rxAirSeconds);
}

class RadioStatsSamplesCompanion extends UpdateCompanion<RadioStatsSample> {
  final Value<int> id;
  final Value<String> radioKey;
  final Value<int> at;
  final Value<int> noiseFloor;
  final Value<int> lastRssi;
  final Value<double> lastSnr;
  final Value<int> txAirSeconds;
  final Value<int> rxAirSeconds;
  const RadioStatsSamplesCompanion({
    this.id = const Value.absent(),
    this.radioKey = const Value.absent(),
    this.at = const Value.absent(),
    this.noiseFloor = const Value.absent(),
    this.lastRssi = const Value.absent(),
    this.lastSnr = const Value.absent(),
    this.txAirSeconds = const Value.absent(),
    this.rxAirSeconds = const Value.absent(),
  });
  RadioStatsSamplesCompanion.insert({
    this.id = const Value.absent(),
    required String radioKey,
    required int at,
    required int noiseFloor,
    required int lastRssi,
    required double lastSnr,
    required int txAirSeconds,
    required int rxAirSeconds,
  }) : radioKey = Value(radioKey),
       at = Value(at),
       noiseFloor = Value(noiseFloor),
       lastRssi = Value(lastRssi),
       lastSnr = Value(lastSnr),
       txAirSeconds = Value(txAirSeconds),
       rxAirSeconds = Value(rxAirSeconds);
  static Insertable<RadioStatsSample> custom({
    Expression<int>? id,
    Expression<String>? radioKey,
    Expression<int>? at,
    Expression<int>? noiseFloor,
    Expression<int>? lastRssi,
    Expression<double>? lastSnr,
    Expression<int>? txAirSeconds,
    Expression<int>? rxAirSeconds,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (radioKey != null) 'radio_key': radioKey,
      if (at != null) 'at': at,
      if (noiseFloor != null) 'noise_floor': noiseFloor,
      if (lastRssi != null) 'last_rssi': lastRssi,
      if (lastSnr != null) 'last_snr': lastSnr,
      if (txAirSeconds != null) 'tx_air_seconds': txAirSeconds,
      if (rxAirSeconds != null) 'rx_air_seconds': rxAirSeconds,
    });
  }

  RadioStatsSamplesCompanion copyWith({
    Value<int>? id,
    Value<String>? radioKey,
    Value<int>? at,
    Value<int>? noiseFloor,
    Value<int>? lastRssi,
    Value<double>? lastSnr,
    Value<int>? txAirSeconds,
    Value<int>? rxAirSeconds,
  }) {
    return RadioStatsSamplesCompanion(
      id: id ?? this.id,
      radioKey: radioKey ?? this.radioKey,
      at: at ?? this.at,
      noiseFloor: noiseFloor ?? this.noiseFloor,
      lastRssi: lastRssi ?? this.lastRssi,
      lastSnr: lastSnr ?? this.lastSnr,
      txAirSeconds: txAirSeconds ?? this.txAirSeconds,
      rxAirSeconds: rxAirSeconds ?? this.rxAirSeconds,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (at.present) {
      map['at'] = Variable<int>(at.value);
    }
    if (noiseFloor.present) {
      map['noise_floor'] = Variable<int>(noiseFloor.value);
    }
    if (lastRssi.present) {
      map['last_rssi'] = Variable<int>(lastRssi.value);
    }
    if (lastSnr.present) {
      map['last_snr'] = Variable<double>(lastSnr.value);
    }
    if (txAirSeconds.present) {
      map['tx_air_seconds'] = Variable<int>(txAirSeconds.value);
    }
    if (rxAirSeconds.present) {
      map['rx_air_seconds'] = Variable<int>(rxAirSeconds.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RadioStatsSamplesCompanion(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('at: $at, ')
          ..write('noiseFloor: $noiseFloor, ')
          ..write('lastRssi: $lastRssi, ')
          ..write('lastSnr: $lastSnr, ')
          ..write('txAirSeconds: $txAirSeconds, ')
          ..write('rxAirSeconds: $rxAirSeconds')
          ..write(')'))
        .toString();
  }
}

class $TracksTable extends Tracks with TableInfo<$TracksTable, Track> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TracksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<int> startedAt = GeneratedColumn<int>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endedAtMeta = const VerificationMeta(
    'endedAt',
  );
  @override
  late final GeneratedColumn<int> endedAt = GeneratedColumn<int>(
    'ended_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, startedAt, endedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'tracks';
  @override
  VerificationContext validateIntegrity(
    Insertable<Track> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('ended_at')) {
      context.handle(
        _endedAtMeta,
        endedAt.isAcceptableOrUnknown(data['ended_at']!, _endedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Track map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Track(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}started_at'],
      )!,
      endedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ended_at'],
      ),
    );
  }

  @override
  $TracksTable createAlias(String alias) {
    return $TracksTable(attachedDatabase, alias);
  }
}

class Track extends DataClass implements Insertable<Track> {
  final int id;
  final String name;

  /// Unix milliseconds.
  final int startedAt;
  final int? endedAt;
  const Track({
    required this.id,
    required this.name,
    required this.startedAt,
    this.endedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['name'] = Variable<String>(name);
    map['started_at'] = Variable<int>(startedAt);
    if (!nullToAbsent || endedAt != null) {
      map['ended_at'] = Variable<int>(endedAt);
    }
    return map;
  }

  TracksCompanion toCompanion(bool nullToAbsent) {
    return TracksCompanion(
      id: Value(id),
      name: Value(name),
      startedAt: Value(startedAt),
      endedAt: endedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(endedAt),
    );
  }

  factory Track.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Track(
      id: serializer.fromJson<int>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      startedAt: serializer.fromJson<int>(json['startedAt']),
      endedAt: serializer.fromJson<int?>(json['endedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'name': serializer.toJson<String>(name),
      'startedAt': serializer.toJson<int>(startedAt),
      'endedAt': serializer.toJson<int?>(endedAt),
    };
  }

  Track copyWith({
    int? id,
    String? name,
    int? startedAt,
    Value<int?> endedAt = const Value.absent(),
  }) => Track(
    id: id ?? this.id,
    name: name ?? this.name,
    startedAt: startedAt ?? this.startedAt,
    endedAt: endedAt.present ? endedAt.value : this.endedAt,
  );
  Track copyWithCompanion(TracksCompanion data) {
    return Track(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      endedAt: data.endedAt.present ? data.endedAt.value : this.endedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Track(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('startedAt: $startedAt, ')
          ..write('endedAt: $endedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, startedAt, endedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Track &&
          other.id == this.id &&
          other.name == this.name &&
          other.startedAt == this.startedAt &&
          other.endedAt == this.endedAt);
}

class TracksCompanion extends UpdateCompanion<Track> {
  final Value<int> id;
  final Value<String> name;
  final Value<int> startedAt;
  final Value<int?> endedAt;
  const TracksCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.endedAt = const Value.absent(),
  });
  TracksCompanion.insert({
    this.id = const Value.absent(),
    required String name,
    required int startedAt,
    this.endedAt = const Value.absent(),
  }) : name = Value(name),
       startedAt = Value(startedAt);
  static Insertable<Track> custom({
    Expression<int>? id,
    Expression<String>? name,
    Expression<int>? startedAt,
    Expression<int>? endedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (startedAt != null) 'started_at': startedAt,
      if (endedAt != null) 'ended_at': endedAt,
    });
  }

  TracksCompanion copyWith({
    Value<int>? id,
    Value<String>? name,
    Value<int>? startedAt,
    Value<int?>? endedAt,
  }) {
    return TracksCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<int>(startedAt.value);
    }
    if (endedAt.present) {
      map['ended_at'] = Variable<int>(endedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TracksCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('startedAt: $startedAt, ')
          ..write('endedAt: $endedAt')
          ..write(')'))
        .toString();
  }
}

class $TrackPointsTable extends TrackPoints
    with TableInfo<$TrackPointsTable, TrackPoint> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TrackPointsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _trackMeta = const VerificationMeta('track');
  @override
  late final GeneratedColumn<int> track = GeneratedColumn<int>(
    'track',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES tracks (id)',
    ),
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<int> at = GeneratedColumn<int>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _latitudeMeta = const VerificationMeta(
    'latitude',
  );
  @override
  late final GeneratedColumn<double> latitude = GeneratedColumn<double>(
    'latitude',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _longitudeMeta = const VerificationMeta(
    'longitude',
  );
  @override
  late final GeneratedColumn<double> longitude = GeneratedColumn<double>(
    'longitude',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _altitudeMeta = const VerificationMeta(
    'altitude',
  );
  @override
  late final GeneratedColumn<double> altitude = GeneratedColumn<double>(
    'altitude',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    track,
    at,
    latitude,
    longitude,
    altitude,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'track_points';
  @override
  VerificationContext validateIntegrity(
    Insertable<TrackPoint> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('track')) {
      context.handle(
        _trackMeta,
        track.isAcceptableOrUnknown(data['track']!, _trackMeta),
      );
    } else if (isInserting) {
      context.missing(_trackMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    if (data.containsKey('latitude')) {
      context.handle(
        _latitudeMeta,
        latitude.isAcceptableOrUnknown(data['latitude']!, _latitudeMeta),
      );
    } else if (isInserting) {
      context.missing(_latitudeMeta);
    }
    if (data.containsKey('longitude')) {
      context.handle(
        _longitudeMeta,
        longitude.isAcceptableOrUnknown(data['longitude']!, _longitudeMeta),
      );
    } else if (isInserting) {
      context.missing(_longitudeMeta);
    }
    if (data.containsKey('altitude')) {
      context.handle(
        _altitudeMeta,
        altitude.isAcceptableOrUnknown(data['altitude']!, _altitudeMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TrackPoint map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TrackPoint(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      track: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}track'],
      )!,
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}at'],
      )!,
      latitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}latitude'],
      )!,
      longitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}longitude'],
      )!,
      altitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}altitude'],
      ),
    );
  }

  @override
  $TrackPointsTable createAlias(String alias) {
    return $TrackPointsTable(attachedDatabase, alias);
  }
}

class TrackPoint extends DataClass implements Insertable<TrackPoint> {
  final int id;
  final int track;

  /// Unix milliseconds.
  final int at;
  final double latitude;
  final double longitude;

  /// Metres above sea level, when the phone knows.
  final double? altitude;
  const TrackPoint({
    required this.id,
    required this.track,
    required this.at,
    required this.latitude,
    required this.longitude,
    this.altitude,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['track'] = Variable<int>(track);
    map['at'] = Variable<int>(at);
    map['latitude'] = Variable<double>(latitude);
    map['longitude'] = Variable<double>(longitude);
    if (!nullToAbsent || altitude != null) {
      map['altitude'] = Variable<double>(altitude);
    }
    return map;
  }

  TrackPointsCompanion toCompanion(bool nullToAbsent) {
    return TrackPointsCompanion(
      id: Value(id),
      track: Value(track),
      at: Value(at),
      latitude: Value(latitude),
      longitude: Value(longitude),
      altitude: altitude == null && nullToAbsent
          ? const Value.absent()
          : Value(altitude),
    );
  }

  factory TrackPoint.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TrackPoint(
      id: serializer.fromJson<int>(json['id']),
      track: serializer.fromJson<int>(json['track']),
      at: serializer.fromJson<int>(json['at']),
      latitude: serializer.fromJson<double>(json['latitude']),
      longitude: serializer.fromJson<double>(json['longitude']),
      altitude: serializer.fromJson<double?>(json['altitude']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'track': serializer.toJson<int>(track),
      'at': serializer.toJson<int>(at),
      'latitude': serializer.toJson<double>(latitude),
      'longitude': serializer.toJson<double>(longitude),
      'altitude': serializer.toJson<double?>(altitude),
    };
  }

  TrackPoint copyWith({
    int? id,
    int? track,
    int? at,
    double? latitude,
    double? longitude,
    Value<double?> altitude = const Value.absent(),
  }) => TrackPoint(
    id: id ?? this.id,
    track: track ?? this.track,
    at: at ?? this.at,
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
    altitude: altitude.present ? altitude.value : this.altitude,
  );
  TrackPoint copyWithCompanion(TrackPointsCompanion data) {
    return TrackPoint(
      id: data.id.present ? data.id.value : this.id,
      track: data.track.present ? data.track.value : this.track,
      at: data.at.present ? data.at.value : this.at,
      latitude: data.latitude.present ? data.latitude.value : this.latitude,
      longitude: data.longitude.present ? data.longitude.value : this.longitude,
      altitude: data.altitude.present ? data.altitude.value : this.altitude,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TrackPoint(')
          ..write('id: $id, ')
          ..write('track: $track, ')
          ..write('at: $at, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('altitude: $altitude')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, track, at, latitude, longitude, altitude);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TrackPoint &&
          other.id == this.id &&
          other.track == this.track &&
          other.at == this.at &&
          other.latitude == this.latitude &&
          other.longitude == this.longitude &&
          other.altitude == this.altitude);
}

class TrackPointsCompanion extends UpdateCompanion<TrackPoint> {
  final Value<int> id;
  final Value<int> track;
  final Value<int> at;
  final Value<double> latitude;
  final Value<double> longitude;
  final Value<double?> altitude;
  const TrackPointsCompanion({
    this.id = const Value.absent(),
    this.track = const Value.absent(),
    this.at = const Value.absent(),
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
    this.altitude = const Value.absent(),
  });
  TrackPointsCompanion.insert({
    this.id = const Value.absent(),
    required int track,
    required int at,
    required double latitude,
    required double longitude,
    this.altitude = const Value.absent(),
  }) : track = Value(track),
       at = Value(at),
       latitude = Value(latitude),
       longitude = Value(longitude);
  static Insertable<TrackPoint> custom({
    Expression<int>? id,
    Expression<int>? track,
    Expression<int>? at,
    Expression<double>? latitude,
    Expression<double>? longitude,
    Expression<double>? altitude,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (track != null) 'track': track,
      if (at != null) 'at': at,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (altitude != null) 'altitude': altitude,
    });
  }

  TrackPointsCompanion copyWith({
    Value<int>? id,
    Value<int>? track,
    Value<int>? at,
    Value<double>? latitude,
    Value<double>? longitude,
    Value<double?>? altitude,
  }) {
    return TrackPointsCompanion(
      id: id ?? this.id,
      track: track ?? this.track,
      at: at ?? this.at,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      altitude: altitude ?? this.altitude,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (track.present) {
      map['track'] = Variable<int>(track.value);
    }
    if (at.present) {
      map['at'] = Variable<int>(at.value);
    }
    if (latitude.present) {
      map['latitude'] = Variable<double>(latitude.value);
    }
    if (longitude.present) {
      map['longitude'] = Variable<double>(longitude.value);
    }
    if (altitude.present) {
      map['altitude'] = Variable<double>(altitude.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TrackPointsCompanion(')
          ..write('id: $id, ')
          ..write('track: $track, ')
          ..write('at: $at, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('altitude: $altitude')
          ..write(')'))
        .toString();
  }
}

class $WardrivesTable extends Wardrives
    with TableInfo<$WardrivesTable, WardriveRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WardrivesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<int> startedAt = GeneratedColumn<int>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endedAtMeta = const VerificationMeta(
    'endedAt',
  );
  @override
  late final GeneratedColumn<int> endedAt = GeneratedColumn<int>(
    'ended_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, startedAt, endedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'wardrives';
  @override
  VerificationContext validateIntegrity(
    Insertable<WardriveRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('ended_at')) {
      context.handle(
        _endedAtMeta,
        endedAt.isAcceptableOrUnknown(data['ended_at']!, _endedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WardriveRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WardriveRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}started_at'],
      )!,
      endedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ended_at'],
      ),
    );
  }

  @override
  $WardrivesTable createAlias(String alias) {
    return $WardrivesTable(attachedDatabase, alias);
  }
}

class WardriveRow extends DataClass implements Insertable<WardriveRow> {
  final int id;
  final String name;

  /// Unix milliseconds.
  final int startedAt;
  final int? endedAt;
  const WardriveRow({
    required this.id,
    required this.name,
    required this.startedAt,
    this.endedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['name'] = Variable<String>(name);
    map['started_at'] = Variable<int>(startedAt);
    if (!nullToAbsent || endedAt != null) {
      map['ended_at'] = Variable<int>(endedAt);
    }
    return map;
  }

  WardrivesCompanion toCompanion(bool nullToAbsent) {
    return WardrivesCompanion(
      id: Value(id),
      name: Value(name),
      startedAt: Value(startedAt),
      endedAt: endedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(endedAt),
    );
  }

  factory WardriveRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WardriveRow(
      id: serializer.fromJson<int>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      startedAt: serializer.fromJson<int>(json['startedAt']),
      endedAt: serializer.fromJson<int?>(json['endedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'name': serializer.toJson<String>(name),
      'startedAt': serializer.toJson<int>(startedAt),
      'endedAt': serializer.toJson<int?>(endedAt),
    };
  }

  WardriveRow copyWith({
    int? id,
    String? name,
    int? startedAt,
    Value<int?> endedAt = const Value.absent(),
  }) => WardriveRow(
    id: id ?? this.id,
    name: name ?? this.name,
    startedAt: startedAt ?? this.startedAt,
    endedAt: endedAt.present ? endedAt.value : this.endedAt,
  );
  WardriveRow copyWithCompanion(WardrivesCompanion data) {
    return WardriveRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      endedAt: data.endedAt.present ? data.endedAt.value : this.endedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WardriveRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('startedAt: $startedAt, ')
          ..write('endedAt: $endedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, startedAt, endedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WardriveRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.startedAt == this.startedAt &&
          other.endedAt == this.endedAt);
}

class WardrivesCompanion extends UpdateCompanion<WardriveRow> {
  final Value<int> id;
  final Value<String> name;
  final Value<int> startedAt;
  final Value<int?> endedAt;
  const WardrivesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.endedAt = const Value.absent(),
  });
  WardrivesCompanion.insert({
    this.id = const Value.absent(),
    required String name,
    required int startedAt,
    this.endedAt = const Value.absent(),
  }) : name = Value(name),
       startedAt = Value(startedAt);
  static Insertable<WardriveRow> custom({
    Expression<int>? id,
    Expression<String>? name,
    Expression<int>? startedAt,
    Expression<int>? endedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (startedAt != null) 'started_at': startedAt,
      if (endedAt != null) 'ended_at': endedAt,
    });
  }

  WardrivesCompanion copyWith({
    Value<int>? id,
    Value<String>? name,
    Value<int>? startedAt,
    Value<int?>? endedAt,
  }) {
    return WardrivesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<int>(startedAt.value);
    }
    if (endedAt.present) {
      map['ended_at'] = Variable<int>(endedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WardrivesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('startedAt: $startedAt, ')
          ..write('endedAt: $endedAt')
          ..write(')'))
        .toString();
  }
}

class $WardrivePingsTable extends WardrivePings
    with TableInfo<$WardrivePingsTable, WardrivePing> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WardrivePingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _driveMeta = const VerificationMeta('drive');
  @override
  late final GeneratedColumn<int> drive = GeneratedColumn<int>(
    'drive',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES wardrives (id)',
    ),
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<int> at = GeneratedColumn<int>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _latitudeMeta = const VerificationMeta(
    'latitude',
  );
  @override
  late final GeneratedColumn<double> latitude = GeneratedColumn<double>(
    'latitude',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _longitudeMeta = const VerificationMeta(
    'longitude',
  );
  @override
  late final GeneratedColumn<double> longitude = GeneratedColumn<double>(
    'longitude',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, drive, at, latitude, longitude];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'wardrive_pings';
  @override
  VerificationContext validateIntegrity(
    Insertable<WardrivePing> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('drive')) {
      context.handle(
        _driveMeta,
        drive.isAcceptableOrUnknown(data['drive']!, _driveMeta),
      );
    } else if (isInserting) {
      context.missing(_driveMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    if (data.containsKey('latitude')) {
      context.handle(
        _latitudeMeta,
        latitude.isAcceptableOrUnknown(data['latitude']!, _latitudeMeta),
      );
    } else if (isInserting) {
      context.missing(_latitudeMeta);
    }
    if (data.containsKey('longitude')) {
      context.handle(
        _longitudeMeta,
        longitude.isAcceptableOrUnknown(data['longitude']!, _longitudeMeta),
      );
    } else if (isInserting) {
      context.missing(_longitudeMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WardrivePing map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WardrivePing(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      drive: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}drive'],
      )!,
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}at'],
      )!,
      latitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}latitude'],
      )!,
      longitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}longitude'],
      )!,
    );
  }

  @override
  $WardrivePingsTable createAlias(String alias) {
    return $WardrivePingsTable(attachedDatabase, alias);
  }
}

class WardrivePing extends DataClass implements Insertable<WardrivePing> {
  final int id;
  final int drive;

  /// Unix milliseconds.
  final int at;
  final double latitude;
  final double longitude;
  const WardrivePing({
    required this.id,
    required this.drive,
    required this.at,
    required this.latitude,
    required this.longitude,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['drive'] = Variable<int>(drive);
    map['at'] = Variable<int>(at);
    map['latitude'] = Variable<double>(latitude);
    map['longitude'] = Variable<double>(longitude);
    return map;
  }

  WardrivePingsCompanion toCompanion(bool nullToAbsent) {
    return WardrivePingsCompanion(
      id: Value(id),
      drive: Value(drive),
      at: Value(at),
      latitude: Value(latitude),
      longitude: Value(longitude),
    );
  }

  factory WardrivePing.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WardrivePing(
      id: serializer.fromJson<int>(json['id']),
      drive: serializer.fromJson<int>(json['drive']),
      at: serializer.fromJson<int>(json['at']),
      latitude: serializer.fromJson<double>(json['latitude']),
      longitude: serializer.fromJson<double>(json['longitude']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'drive': serializer.toJson<int>(drive),
      'at': serializer.toJson<int>(at),
      'latitude': serializer.toJson<double>(latitude),
      'longitude': serializer.toJson<double>(longitude),
    };
  }

  WardrivePing copyWith({
    int? id,
    int? drive,
    int? at,
    double? latitude,
    double? longitude,
  }) => WardrivePing(
    id: id ?? this.id,
    drive: drive ?? this.drive,
    at: at ?? this.at,
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
  );
  WardrivePing copyWithCompanion(WardrivePingsCompanion data) {
    return WardrivePing(
      id: data.id.present ? data.id.value : this.id,
      drive: data.drive.present ? data.drive.value : this.drive,
      at: data.at.present ? data.at.value : this.at,
      latitude: data.latitude.present ? data.latitude.value : this.latitude,
      longitude: data.longitude.present ? data.longitude.value : this.longitude,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WardrivePing(')
          ..write('id: $id, ')
          ..write('drive: $drive, ')
          ..write('at: $at, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, drive, at, latitude, longitude);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WardrivePing &&
          other.id == this.id &&
          other.drive == this.drive &&
          other.at == this.at &&
          other.latitude == this.latitude &&
          other.longitude == this.longitude);
}

class WardrivePingsCompanion extends UpdateCompanion<WardrivePing> {
  final Value<int> id;
  final Value<int> drive;
  final Value<int> at;
  final Value<double> latitude;
  final Value<double> longitude;
  const WardrivePingsCompanion({
    this.id = const Value.absent(),
    this.drive = const Value.absent(),
    this.at = const Value.absent(),
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
  });
  WardrivePingsCompanion.insert({
    this.id = const Value.absent(),
    required int drive,
    required int at,
    required double latitude,
    required double longitude,
  }) : drive = Value(drive),
       at = Value(at),
       latitude = Value(latitude),
       longitude = Value(longitude);
  static Insertable<WardrivePing> custom({
    Expression<int>? id,
    Expression<int>? drive,
    Expression<int>? at,
    Expression<double>? latitude,
    Expression<double>? longitude,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (drive != null) 'drive': drive,
      if (at != null) 'at': at,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
    });
  }

  WardrivePingsCompanion copyWith({
    Value<int>? id,
    Value<int>? drive,
    Value<int>? at,
    Value<double>? latitude,
    Value<double>? longitude,
  }) {
    return WardrivePingsCompanion(
      id: id ?? this.id,
      drive: drive ?? this.drive,
      at: at ?? this.at,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (drive.present) {
      map['drive'] = Variable<int>(drive.value);
    }
    if (at.present) {
      map['at'] = Variable<int>(at.value);
    }
    if (latitude.present) {
      map['latitude'] = Variable<double>(latitude.value);
    }
    if (longitude.present) {
      map['longitude'] = Variable<double>(longitude.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WardrivePingsCompanion(')
          ..write('id: $id, ')
          ..write('drive: $drive, ')
          ..write('at: $at, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude')
          ..write(')'))
        .toString();
  }
}

class $WardriveHitsTable extends WardriveHits
    with TableInfo<$WardriveHitsTable, WardriveHit> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WardriveHitsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _pingMeta = const VerificationMeta('ping');
  @override
  late final GeneratedColumn<int> ping = GeneratedColumn<int>(
    'ping',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES wardrive_pings (id)',
    ),
  );
  static const VerificationMeta _repeaterKeyMeta = const VerificationMeta(
    'repeaterKey',
  );
  @override
  late final GeneratedColumn<String> repeaterKey = GeneratedColumn<String>(
    'repeater_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _heardUsMeta = const VerificationMeta(
    'heardUs',
  );
  @override
  late final GeneratedColumn<double> heardUs = GeneratedColumn<double>(
    'heard_us',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _weHeardMeta = const VerificationMeta(
    'weHeard',
  );
  @override
  late final GeneratedColumn<double> weHeard = GeneratedColumn<double>(
    'we_heard',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rssiMeta = const VerificationMeta('rssi');
  @override
  late final GeneratedColumn<int> rssi = GeneratedColumn<int>(
    'rssi',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    ping,
    repeaterKey,
    heardUs,
    weHeard,
    rssi,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'wardrive_hits';
  @override
  VerificationContext validateIntegrity(
    Insertable<WardriveHit> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('ping')) {
      context.handle(
        _pingMeta,
        ping.isAcceptableOrUnknown(data['ping']!, _pingMeta),
      );
    } else if (isInserting) {
      context.missing(_pingMeta);
    }
    if (data.containsKey('repeater_key')) {
      context.handle(
        _repeaterKeyMeta,
        repeaterKey.isAcceptableOrUnknown(
          data['repeater_key']!,
          _repeaterKeyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_repeaterKeyMeta);
    }
    if (data.containsKey('heard_us')) {
      context.handle(
        _heardUsMeta,
        heardUs.isAcceptableOrUnknown(data['heard_us']!, _heardUsMeta),
      );
    } else if (isInserting) {
      context.missing(_heardUsMeta);
    }
    if (data.containsKey('we_heard')) {
      context.handle(
        _weHeardMeta,
        weHeard.isAcceptableOrUnknown(data['we_heard']!, _weHeardMeta),
      );
    } else if (isInserting) {
      context.missing(_weHeardMeta);
    }
    if (data.containsKey('rssi')) {
      context.handle(
        _rssiMeta,
        rssi.isAcceptableOrUnknown(data['rssi']!, _rssiMeta),
      );
    } else if (isInserting) {
      context.missing(_rssiMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WardriveHit map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WardriveHit(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      ping: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ping'],
      )!,
      repeaterKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repeater_key'],
      )!,
      heardUs: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}heard_us'],
      )!,
      weHeard: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}we_heard'],
      )!,
      rssi: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}rssi'],
      )!,
    );
  }

  @override
  $WardriveHitsTable createAlias(String alias) {
    return $WardriveHitsTable(attachedDatabase, alias);
  }
}

class WardriveHit extends DataClass implements Insertable<WardriveHit> {
  final int id;
  final int ping;
  final String repeaterKey;

  /// dB: how well the repeater heard us, and we heard it.
  final double heardUs;
  final double weHeard;
  final int rssi;
  const WardriveHit({
    required this.id,
    required this.ping,
    required this.repeaterKey,
    required this.heardUs,
    required this.weHeard,
    required this.rssi,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['ping'] = Variable<int>(ping);
    map['repeater_key'] = Variable<String>(repeaterKey);
    map['heard_us'] = Variable<double>(heardUs);
    map['we_heard'] = Variable<double>(weHeard);
    map['rssi'] = Variable<int>(rssi);
    return map;
  }

  WardriveHitsCompanion toCompanion(bool nullToAbsent) {
    return WardriveHitsCompanion(
      id: Value(id),
      ping: Value(ping),
      repeaterKey: Value(repeaterKey),
      heardUs: Value(heardUs),
      weHeard: Value(weHeard),
      rssi: Value(rssi),
    );
  }

  factory WardriveHit.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WardriveHit(
      id: serializer.fromJson<int>(json['id']),
      ping: serializer.fromJson<int>(json['ping']),
      repeaterKey: serializer.fromJson<String>(json['repeaterKey']),
      heardUs: serializer.fromJson<double>(json['heardUs']),
      weHeard: serializer.fromJson<double>(json['weHeard']),
      rssi: serializer.fromJson<int>(json['rssi']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'ping': serializer.toJson<int>(ping),
      'repeaterKey': serializer.toJson<String>(repeaterKey),
      'heardUs': serializer.toJson<double>(heardUs),
      'weHeard': serializer.toJson<double>(weHeard),
      'rssi': serializer.toJson<int>(rssi),
    };
  }

  WardriveHit copyWith({
    int? id,
    int? ping,
    String? repeaterKey,
    double? heardUs,
    double? weHeard,
    int? rssi,
  }) => WardriveHit(
    id: id ?? this.id,
    ping: ping ?? this.ping,
    repeaterKey: repeaterKey ?? this.repeaterKey,
    heardUs: heardUs ?? this.heardUs,
    weHeard: weHeard ?? this.weHeard,
    rssi: rssi ?? this.rssi,
  );
  WardriveHit copyWithCompanion(WardriveHitsCompanion data) {
    return WardriveHit(
      id: data.id.present ? data.id.value : this.id,
      ping: data.ping.present ? data.ping.value : this.ping,
      repeaterKey: data.repeaterKey.present
          ? data.repeaterKey.value
          : this.repeaterKey,
      heardUs: data.heardUs.present ? data.heardUs.value : this.heardUs,
      weHeard: data.weHeard.present ? data.weHeard.value : this.weHeard,
      rssi: data.rssi.present ? data.rssi.value : this.rssi,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WardriveHit(')
          ..write('id: $id, ')
          ..write('ping: $ping, ')
          ..write('repeaterKey: $repeaterKey, ')
          ..write('heardUs: $heardUs, ')
          ..write('weHeard: $weHeard, ')
          ..write('rssi: $rssi')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, ping, repeaterKey, heardUs, weHeard, rssi);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WardriveHit &&
          other.id == this.id &&
          other.ping == this.ping &&
          other.repeaterKey == this.repeaterKey &&
          other.heardUs == this.heardUs &&
          other.weHeard == this.weHeard &&
          other.rssi == this.rssi);
}

class WardriveHitsCompanion extends UpdateCompanion<WardriveHit> {
  final Value<int> id;
  final Value<int> ping;
  final Value<String> repeaterKey;
  final Value<double> heardUs;
  final Value<double> weHeard;
  final Value<int> rssi;
  const WardriveHitsCompanion({
    this.id = const Value.absent(),
    this.ping = const Value.absent(),
    this.repeaterKey = const Value.absent(),
    this.heardUs = const Value.absent(),
    this.weHeard = const Value.absent(),
    this.rssi = const Value.absent(),
  });
  WardriveHitsCompanion.insert({
    this.id = const Value.absent(),
    required int ping,
    required String repeaterKey,
    required double heardUs,
    required double weHeard,
    required int rssi,
  }) : ping = Value(ping),
       repeaterKey = Value(repeaterKey),
       heardUs = Value(heardUs),
       weHeard = Value(weHeard),
       rssi = Value(rssi);
  static Insertable<WardriveHit> custom({
    Expression<int>? id,
    Expression<int>? ping,
    Expression<String>? repeaterKey,
    Expression<double>? heardUs,
    Expression<double>? weHeard,
    Expression<int>? rssi,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (ping != null) 'ping': ping,
      if (repeaterKey != null) 'repeater_key': repeaterKey,
      if (heardUs != null) 'heard_us': heardUs,
      if (weHeard != null) 'we_heard': weHeard,
      if (rssi != null) 'rssi': rssi,
    });
  }

  WardriveHitsCompanion copyWith({
    Value<int>? id,
    Value<int>? ping,
    Value<String>? repeaterKey,
    Value<double>? heardUs,
    Value<double>? weHeard,
    Value<int>? rssi,
  }) {
    return WardriveHitsCompanion(
      id: id ?? this.id,
      ping: ping ?? this.ping,
      repeaterKey: repeaterKey ?? this.repeaterKey,
      heardUs: heardUs ?? this.heardUs,
      weHeard: weHeard ?? this.weHeard,
      rssi: rssi ?? this.rssi,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (ping.present) {
      map['ping'] = Variable<int>(ping.value);
    }
    if (repeaterKey.present) {
      map['repeater_key'] = Variable<String>(repeaterKey.value);
    }
    if (heardUs.present) {
      map['heard_us'] = Variable<double>(heardUs.value);
    }
    if (weHeard.present) {
      map['we_heard'] = Variable<double>(weHeard.value);
    }
    if (rssi.present) {
      map['rssi'] = Variable<int>(rssi.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WardriveHitsCompanion(')
          ..write('id: $id, ')
          ..write('ping: $ping, ')
          ..write('repeaterKey: $repeaterKey, ')
          ..write('heardUs: $heardUs, ')
          ..write('weHeard: $weHeard, ')
          ..write('rssi: $rssi')
          ..write(')'))
        .toString();
  }
}

class $HeardPathsTable extends HeardPaths
    with TableInfo<$HeardPathsTable, HeardPathRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HeardPathsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hopsMeta = const VerificationMeta('hops');
  @override
  late final GeneratedColumn<String> hops = GeneratedColumn<String>(
    'hops',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hashBytesMeta = const VerificationMeta(
    'hashBytes',
  );
  @override
  late final GeneratedColumn<int> hashBytes = GeneratedColumn<int>(
    'hash_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _countMeta = const VerificationMeta('count');
  @override
  late final GeneratedColumn<int> count = GeneratedColumn<int>(
    'count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastSnrMeta = const VerificationMeta(
    'lastSnr',
  );
  @override
  late final GeneratedColumn<double> lastSnr = GeneratedColumn<double>(
    'last_snr',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastAtMeta = const VerificationMeta('lastAt');
  @override
  late final GeneratedColumn<int> lastAt = GeneratedColumn<int>(
    'last_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    radioKey,
    hops,
    hashBytes,
    count,
    lastSnr,
    lastAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'heard_paths';
  @override
  VerificationContext validateIntegrity(
    Insertable<HeardPathRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('hops')) {
      context.handle(
        _hopsMeta,
        hops.isAcceptableOrUnknown(data['hops']!, _hopsMeta),
      );
    } else if (isInserting) {
      context.missing(_hopsMeta);
    }
    if (data.containsKey('hash_bytes')) {
      context.handle(
        _hashBytesMeta,
        hashBytes.isAcceptableOrUnknown(data['hash_bytes']!, _hashBytesMeta),
      );
    } else if (isInserting) {
      context.missing(_hashBytesMeta);
    }
    if (data.containsKey('count')) {
      context.handle(
        _countMeta,
        count.isAcceptableOrUnknown(data['count']!, _countMeta),
      );
    } else if (isInserting) {
      context.missing(_countMeta);
    }
    if (data.containsKey('last_snr')) {
      context.handle(
        _lastSnrMeta,
        lastSnr.isAcceptableOrUnknown(data['last_snr']!, _lastSnrMeta),
      );
    }
    if (data.containsKey('last_at')) {
      context.handle(
        _lastAtMeta,
        lastAt.isAcceptableOrUnknown(data['last_at']!, _lastAtMeta),
      );
    } else if (isInserting) {
      context.missing(_lastAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {radioKey, hops},
  ];
  @override
  HeardPathRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HeardPathRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      hops: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}hops'],
      )!,
      hashBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}hash_bytes'],
      )!,
      count: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}count'],
      )!,
      lastSnr: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}last_snr'],
      ),
      lastAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_at'],
      )!,
    );
  }

  @override
  $HeardPathsTable createAlias(String alias) {
    return $HeardPathsTable(attachedDatabase, alias);
  }
}

class HeardPathRow extends DataClass implements Insertable<HeardPathRow> {
  final int id;
  final String radioKey;

  /// Hop hashes in hex, oldest first, joined by '>'.
  final String hops;
  final int hashBytes;
  final int count;

  /// The last hop's SNR the last time it was heard, in dB.
  final double? lastSnr;

  /// Unix milliseconds.
  final int lastAt;
  const HeardPathRow({
    required this.id,
    required this.radioKey,
    required this.hops,
    required this.hashBytes,
    required this.count,
    this.lastSnr,
    required this.lastAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['radio_key'] = Variable<String>(radioKey);
    map['hops'] = Variable<String>(hops);
    map['hash_bytes'] = Variable<int>(hashBytes);
    map['count'] = Variable<int>(count);
    if (!nullToAbsent || lastSnr != null) {
      map['last_snr'] = Variable<double>(lastSnr);
    }
    map['last_at'] = Variable<int>(lastAt);
    return map;
  }

  HeardPathsCompanion toCompanion(bool nullToAbsent) {
    return HeardPathsCompanion(
      id: Value(id),
      radioKey: Value(radioKey),
      hops: Value(hops),
      hashBytes: Value(hashBytes),
      count: Value(count),
      lastSnr: lastSnr == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSnr),
      lastAt: Value(lastAt),
    );
  }

  factory HeardPathRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HeardPathRow(
      id: serializer.fromJson<int>(json['id']),
      radioKey: serializer.fromJson<String>(json['radioKey']),
      hops: serializer.fromJson<String>(json['hops']),
      hashBytes: serializer.fromJson<int>(json['hashBytes']),
      count: serializer.fromJson<int>(json['count']),
      lastSnr: serializer.fromJson<double?>(json['lastSnr']),
      lastAt: serializer.fromJson<int>(json['lastAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'radioKey': serializer.toJson<String>(radioKey),
      'hops': serializer.toJson<String>(hops),
      'hashBytes': serializer.toJson<int>(hashBytes),
      'count': serializer.toJson<int>(count),
      'lastSnr': serializer.toJson<double?>(lastSnr),
      'lastAt': serializer.toJson<int>(lastAt),
    };
  }

  HeardPathRow copyWith({
    int? id,
    String? radioKey,
    String? hops,
    int? hashBytes,
    int? count,
    Value<double?> lastSnr = const Value.absent(),
    int? lastAt,
  }) => HeardPathRow(
    id: id ?? this.id,
    radioKey: radioKey ?? this.radioKey,
    hops: hops ?? this.hops,
    hashBytes: hashBytes ?? this.hashBytes,
    count: count ?? this.count,
    lastSnr: lastSnr.present ? lastSnr.value : this.lastSnr,
    lastAt: lastAt ?? this.lastAt,
  );
  HeardPathRow copyWithCompanion(HeardPathsCompanion data) {
    return HeardPathRow(
      id: data.id.present ? data.id.value : this.id,
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      hops: data.hops.present ? data.hops.value : this.hops,
      hashBytes: data.hashBytes.present ? data.hashBytes.value : this.hashBytes,
      count: data.count.present ? data.count.value : this.count,
      lastSnr: data.lastSnr.present ? data.lastSnr.value : this.lastSnr,
      lastAt: data.lastAt.present ? data.lastAt.value : this.lastAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HeardPathRow(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('hops: $hops, ')
          ..write('hashBytes: $hashBytes, ')
          ..write('count: $count, ')
          ..write('lastSnr: $lastSnr, ')
          ..write('lastAt: $lastAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, radioKey, hops, hashBytes, count, lastSnr, lastAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HeardPathRow &&
          other.id == this.id &&
          other.radioKey == this.radioKey &&
          other.hops == this.hops &&
          other.hashBytes == this.hashBytes &&
          other.count == this.count &&
          other.lastSnr == this.lastSnr &&
          other.lastAt == this.lastAt);
}

class HeardPathsCompanion extends UpdateCompanion<HeardPathRow> {
  final Value<int> id;
  final Value<String> radioKey;
  final Value<String> hops;
  final Value<int> hashBytes;
  final Value<int> count;
  final Value<double?> lastSnr;
  final Value<int> lastAt;
  const HeardPathsCompanion({
    this.id = const Value.absent(),
    this.radioKey = const Value.absent(),
    this.hops = const Value.absent(),
    this.hashBytes = const Value.absent(),
    this.count = const Value.absent(),
    this.lastSnr = const Value.absent(),
    this.lastAt = const Value.absent(),
  });
  HeardPathsCompanion.insert({
    this.id = const Value.absent(),
    required String radioKey,
    required String hops,
    required int hashBytes,
    required int count,
    this.lastSnr = const Value.absent(),
    required int lastAt,
  }) : radioKey = Value(radioKey),
       hops = Value(hops),
       hashBytes = Value(hashBytes),
       count = Value(count),
       lastAt = Value(lastAt);
  static Insertable<HeardPathRow> custom({
    Expression<int>? id,
    Expression<String>? radioKey,
    Expression<String>? hops,
    Expression<int>? hashBytes,
    Expression<int>? count,
    Expression<double>? lastSnr,
    Expression<int>? lastAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (radioKey != null) 'radio_key': radioKey,
      if (hops != null) 'hops': hops,
      if (hashBytes != null) 'hash_bytes': hashBytes,
      if (count != null) 'count': count,
      if (lastSnr != null) 'last_snr': lastSnr,
      if (lastAt != null) 'last_at': lastAt,
    });
  }

  HeardPathsCompanion copyWith({
    Value<int>? id,
    Value<String>? radioKey,
    Value<String>? hops,
    Value<int>? hashBytes,
    Value<int>? count,
    Value<double?>? lastSnr,
    Value<int>? lastAt,
  }) {
    return HeardPathsCompanion(
      id: id ?? this.id,
      radioKey: radioKey ?? this.radioKey,
      hops: hops ?? this.hops,
      hashBytes: hashBytes ?? this.hashBytes,
      count: count ?? this.count,
      lastSnr: lastSnr ?? this.lastSnr,
      lastAt: lastAt ?? this.lastAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (hops.present) {
      map['hops'] = Variable<String>(hops.value);
    }
    if (hashBytes.present) {
      map['hash_bytes'] = Variable<int>(hashBytes.value);
    }
    if (count.present) {
      map['count'] = Variable<int>(count.value);
    }
    if (lastSnr.present) {
      map['last_snr'] = Variable<double>(lastSnr.value);
    }
    if (lastAt.present) {
      map['last_at'] = Variable<int>(lastAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HeardPathsCompanion(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('hops: $hops, ')
          ..write('hashBytes: $hashBytes, ')
          ..write('count: $count, ')
          ..write('lastSnr: $lastSnr, ')
          ..write('lastAt: $lastAt')
          ..write(')'))
        .toString();
  }
}

class $PhotoChunksTable extends PhotoChunks
    with TableInfo<$PhotoChunksTable, PhotoChunk> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PhotoChunksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _photoIdMeta = const VerificationMeta(
    'photoId',
  );
  @override
  late final GeneratedColumn<int> photoId = GeneratedColumn<int>(
    'photo_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idxMeta = const VerificationMeta('idx');
  @override
  late final GeneratedColumn<int> idx = GeneratedColumn<int>(
    'idx',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _countMeta = const VerificationMeta('count');
  @override
  late final GeneratedColumn<int> count = GeneratedColumn<int>(
    'count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dataMeta = const VerificationMeta('data');
  @override
  late final GeneratedColumn<Uint8List> data = GeneratedColumn<Uint8List>(
    'data',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [radioKey, photoId, idx, count, data];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'photo_chunks';
  @override
  VerificationContext validateIntegrity(
    Insertable<PhotoChunk> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('photo_id')) {
      context.handle(
        _photoIdMeta,
        photoId.isAcceptableOrUnknown(data['photo_id']!, _photoIdMeta),
      );
    } else if (isInserting) {
      context.missing(_photoIdMeta);
    }
    if (data.containsKey('idx')) {
      context.handle(
        _idxMeta,
        idx.isAcceptableOrUnknown(data['idx']!, _idxMeta),
      );
    } else if (isInserting) {
      context.missing(_idxMeta);
    }
    if (data.containsKey('count')) {
      context.handle(
        _countMeta,
        count.isAcceptableOrUnknown(data['count']!, _countMeta),
      );
    } else if (isInserting) {
      context.missing(_countMeta);
    }
    if (data.containsKey('data')) {
      context.handle(
        _dataMeta,
        this.data.isAcceptableOrUnknown(data['data']!, _dataMeta),
      );
    } else if (isInserting) {
      context.missing(_dataMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {radioKey, photoId, idx};
  @override
  PhotoChunk map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PhotoChunk(
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      photoId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}photo_id'],
      )!,
      idx: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}idx'],
      )!,
      count: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}count'],
      )!,
      data: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}data'],
      )!,
    );
  }

  @override
  $PhotoChunksTable createAlias(String alias) {
    return $PhotoChunksTable(attachedDatabase, alias);
  }
}

class PhotoChunk extends DataClass implements Insertable<PhotoChunk> {
  final String radioKey;
  final int photoId;
  final int idx;
  final int count;
  final Uint8List data;
  const PhotoChunk({
    required this.radioKey,
    required this.photoId,
    required this.idx,
    required this.count,
    required this.data,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['radio_key'] = Variable<String>(radioKey);
    map['photo_id'] = Variable<int>(photoId);
    map['idx'] = Variable<int>(idx);
    map['count'] = Variable<int>(count);
    map['data'] = Variable<Uint8List>(data);
    return map;
  }

  PhotoChunksCompanion toCompanion(bool nullToAbsent) {
    return PhotoChunksCompanion(
      radioKey: Value(radioKey),
      photoId: Value(photoId),
      idx: Value(idx),
      count: Value(count),
      data: Value(data),
    );
  }

  factory PhotoChunk.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PhotoChunk(
      radioKey: serializer.fromJson<String>(json['radioKey']),
      photoId: serializer.fromJson<int>(json['photoId']),
      idx: serializer.fromJson<int>(json['idx']),
      count: serializer.fromJson<int>(json['count']),
      data: serializer.fromJson<Uint8List>(json['data']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'radioKey': serializer.toJson<String>(radioKey),
      'photoId': serializer.toJson<int>(photoId),
      'idx': serializer.toJson<int>(idx),
      'count': serializer.toJson<int>(count),
      'data': serializer.toJson<Uint8List>(data),
    };
  }

  PhotoChunk copyWith({
    String? radioKey,
    int? photoId,
    int? idx,
    int? count,
    Uint8List? data,
  }) => PhotoChunk(
    radioKey: radioKey ?? this.radioKey,
    photoId: photoId ?? this.photoId,
    idx: idx ?? this.idx,
    count: count ?? this.count,
    data: data ?? this.data,
  );
  PhotoChunk copyWithCompanion(PhotoChunksCompanion data) {
    return PhotoChunk(
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      photoId: data.photoId.present ? data.photoId.value : this.photoId,
      idx: data.idx.present ? data.idx.value : this.idx,
      count: data.count.present ? data.count.value : this.count,
      data: data.data.present ? data.data.value : this.data,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PhotoChunk(')
          ..write('radioKey: $radioKey, ')
          ..write('photoId: $photoId, ')
          ..write('idx: $idx, ')
          ..write('count: $count, ')
          ..write('data: $data')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(radioKey, photoId, idx, count, $driftBlobEquality.hash(data));
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PhotoChunk &&
          other.radioKey == this.radioKey &&
          other.photoId == this.photoId &&
          other.idx == this.idx &&
          other.count == this.count &&
          $driftBlobEquality.equals(other.data, this.data));
}

class PhotoChunksCompanion extends UpdateCompanion<PhotoChunk> {
  final Value<String> radioKey;
  final Value<int> photoId;
  final Value<int> idx;
  final Value<int> count;
  final Value<Uint8List> data;
  final Value<int> rowid;
  const PhotoChunksCompanion({
    this.radioKey = const Value.absent(),
    this.photoId = const Value.absent(),
    this.idx = const Value.absent(),
    this.count = const Value.absent(),
    this.data = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PhotoChunksCompanion.insert({
    required String radioKey,
    required int photoId,
    required int idx,
    required int count,
    required Uint8List data,
    this.rowid = const Value.absent(),
  }) : radioKey = Value(radioKey),
       photoId = Value(photoId),
       idx = Value(idx),
       count = Value(count),
       data = Value(data);
  static Insertable<PhotoChunk> custom({
    Expression<String>? radioKey,
    Expression<int>? photoId,
    Expression<int>? idx,
    Expression<int>? count,
    Expression<Uint8List>? data,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (radioKey != null) 'radio_key': radioKey,
      if (photoId != null) 'photo_id': photoId,
      if (idx != null) 'idx': idx,
      if (count != null) 'count': count,
      if (data != null) 'data': data,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PhotoChunksCompanion copyWith({
    Value<String>? radioKey,
    Value<int>? photoId,
    Value<int>? idx,
    Value<int>? count,
    Value<Uint8List>? data,
    Value<int>? rowid,
  }) {
    return PhotoChunksCompanion(
      radioKey: radioKey ?? this.radioKey,
      photoId: photoId ?? this.photoId,
      idx: idx ?? this.idx,
      count: count ?? this.count,
      data: data ?? this.data,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (photoId.present) {
      map['photo_id'] = Variable<int>(photoId.value);
    }
    if (idx.present) {
      map['idx'] = Variable<int>(idx.value);
    }
    if (count.present) {
      map['count'] = Variable<int>(count.value);
    }
    if (data.present) {
      map['data'] = Variable<Uint8List>(data.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PhotoChunksCompanion(')
          ..write('radioKey: $radioKey, ')
          ..write('photoId: $photoId, ')
          ..write('idx: $idx, ')
          ..write('count: $count, ')
          ..write('data: $data, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $JournalNodesTable extends JournalNodes
    with TableInfo<$JournalNodesTable, JournalNode> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $JournalNodesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nodeKeyMeta = const VerificationMeta(
    'nodeKey',
  );
  @override
  late final GeneratedColumn<String> nodeKey = GeneratedColumn<String>(
    'node_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<int> type = GeneratedColumn<int>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _firstHeardMeta = const VerificationMeta(
    'firstHeard',
  );
  @override
  late final GeneratedColumn<int> firstHeard = GeneratedColumn<int>(
    'first_heard',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastHeardMeta = const VerificationMeta(
    'lastHeard',
  );
  @override
  late final GeneratedColumn<int> lastHeard = GeneratedColumn<int>(
    'last_heard',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _heardCountMeta = const VerificationMeta(
    'heardCount',
  );
  @override
  late final GeneratedColumn<int> heardCount = GeneratedColumn<int>(
    'heard_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tagsMeta = const VerificationMeta('tags');
  @override
  late final GeneratedColumn<String> tags = GeneratedColumn<String>(
    'tags',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  @override
  List<GeneratedColumn> get $columns => [
    radioKey,
    nodeKey,
    name,
    type,
    firstHeard,
    lastHeard,
    heardCount,
    tags,
    note,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'journal_nodes';
  @override
  VerificationContext validateIntegrity(
    Insertable<JournalNode> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('node_key')) {
      context.handle(
        _nodeKeyMeta,
        nodeKey.isAcceptableOrUnknown(data['node_key']!, _nodeKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_nodeKeyMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('first_heard')) {
      context.handle(
        _firstHeardMeta,
        firstHeard.isAcceptableOrUnknown(data['first_heard']!, _firstHeardMeta),
      );
    } else if (isInserting) {
      context.missing(_firstHeardMeta);
    }
    if (data.containsKey('last_heard')) {
      context.handle(
        _lastHeardMeta,
        lastHeard.isAcceptableOrUnknown(data['last_heard']!, _lastHeardMeta),
      );
    } else if (isInserting) {
      context.missing(_lastHeardMeta);
    }
    if (data.containsKey('heard_count')) {
      context.handle(
        _heardCountMeta,
        heardCount.isAcceptableOrUnknown(data['heard_count']!, _heardCountMeta),
      );
    } else if (isInserting) {
      context.missing(_heardCountMeta);
    }
    if (data.containsKey('tags')) {
      context.handle(
        _tagsMeta,
        tags.isAcceptableOrUnknown(data['tags']!, _tagsMeta),
      );
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {radioKey, nodeKey};
  @override
  JournalNode map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return JournalNode(
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      nodeKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}node_key'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}type'],
      )!,
      firstHeard: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}first_heard'],
      )!,
      lastHeard: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_heard'],
      )!,
      heardCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}heard_count'],
      )!,
      tags: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tags'],
      )!,
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      )!,
    );
  }

  @override
  $JournalNodesTable createAlias(String alias) {
    return $JournalNodesTable(attachedDatabase, alias);
  }
}

class JournalNode extends DataClass implements Insertable<JournalNode> {
  final String radioKey;

  /// The node's public key, hex.
  final String nodeKey;
  final String name;

  /// `NodeType.value`.
  final int type;

  /// Unix milliseconds.
  final int firstHeard;
  final int lastHeard;
  final int heardCount;

  /// The user's tags, joined by newlines.
  final String tags;
  final String note;
  const JournalNode({
    required this.radioKey,
    required this.nodeKey,
    required this.name,
    required this.type,
    required this.firstHeard,
    required this.lastHeard,
    required this.heardCount,
    required this.tags,
    required this.note,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['radio_key'] = Variable<String>(radioKey);
    map['node_key'] = Variable<String>(nodeKey);
    map['name'] = Variable<String>(name);
    map['type'] = Variable<int>(type);
    map['first_heard'] = Variable<int>(firstHeard);
    map['last_heard'] = Variable<int>(lastHeard);
    map['heard_count'] = Variable<int>(heardCount);
    map['tags'] = Variable<String>(tags);
    map['note'] = Variable<String>(note);
    return map;
  }

  JournalNodesCompanion toCompanion(bool nullToAbsent) {
    return JournalNodesCompanion(
      radioKey: Value(radioKey),
      nodeKey: Value(nodeKey),
      name: Value(name),
      type: Value(type),
      firstHeard: Value(firstHeard),
      lastHeard: Value(lastHeard),
      heardCount: Value(heardCount),
      tags: Value(tags),
      note: Value(note),
    );
  }

  factory JournalNode.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return JournalNode(
      radioKey: serializer.fromJson<String>(json['radioKey']),
      nodeKey: serializer.fromJson<String>(json['nodeKey']),
      name: serializer.fromJson<String>(json['name']),
      type: serializer.fromJson<int>(json['type']),
      firstHeard: serializer.fromJson<int>(json['firstHeard']),
      lastHeard: serializer.fromJson<int>(json['lastHeard']),
      heardCount: serializer.fromJson<int>(json['heardCount']),
      tags: serializer.fromJson<String>(json['tags']),
      note: serializer.fromJson<String>(json['note']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'radioKey': serializer.toJson<String>(radioKey),
      'nodeKey': serializer.toJson<String>(nodeKey),
      'name': serializer.toJson<String>(name),
      'type': serializer.toJson<int>(type),
      'firstHeard': serializer.toJson<int>(firstHeard),
      'lastHeard': serializer.toJson<int>(lastHeard),
      'heardCount': serializer.toJson<int>(heardCount),
      'tags': serializer.toJson<String>(tags),
      'note': serializer.toJson<String>(note),
    };
  }

  JournalNode copyWith({
    String? radioKey,
    String? nodeKey,
    String? name,
    int? type,
    int? firstHeard,
    int? lastHeard,
    int? heardCount,
    String? tags,
    String? note,
  }) => JournalNode(
    radioKey: radioKey ?? this.radioKey,
    nodeKey: nodeKey ?? this.nodeKey,
    name: name ?? this.name,
    type: type ?? this.type,
    firstHeard: firstHeard ?? this.firstHeard,
    lastHeard: lastHeard ?? this.lastHeard,
    heardCount: heardCount ?? this.heardCount,
    tags: tags ?? this.tags,
    note: note ?? this.note,
  );
  JournalNode copyWithCompanion(JournalNodesCompanion data) {
    return JournalNode(
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      nodeKey: data.nodeKey.present ? data.nodeKey.value : this.nodeKey,
      name: data.name.present ? data.name.value : this.name,
      type: data.type.present ? data.type.value : this.type,
      firstHeard: data.firstHeard.present
          ? data.firstHeard.value
          : this.firstHeard,
      lastHeard: data.lastHeard.present ? data.lastHeard.value : this.lastHeard,
      heardCount: data.heardCount.present
          ? data.heardCount.value
          : this.heardCount,
      tags: data.tags.present ? data.tags.value : this.tags,
      note: data.note.present ? data.note.value : this.note,
    );
  }

  @override
  String toString() {
    return (StringBuffer('JournalNode(')
          ..write('radioKey: $radioKey, ')
          ..write('nodeKey: $nodeKey, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('firstHeard: $firstHeard, ')
          ..write('lastHeard: $lastHeard, ')
          ..write('heardCount: $heardCount, ')
          ..write('tags: $tags, ')
          ..write('note: $note')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    radioKey,
    nodeKey,
    name,
    type,
    firstHeard,
    lastHeard,
    heardCount,
    tags,
    note,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is JournalNode &&
          other.radioKey == this.radioKey &&
          other.nodeKey == this.nodeKey &&
          other.name == this.name &&
          other.type == this.type &&
          other.firstHeard == this.firstHeard &&
          other.lastHeard == this.lastHeard &&
          other.heardCount == this.heardCount &&
          other.tags == this.tags &&
          other.note == this.note);
}

class JournalNodesCompanion extends UpdateCompanion<JournalNode> {
  final Value<String> radioKey;
  final Value<String> nodeKey;
  final Value<String> name;
  final Value<int> type;
  final Value<int> firstHeard;
  final Value<int> lastHeard;
  final Value<int> heardCount;
  final Value<String> tags;
  final Value<String> note;
  final Value<int> rowid;
  const JournalNodesCompanion({
    this.radioKey = const Value.absent(),
    this.nodeKey = const Value.absent(),
    this.name = const Value.absent(),
    this.type = const Value.absent(),
    this.firstHeard = const Value.absent(),
    this.lastHeard = const Value.absent(),
    this.heardCount = const Value.absent(),
    this.tags = const Value.absent(),
    this.note = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  JournalNodesCompanion.insert({
    required String radioKey,
    required String nodeKey,
    required String name,
    required int type,
    required int firstHeard,
    required int lastHeard,
    required int heardCount,
    this.tags = const Value.absent(),
    this.note = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : radioKey = Value(radioKey),
       nodeKey = Value(nodeKey),
       name = Value(name),
       type = Value(type),
       firstHeard = Value(firstHeard),
       lastHeard = Value(lastHeard),
       heardCount = Value(heardCount);
  static Insertable<JournalNode> custom({
    Expression<String>? radioKey,
    Expression<String>? nodeKey,
    Expression<String>? name,
    Expression<int>? type,
    Expression<int>? firstHeard,
    Expression<int>? lastHeard,
    Expression<int>? heardCount,
    Expression<String>? tags,
    Expression<String>? note,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (radioKey != null) 'radio_key': radioKey,
      if (nodeKey != null) 'node_key': nodeKey,
      if (name != null) 'name': name,
      if (type != null) 'type': type,
      if (firstHeard != null) 'first_heard': firstHeard,
      if (lastHeard != null) 'last_heard': lastHeard,
      if (heardCount != null) 'heard_count': heardCount,
      if (tags != null) 'tags': tags,
      if (note != null) 'note': note,
      if (rowid != null) 'rowid': rowid,
    });
  }

  JournalNodesCompanion copyWith({
    Value<String>? radioKey,
    Value<String>? nodeKey,
    Value<String>? name,
    Value<int>? type,
    Value<int>? firstHeard,
    Value<int>? lastHeard,
    Value<int>? heardCount,
    Value<String>? tags,
    Value<String>? note,
    Value<int>? rowid,
  }) {
    return JournalNodesCompanion(
      radioKey: radioKey ?? this.radioKey,
      nodeKey: nodeKey ?? this.nodeKey,
      name: name ?? this.name,
      type: type ?? this.type,
      firstHeard: firstHeard ?? this.firstHeard,
      lastHeard: lastHeard ?? this.lastHeard,
      heardCount: heardCount ?? this.heardCount,
      tags: tags ?? this.tags,
      note: note ?? this.note,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (nodeKey.present) {
      map['node_key'] = Variable<String>(nodeKey.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (type.present) {
      map['type'] = Variable<int>(type.value);
    }
    if (firstHeard.present) {
      map['first_heard'] = Variable<int>(firstHeard.value);
    }
    if (lastHeard.present) {
      map['last_heard'] = Variable<int>(lastHeard.value);
    }
    if (heardCount.present) {
      map['heard_count'] = Variable<int>(heardCount.value);
    }
    if (tags.present) {
      map['tags'] = Variable<String>(tags.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('JournalNodesCompanion(')
          ..write('radioKey: $radioKey, ')
          ..write('nodeKey: $nodeKey, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('firstHeard: $firstHeard, ')
          ..write('lastHeard: $lastHeard, ')
          ..write('heardCount: $heardCount, ')
          ..write('tags: $tags, ')
          ..write('note: $note, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $JournalSightingsTable extends JournalSightings
    with TableInfo<$JournalSightingsTable, JournalSighting> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $JournalSightingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nodeKeyMeta = const VerificationMeta(
    'nodeKey',
  );
  @override
  late final GeneratedColumn<String> nodeKey = GeneratedColumn<String>(
    'node_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<int> at = GeneratedColumn<int>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _snrMeta = const VerificationMeta('snr');
  @override
  late final GeneratedColumn<double> snr = GeneratedColumn<double>(
    'snr',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _hopsMeta = const VerificationMeta('hops');
  @override
  late final GeneratedColumn<int> hops = GeneratedColumn<int>(
    'hops',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _latitudeMeta = const VerificationMeta(
    'latitude',
  );
  @override
  late final GeneratedColumn<double> latitude = GeneratedColumn<double>(
    'latitude',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _longitudeMeta = const VerificationMeta(
    'longitude',
  );
  @override
  late final GeneratedColumn<double> longitude = GeneratedColumn<double>(
    'longitude',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    radioKey,
    nodeKey,
    at,
    snr,
    hops,
    latitude,
    longitude,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'journal_sightings';
  @override
  VerificationContext validateIntegrity(
    Insertable<JournalSighting> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('node_key')) {
      context.handle(
        _nodeKeyMeta,
        nodeKey.isAcceptableOrUnknown(data['node_key']!, _nodeKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_nodeKeyMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    if (data.containsKey('snr')) {
      context.handle(
        _snrMeta,
        snr.isAcceptableOrUnknown(data['snr']!, _snrMeta),
      );
    }
    if (data.containsKey('hops')) {
      context.handle(
        _hopsMeta,
        hops.isAcceptableOrUnknown(data['hops']!, _hopsMeta),
      );
    }
    if (data.containsKey('latitude')) {
      context.handle(
        _latitudeMeta,
        latitude.isAcceptableOrUnknown(data['latitude']!, _latitudeMeta),
      );
    }
    if (data.containsKey('longitude')) {
      context.handle(
        _longitudeMeta,
        longitude.isAcceptableOrUnknown(data['longitude']!, _longitudeMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  JournalSighting map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return JournalSighting(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      nodeKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}node_key'],
      )!,
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}at'],
      )!,
      snr: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}snr'],
      ),
      hops: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}hops'],
      ),
      latitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}latitude'],
      ),
      longitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}longitude'],
      ),
    );
  }

  @override
  $JournalSightingsTable createAlias(String alias) {
    return $JournalSightingsTable(attachedDatabase, alias);
  }
}

class JournalSighting extends DataClass implements Insertable<JournalSighting> {
  final int id;
  final String radioKey;
  final String nodeKey;

  /// Unix milliseconds.
  final int at;
  final double? snr;

  /// Repeaters between it and this radio; 0 for heard directly.
  final int? hops;
  final double? latitude;
  final double? longitude;
  const JournalSighting({
    required this.id,
    required this.radioKey,
    required this.nodeKey,
    required this.at,
    this.snr,
    this.hops,
    this.latitude,
    this.longitude,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['radio_key'] = Variable<String>(radioKey);
    map['node_key'] = Variable<String>(nodeKey);
    map['at'] = Variable<int>(at);
    if (!nullToAbsent || snr != null) {
      map['snr'] = Variable<double>(snr);
    }
    if (!nullToAbsent || hops != null) {
      map['hops'] = Variable<int>(hops);
    }
    if (!nullToAbsent || latitude != null) {
      map['latitude'] = Variable<double>(latitude);
    }
    if (!nullToAbsent || longitude != null) {
      map['longitude'] = Variable<double>(longitude);
    }
    return map;
  }

  JournalSightingsCompanion toCompanion(bool nullToAbsent) {
    return JournalSightingsCompanion(
      id: Value(id),
      radioKey: Value(radioKey),
      nodeKey: Value(nodeKey),
      at: Value(at),
      snr: snr == null && nullToAbsent ? const Value.absent() : Value(snr),
      hops: hops == null && nullToAbsent ? const Value.absent() : Value(hops),
      latitude: latitude == null && nullToAbsent
          ? const Value.absent()
          : Value(latitude),
      longitude: longitude == null && nullToAbsent
          ? const Value.absent()
          : Value(longitude),
    );
  }

  factory JournalSighting.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return JournalSighting(
      id: serializer.fromJson<int>(json['id']),
      radioKey: serializer.fromJson<String>(json['radioKey']),
      nodeKey: serializer.fromJson<String>(json['nodeKey']),
      at: serializer.fromJson<int>(json['at']),
      snr: serializer.fromJson<double?>(json['snr']),
      hops: serializer.fromJson<int?>(json['hops']),
      latitude: serializer.fromJson<double?>(json['latitude']),
      longitude: serializer.fromJson<double?>(json['longitude']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'radioKey': serializer.toJson<String>(radioKey),
      'nodeKey': serializer.toJson<String>(nodeKey),
      'at': serializer.toJson<int>(at),
      'snr': serializer.toJson<double?>(snr),
      'hops': serializer.toJson<int?>(hops),
      'latitude': serializer.toJson<double?>(latitude),
      'longitude': serializer.toJson<double?>(longitude),
    };
  }

  JournalSighting copyWith({
    int? id,
    String? radioKey,
    String? nodeKey,
    int? at,
    Value<double?> snr = const Value.absent(),
    Value<int?> hops = const Value.absent(),
    Value<double?> latitude = const Value.absent(),
    Value<double?> longitude = const Value.absent(),
  }) => JournalSighting(
    id: id ?? this.id,
    radioKey: radioKey ?? this.radioKey,
    nodeKey: nodeKey ?? this.nodeKey,
    at: at ?? this.at,
    snr: snr.present ? snr.value : this.snr,
    hops: hops.present ? hops.value : this.hops,
    latitude: latitude.present ? latitude.value : this.latitude,
    longitude: longitude.present ? longitude.value : this.longitude,
  );
  JournalSighting copyWithCompanion(JournalSightingsCompanion data) {
    return JournalSighting(
      id: data.id.present ? data.id.value : this.id,
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      nodeKey: data.nodeKey.present ? data.nodeKey.value : this.nodeKey,
      at: data.at.present ? data.at.value : this.at,
      snr: data.snr.present ? data.snr.value : this.snr,
      hops: data.hops.present ? data.hops.value : this.hops,
      latitude: data.latitude.present ? data.latitude.value : this.latitude,
      longitude: data.longitude.present ? data.longitude.value : this.longitude,
    );
  }

  @override
  String toString() {
    return (StringBuffer('JournalSighting(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('nodeKey: $nodeKey, ')
          ..write('at: $at, ')
          ..write('snr: $snr, ')
          ..write('hops: $hops, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, radioKey, nodeKey, at, snr, hops, latitude, longitude);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is JournalSighting &&
          other.id == this.id &&
          other.radioKey == this.radioKey &&
          other.nodeKey == this.nodeKey &&
          other.at == this.at &&
          other.snr == this.snr &&
          other.hops == this.hops &&
          other.latitude == this.latitude &&
          other.longitude == this.longitude);
}

class JournalSightingsCompanion extends UpdateCompanion<JournalSighting> {
  final Value<int> id;
  final Value<String> radioKey;
  final Value<String> nodeKey;
  final Value<int> at;
  final Value<double?> snr;
  final Value<int?> hops;
  final Value<double?> latitude;
  final Value<double?> longitude;
  const JournalSightingsCompanion({
    this.id = const Value.absent(),
    this.radioKey = const Value.absent(),
    this.nodeKey = const Value.absent(),
    this.at = const Value.absent(),
    this.snr = const Value.absent(),
    this.hops = const Value.absent(),
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
  });
  JournalSightingsCompanion.insert({
    this.id = const Value.absent(),
    required String radioKey,
    required String nodeKey,
    required int at,
    this.snr = const Value.absent(),
    this.hops = const Value.absent(),
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
  }) : radioKey = Value(radioKey),
       nodeKey = Value(nodeKey),
       at = Value(at);
  static Insertable<JournalSighting> custom({
    Expression<int>? id,
    Expression<String>? radioKey,
    Expression<String>? nodeKey,
    Expression<int>? at,
    Expression<double>? snr,
    Expression<int>? hops,
    Expression<double>? latitude,
    Expression<double>? longitude,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (radioKey != null) 'radio_key': radioKey,
      if (nodeKey != null) 'node_key': nodeKey,
      if (at != null) 'at': at,
      if (snr != null) 'snr': snr,
      if (hops != null) 'hops': hops,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
    });
  }

  JournalSightingsCompanion copyWith({
    Value<int>? id,
    Value<String>? radioKey,
    Value<String>? nodeKey,
    Value<int>? at,
    Value<double?>? snr,
    Value<int?>? hops,
    Value<double?>? latitude,
    Value<double?>? longitude,
  }) {
    return JournalSightingsCompanion(
      id: id ?? this.id,
      radioKey: radioKey ?? this.radioKey,
      nodeKey: nodeKey ?? this.nodeKey,
      at: at ?? this.at,
      snr: snr ?? this.snr,
      hops: hops ?? this.hops,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (nodeKey.present) {
      map['node_key'] = Variable<String>(nodeKey.value);
    }
    if (at.present) {
      map['at'] = Variable<int>(at.value);
    }
    if (snr.present) {
      map['snr'] = Variable<double>(snr.value);
    }
    if (hops.present) {
      map['hops'] = Variable<int>(hops.value);
    }
    if (latitude.present) {
      map['latitude'] = Variable<double>(latitude.value);
    }
    if (longitude.present) {
      map['longitude'] = Variable<double>(longitude.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('JournalSightingsCompanion(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('nodeKey: $nodeKey, ')
          ..write('at: $at, ')
          ..write('snr: $snr, ')
          ..write('hops: $hops, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude')
          ..write(')'))
        .toString();
  }
}

class $RemovedMessagesTable extends RemovedMessages
    with TableInfo<$RemovedMessagesTable, RemovedMessage> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RemovedMessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _fingerprintMeta = const VerificationMeta(
    'fingerprint',
  );
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
    'fingerprint',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<int> at = GeneratedColumn<int>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [fingerprint, at];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'removed_messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<RemovedMessage> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('fingerprint')) {
      context.handle(
        _fingerprintMeta,
        fingerprint.isAcceptableOrUnknown(
          data['fingerprint']!,
          _fingerprintMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {fingerprint};
  @override
  RemovedMessage map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RemovedMessage(
      fingerprint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}fingerprint'],
      )!,
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}at'],
      )!,
    );
  }

  @override
  $RemovedMessagesTable createAlias(String alias) {
    return $RemovedMessagesTable(attachedDatabase, alias);
  }
}

class RemovedMessage extends DataClass implements Insertable<RemovedMessage> {
  final String fingerprint;

  /// Unix milliseconds.
  final int at;
  const RemovedMessage({required this.fingerprint, required this.at});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['fingerprint'] = Variable<String>(fingerprint);
    map['at'] = Variable<int>(at);
    return map;
  }

  RemovedMessagesCompanion toCompanion(bool nullToAbsent) {
    return RemovedMessagesCompanion(
      fingerprint: Value(fingerprint),
      at: Value(at),
    );
  }

  factory RemovedMessage.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RemovedMessage(
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      at: serializer.fromJson<int>(json['at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'fingerprint': serializer.toJson<String>(fingerprint),
      'at': serializer.toJson<int>(at),
    };
  }

  RemovedMessage copyWith({String? fingerprint, int? at}) => RemovedMessage(
    fingerprint: fingerprint ?? this.fingerprint,
    at: at ?? this.at,
  );
  RemovedMessage copyWithCompanion(RemovedMessagesCompanion data) {
    return RemovedMessage(
      fingerprint: data.fingerprint.present
          ? data.fingerprint.value
          : this.fingerprint,
      at: data.at.present ? data.at.value : this.at,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RemovedMessage(')
          ..write('fingerprint: $fingerprint, ')
          ..write('at: $at')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(fingerprint, at);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RemovedMessage &&
          other.fingerprint == this.fingerprint &&
          other.at == this.at);
}

class RemovedMessagesCompanion extends UpdateCompanion<RemovedMessage> {
  final Value<String> fingerprint;
  final Value<int> at;
  final Value<int> rowid;
  const RemovedMessagesCompanion({
    this.fingerprint = const Value.absent(),
    this.at = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RemovedMessagesCompanion.insert({
    required String fingerprint,
    required int at,
    this.rowid = const Value.absent(),
  }) : fingerprint = Value(fingerprint),
       at = Value(at);
  static Insertable<RemovedMessage> custom({
    Expression<String>? fingerprint,
    Expression<int>? at,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (at != null) 'at': at,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RemovedMessagesCompanion copyWith({
    Value<String>? fingerprint,
    Value<int>? at,
    Value<int>? rowid,
  }) {
    return RemovedMessagesCompanion(
      fingerprint: fingerprint ?? this.fingerprint,
      at: at ?? this.at,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (at.present) {
      map['at'] = Variable<int>(at.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RemovedMessagesCompanion(')
          ..write('fingerprint: $fingerprint, ')
          ..write('at: $at, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BookmarksTable extends Bookmarks
    with TableInfo<$BookmarksTable, Bookmark> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BookmarksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _radioKeyMeta = const VerificationMeta(
    'radioKey',
  );
  @override
  late final GeneratedColumn<String> radioKey = GeneratedColumn<String>(
    'radio_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _threadMeta = const VerificationMeta('thread');
  @override
  late final GeneratedColumn<String> thread = GeneratedColumn<String>(
    'thread',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _authorMeta = const VerificationMeta('author');
  @override
  late final GeneratedColumn<String> author = GeneratedColumn<String>(
    'author',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sentAtMeta = const VerificationMeta('sentAt');
  @override
  late final GeneratedColumn<int> sentAt = GeneratedColumn<int>(
    'sent_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _savedAtMeta = const VerificationMeta(
    'savedAt',
  );
  @override
  late final GeneratedColumn<int> savedAt = GeneratedColumn<int>(
    'saved_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    radioKey,
    thread,
    title,
    author,
    body,
    sentAt,
    savedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'bookmarks';
  @override
  VerificationContext validateIntegrity(
    Insertable<Bookmark> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('radio_key')) {
      context.handle(
        _radioKeyMeta,
        radioKey.isAcceptableOrUnknown(data['radio_key']!, _radioKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_radioKeyMeta);
    }
    if (data.containsKey('thread')) {
      context.handle(
        _threadMeta,
        thread.isAcceptableOrUnknown(data['thread']!, _threadMeta),
      );
    } else if (isInserting) {
      context.missing(_threadMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('author')) {
      context.handle(
        _authorMeta,
        author.isAcceptableOrUnknown(data['author']!, _authorMeta),
      );
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('sent_at')) {
      context.handle(
        _sentAtMeta,
        sentAt.isAcceptableOrUnknown(data['sent_at']!, _sentAtMeta),
      );
    } else if (isInserting) {
      context.missing(_sentAtMeta);
    }
    if (data.containsKey('saved_at')) {
      context.handle(
        _savedAtMeta,
        savedAt.isAcceptableOrUnknown(data['saved_at']!, _savedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_savedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {radioKey, thread, sentAt, body},
  ];
  @override
  Bookmark map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Bookmark(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      radioKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}radio_key'],
      )!,
      thread: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}thread'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      author: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}author'],
      ),
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      sentAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sent_at'],
      )!,
      savedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}saved_at'],
      )!,
    );
  }

  @override
  $BookmarksTable createAlias(String alias) {
    return $BookmarksTable(attachedDatabase, alias);
  }
}

class Bookmark extends DataClass implements Insertable<Bookmark> {
  final int id;
  final String radioKey;
  final String thread;

  /// The chat's name when it was saved.
  final String title;

  /// Who wrote it, or null for your own.
  final String? author;
  final String body;

  /// Sender's clock, Unix seconds.
  final int sentAt;

  /// Unix milliseconds.
  final int savedAt;
  const Bookmark({
    required this.id,
    required this.radioKey,
    required this.thread,
    required this.title,
    this.author,
    required this.body,
    required this.sentAt,
    required this.savedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['radio_key'] = Variable<String>(radioKey);
    map['thread'] = Variable<String>(thread);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || author != null) {
      map['author'] = Variable<String>(author);
    }
    map['body'] = Variable<String>(body);
    map['sent_at'] = Variable<int>(sentAt);
    map['saved_at'] = Variable<int>(savedAt);
    return map;
  }

  BookmarksCompanion toCompanion(bool nullToAbsent) {
    return BookmarksCompanion(
      id: Value(id),
      radioKey: Value(radioKey),
      thread: Value(thread),
      title: Value(title),
      author: author == null && nullToAbsent
          ? const Value.absent()
          : Value(author),
      body: Value(body),
      sentAt: Value(sentAt),
      savedAt: Value(savedAt),
    );
  }

  factory Bookmark.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Bookmark(
      id: serializer.fromJson<int>(json['id']),
      radioKey: serializer.fromJson<String>(json['radioKey']),
      thread: serializer.fromJson<String>(json['thread']),
      title: serializer.fromJson<String>(json['title']),
      author: serializer.fromJson<String?>(json['author']),
      body: serializer.fromJson<String>(json['body']),
      sentAt: serializer.fromJson<int>(json['sentAt']),
      savedAt: serializer.fromJson<int>(json['savedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'radioKey': serializer.toJson<String>(radioKey),
      'thread': serializer.toJson<String>(thread),
      'title': serializer.toJson<String>(title),
      'author': serializer.toJson<String?>(author),
      'body': serializer.toJson<String>(body),
      'sentAt': serializer.toJson<int>(sentAt),
      'savedAt': serializer.toJson<int>(savedAt),
    };
  }

  Bookmark copyWith({
    int? id,
    String? radioKey,
    String? thread,
    String? title,
    Value<String?> author = const Value.absent(),
    String? body,
    int? sentAt,
    int? savedAt,
  }) => Bookmark(
    id: id ?? this.id,
    radioKey: radioKey ?? this.radioKey,
    thread: thread ?? this.thread,
    title: title ?? this.title,
    author: author.present ? author.value : this.author,
    body: body ?? this.body,
    sentAt: sentAt ?? this.sentAt,
    savedAt: savedAt ?? this.savedAt,
  );
  Bookmark copyWithCompanion(BookmarksCompanion data) {
    return Bookmark(
      id: data.id.present ? data.id.value : this.id,
      radioKey: data.radioKey.present ? data.radioKey.value : this.radioKey,
      thread: data.thread.present ? data.thread.value : this.thread,
      title: data.title.present ? data.title.value : this.title,
      author: data.author.present ? data.author.value : this.author,
      body: data.body.present ? data.body.value : this.body,
      sentAt: data.sentAt.present ? data.sentAt.value : this.sentAt,
      savedAt: data.savedAt.present ? data.savedAt.value : this.savedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Bookmark(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('thread: $thread, ')
          ..write('title: $title, ')
          ..write('author: $author, ')
          ..write('body: $body, ')
          ..write('sentAt: $sentAt, ')
          ..write('savedAt: $savedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, radioKey, thread, title, author, body, sentAt, savedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Bookmark &&
          other.id == this.id &&
          other.radioKey == this.radioKey &&
          other.thread == this.thread &&
          other.title == this.title &&
          other.author == this.author &&
          other.body == this.body &&
          other.sentAt == this.sentAt &&
          other.savedAt == this.savedAt);
}

class BookmarksCompanion extends UpdateCompanion<Bookmark> {
  final Value<int> id;
  final Value<String> radioKey;
  final Value<String> thread;
  final Value<String> title;
  final Value<String?> author;
  final Value<String> body;
  final Value<int> sentAt;
  final Value<int> savedAt;
  const BookmarksCompanion({
    this.id = const Value.absent(),
    this.radioKey = const Value.absent(),
    this.thread = const Value.absent(),
    this.title = const Value.absent(),
    this.author = const Value.absent(),
    this.body = const Value.absent(),
    this.sentAt = const Value.absent(),
    this.savedAt = const Value.absent(),
  });
  BookmarksCompanion.insert({
    this.id = const Value.absent(),
    required String radioKey,
    required String thread,
    required String title,
    this.author = const Value.absent(),
    required String body,
    required int sentAt,
    required int savedAt,
  }) : radioKey = Value(radioKey),
       thread = Value(thread),
       title = Value(title),
       body = Value(body),
       sentAt = Value(sentAt),
       savedAt = Value(savedAt);
  static Insertable<Bookmark> custom({
    Expression<int>? id,
    Expression<String>? radioKey,
    Expression<String>? thread,
    Expression<String>? title,
    Expression<String>? author,
    Expression<String>? body,
    Expression<int>? sentAt,
    Expression<int>? savedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (radioKey != null) 'radio_key': radioKey,
      if (thread != null) 'thread': thread,
      if (title != null) 'title': title,
      if (author != null) 'author': author,
      if (body != null) 'body': body,
      if (sentAt != null) 'sent_at': sentAt,
      if (savedAt != null) 'saved_at': savedAt,
    });
  }

  BookmarksCompanion copyWith({
    Value<int>? id,
    Value<String>? radioKey,
    Value<String>? thread,
    Value<String>? title,
    Value<String?>? author,
    Value<String>? body,
    Value<int>? sentAt,
    Value<int>? savedAt,
  }) {
    return BookmarksCompanion(
      id: id ?? this.id,
      radioKey: radioKey ?? this.radioKey,
      thread: thread ?? this.thread,
      title: title ?? this.title,
      author: author ?? this.author,
      body: body ?? this.body,
      sentAt: sentAt ?? this.sentAt,
      savedAt: savedAt ?? this.savedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (radioKey.present) {
      map['radio_key'] = Variable<String>(radioKey.value);
    }
    if (thread.present) {
      map['thread'] = Variable<String>(thread.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (author.present) {
      map['author'] = Variable<String>(author.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (sentAt.present) {
      map['sent_at'] = Variable<int>(sentAt.value);
    }
    if (savedAt.present) {
      map['saved_at'] = Variable<int>(savedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BookmarksCompanion(')
          ..write('id: $id, ')
          ..write('radioKey: $radioKey, ')
          ..write('thread: $thread, ')
          ..write('title: $title, ')
          ..write('author: $author, ')
          ..write('body: $body, ')
          ..write('sentAt: $sentAt, ')
          ..write('savedAt: $savedAt')
          ..write(')'))
        .toString();
  }
}

abstract class _$MeshDatabase extends GeneratedDatabase {
  _$MeshDatabase(QueryExecutor e) : super(e);
  $MeshDatabaseManager get managers => $MeshDatabaseManager(this);
  late final $RadiosTable radios = $RadiosTable(this);
  late final $ContactsTable contacts = $ContactsTable(this);
  late final $ChannelsTable channels = $ChannelsTable(this);
  late final $MessagesTable messages = $MessagesTable(this);
  late final $SettingsTable settings = $SettingsTable(this);
  late final $ThreadStatesTable threadStates = $ThreadStatesTable(this);
  late final $DiscoveredTable discovered = $DiscoveredTable(this);
  late final $TelemetrySamplesTable telemetrySamples = $TelemetrySamplesTable(
    this,
  );
  late final $RadioStatsSamplesTable radioStatsSamples =
      $RadioStatsSamplesTable(this);
  late final $TracksTable tracks = $TracksTable(this);
  late final $TrackPointsTable trackPoints = $TrackPointsTable(this);
  late final $WardrivesTable wardrives = $WardrivesTable(this);
  late final $WardrivePingsTable wardrivePings = $WardrivePingsTable(this);
  late final $WardriveHitsTable wardriveHits = $WardriveHitsTable(this);
  late final $HeardPathsTable heardPaths = $HeardPathsTable(this);
  late final $PhotoChunksTable photoChunks = $PhotoChunksTable(this);
  late final $JournalNodesTable journalNodes = $JournalNodesTable(this);
  late final $JournalSightingsTable journalSightings = $JournalSightingsTable(
    this,
  );
  late final $RemovedMessagesTable removedMessages = $RemovedMessagesTable(
    this,
  );
  late final $BookmarksTable bookmarks = $BookmarksTable(this);
  late final Index messagesByThread = Index(
    'messages_by_thread',
    'CREATE INDEX messages_by_thread ON messages (radio_key, thread, id)',
  );
  late final Index messagesByAck = Index(
    'messages_by_ack',
    'CREATE INDEX messages_by_ack ON messages (radio_key, ack_code)',
  );
  late final Index telemetryByNode = Index(
    'telemetry_by_node',
    'CREATE INDEX telemetry_by_node ON telemetry_samples (radio_key, node_key, at)',
  );
  late final Index radioStatsByRadio = Index(
    'radio_stats_by_radio',
    'CREATE INDEX radio_stats_by_radio ON radio_stats_samples (radio_key, at)',
  );
  late final Index trackPointsByTrack = Index(
    'track_points_by_track',
    'CREATE INDEX track_points_by_track ON track_points (track, id)',
  );
  late final Index wardrivePingsByDrive = Index(
    'wardrive_pings_by_drive',
    'CREATE INDEX wardrive_pings_by_drive ON wardrive_pings (drive, id)',
  );
  late final Index wardriveHitsByPing = Index(
    'wardrive_hits_by_ping',
    'CREATE INDEX wardrive_hits_by_ping ON wardrive_hits (ping)',
  );
  late final Index journalSightingsByNode = Index(
    'journal_sightings_by_node',
    'CREATE INDEX journal_sightings_by_node ON journal_sightings (radio_key, node_key)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    radios,
    contacts,
    channels,
    messages,
    settings,
    threadStates,
    discovered,
    telemetrySamples,
    radioStatsSamples,
    tracks,
    trackPoints,
    wardrives,
    wardrivePings,
    wardriveHits,
    heardPaths,
    photoChunks,
    journalNodes,
    journalSightings,
    removedMessages,
    bookmarks,
    messagesByThread,
    messagesByAck,
    telemetryByNode,
    radioStatsByRadio,
    trackPointsByTrack,
    wardrivePingsByDrive,
    wardriveHitsByPing,
    journalSightingsByNode,
  ];
}

typedef $$RadiosTableCreateCompanionBuilder = RadiosCompanion Function({
  required String publicKey,
  required String name,
  required int lastConnectedAt,
  Value<int> contactsSince,
  Value<int> rowid,
});
typedef $$RadiosTableUpdateCompanionBuilder = RadiosCompanion Function({
  Value<String> publicKey,
  Value<String> name,
  Value<int> lastConnectedAt,
  Value<int> contactsSince,
  Value<int> rowid,
});

final class $$RadiosTableReferences
    extends BaseReferences<_$MeshDatabase, $RadiosTable, Radio> {
  $$RadiosTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$ContactsTable, List<Contact>> _contactsRefsTable(
    _$MeshDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.contacts,
    aliasName: 'radios__public_key__contacts__radio_key',
  );

  $$ContactsTableProcessedTableManager get contactsRefs {
    final manager = $$ContactsTableTableManager($_db, $_db.contacts).filter(
      (f) =>
          f.radioKey.publicKey.sqlEquals($_itemColumn<String>('public_key')!),
    );

    final cache = $_typedResult.readTableOrNull(_contactsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$ChannelsTable, List<Channel>> _channelsRefsTable(
    _$MeshDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.channels,
    aliasName: 'radios__public_key__channels__radio_key',
  );

  $$ChannelsTableProcessedTableManager get channelsRefs {
    final manager = $$ChannelsTableTableManager($_db, $_db.channels).filter(
      (f) =>
          f.radioKey.publicKey.sqlEquals($_itemColumn<String>('public_key')!),
    );

    final cache = $_typedResult.readTableOrNull(_channelsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$MessagesTable, List<Message>> _messagesRefsTable(
    _$MeshDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.messages,
    aliasName: 'radios__public_key__messages__radio_key',
  );

  $$MessagesTableProcessedTableManager get messagesRefs {
    final manager = $$MessagesTableTableManager($_db, $_db.messages).filter(
      (f) =>
          f.radioKey.publicKey.sqlEquals($_itemColumn<String>('public_key')!),
    );

    final cache = $_typedResult.readTableOrNull(_messagesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$ThreadStatesTable, List<ThreadState>>
  _threadStatesRefsTable(_$MeshDatabase db) => MultiTypedResultKey.fromTable(
    db.threadStates,
    aliasName: 'radios__public_key__thread_states__radio_key',
  );

  $$ThreadStatesTableProcessedTableManager get threadStatesRefs {
    final manager = $$ThreadStatesTableTableManager($_db, $_db.threadStates)
        .filter(
          (f) => f.radioKey.publicKey.sqlEquals(
            $_itemColumn<String>('public_key')!,
          ),
        );

    final cache = $_typedResult.readTableOrNull(_threadStatesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$DiscoveredTable, List<DiscoveredData>>
  _discoveredRefsTable(_$MeshDatabase db) => MultiTypedResultKey.fromTable(
    db.discovered,
    aliasName: 'radios__public_key__discovered__radio_key',
  );

  $$DiscoveredTableProcessedTableManager get discoveredRefs {
    final manager = $$DiscoveredTableTableManager($_db, $_db.discovered).filter(
      (f) =>
          f.radioKey.publicKey.sqlEquals($_itemColumn<String>('public_key')!),
    );

    final cache = $_typedResult.readTableOrNull(_discoveredRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$TelemetrySamplesTable, List<TelemetrySample>>
  _telemetrySamplesRefsTable(_$MeshDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.telemetrySamples,
        aliasName: 'radios__public_key__telemetry_samples__radio_key',
      );

  $$TelemetrySamplesTableProcessedTableManager get telemetrySamplesRefs {
    final manager =
        $$TelemetrySamplesTableTableManager($_db, $_db.telemetrySamples).filter(
          (f) => f.radioKey.publicKey.sqlEquals(
            $_itemColumn<String>('public_key')!,
          ),
        );

    final cache = $_typedResult.readTableOrNull(
      _telemetrySamplesRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$RadioStatsSamplesTable, List<RadioStatsSample>>
  _radioStatsSamplesRefsTable(_$MeshDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.radioStatsSamples,
        aliasName: 'radios__public_key__radio_stats_samples__radio_key',
      );

  $$RadioStatsSamplesTableProcessedTableManager get radioStatsSamplesRefs {
    final manager =
        $$RadioStatsSamplesTableTableManager(
          $_db,
          $_db.radioStatsSamples,
        ).filter(
          (f) => f.radioKey.publicKey.sqlEquals(
            $_itemColumn<String>('public_key')!,
          ),
        );

    final cache = $_typedResult.readTableOrNull(
      _radioStatsSamplesRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$RadiosTableFilterComposer
    extends Composer<_$MeshDatabase, $RadiosTable> {
  $$RadiosTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastConnectedAt => $composableBuilder(
    column: $table.lastConnectedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get contactsSince => $composableBuilder(
    column: $table.contactsSince,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> contactsRefs(
    Expression<bool> Function($$ContactsTableFilterComposer f) f,
  ) {
    final $$ContactsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.contacts,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ContactsTableFilterComposer(
            $db: $db,
            $table: $db.contacts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> channelsRefs(
    Expression<bool> Function($$ChannelsTableFilterComposer f) f,
  ) {
    final $$ChannelsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableFilterComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> messagesRefs(
    Expression<bool> Function($$MessagesTableFilterComposer f) f,
  ) {
    final $$MessagesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.messages,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$MessagesTableFilterComposer(
            $db: $db,
            $table: $db.messages,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> threadStatesRefs(
    Expression<bool> Function($$ThreadStatesTableFilterComposer f) f,
  ) {
    final $$ThreadStatesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.threadStates,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ThreadStatesTableFilterComposer(
            $db: $db,
            $table: $db.threadStates,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> discoveredRefs(
    Expression<bool> Function($$DiscoveredTableFilterComposer f) f,
  ) {
    final $$DiscoveredTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.discovered,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$DiscoveredTableFilterComposer(
            $db: $db,
            $table: $db.discovered,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> telemetrySamplesRefs(
    Expression<bool> Function($$TelemetrySamplesTableFilterComposer f) f,
  ) {
    final $$TelemetrySamplesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.telemetrySamples,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TelemetrySamplesTableFilterComposer(
            $db: $db,
            $table: $db.telemetrySamples,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> radioStatsSamplesRefs(
    Expression<bool> Function($$RadioStatsSamplesTableFilterComposer f) f,
  ) {
    final $$RadioStatsSamplesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.radioStatsSamples,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadioStatsSamplesTableFilterComposer(
            $db: $db,
            $table: $db.radioStatsSamples,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$RadiosTableOrderingComposer
    extends Composer<_$MeshDatabase, $RadiosTable> {
  $$RadiosTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastConnectedAt => $composableBuilder(
    column: $table.lastConnectedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get contactsSince => $composableBuilder(
    column: $table.contactsSince,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RadiosTableAnnotationComposer
    extends Composer<_$MeshDatabase, $RadiosTable> {
  $$RadiosTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get publicKey =>
      $composableBuilder(column: $table.publicKey, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get lastConnectedAt => $composableBuilder(
    column: $table.lastConnectedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get contactsSince => $composableBuilder(
    column: $table.contactsSince,
    builder: (column) => column,
  );

  Expression<T> contactsRefs<T extends Object>(
    Expression<T> Function($$ContactsTableAnnotationComposer a) f,
  ) {
    final $$ContactsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.contacts,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ContactsTableAnnotationComposer(
            $db: $db,
            $table: $db.contacts,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> channelsRefs<T extends Object>(
    Expression<T> Function($$ChannelsTableAnnotationComposer a) f,
  ) {
    final $$ChannelsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.channels,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ChannelsTableAnnotationComposer(
            $db: $db,
            $table: $db.channels,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> messagesRefs<T extends Object>(
    Expression<T> Function($$MessagesTableAnnotationComposer a) f,
  ) {
    final $$MessagesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.messages,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$MessagesTableAnnotationComposer(
            $db: $db,
            $table: $db.messages,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> threadStatesRefs<T extends Object>(
    Expression<T> Function($$ThreadStatesTableAnnotationComposer a) f,
  ) {
    final $$ThreadStatesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.threadStates,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ThreadStatesTableAnnotationComposer(
            $db: $db,
            $table: $db.threadStates,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> discoveredRefs<T extends Object>(
    Expression<T> Function($$DiscoveredTableAnnotationComposer a) f,
  ) {
    final $$DiscoveredTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.discovered,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$DiscoveredTableAnnotationComposer(
            $db: $db,
            $table: $db.discovered,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> telemetrySamplesRefs<T extends Object>(
    Expression<T> Function($$TelemetrySamplesTableAnnotationComposer a) f,
  ) {
    final $$TelemetrySamplesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.publicKey,
      referencedTable: $db.telemetrySamples,
      getReferencedColumn: (t) => t.radioKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TelemetrySamplesTableAnnotationComposer(
            $db: $db,
            $table: $db.telemetrySamples,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> radioStatsSamplesRefs<T extends Object>(
    Expression<T> Function($$RadioStatsSamplesTableAnnotationComposer a) f,
  ) {
    final $$RadioStatsSamplesTableAnnotationComposer composer =
        $composerBuilder(
          composer: this,
          getCurrentColumn: (t) => t.publicKey,
          referencedTable: $db.radioStatsSamples,
          getReferencedColumn: (t) => t.radioKey,
          builder:
              (
                joinBuilder, {
                $addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer,
              }) => $$RadioStatsSamplesTableAnnotationComposer(
                $db: $db,
                $table: $db.radioStatsSamples,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer:
                    $removeJoinBuilderFromRootComposer,
              ),
        );
    return f(composer);
  }
}

class $$RadiosTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $RadiosTable,
          Radio,
          $$RadiosTableFilterComposer,
          $$RadiosTableOrderingComposer,
          $$RadiosTableAnnotationComposer,
          $$RadiosTableCreateCompanionBuilder,
          $$RadiosTableUpdateCompanionBuilder,
          (Radio, $$RadiosTableReferences),
          Radio,
          PrefetchHooks Function({
            bool contactsRefs,
            bool channelsRefs,
            bool messagesRefs,
            bool threadStatesRefs,
            bool discoveredRefs,
            bool telemetrySamplesRefs,
            bool radioStatsSamplesRefs,
          })
        > {
  $$RadiosTableTableManager(_$MeshDatabase db, $RadiosTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RadiosTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RadiosTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RadiosTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> publicKey = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> lastConnectedAt = const Value.absent(),
                Value<int> contactsSince = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RadiosCompanion(
                publicKey: publicKey,
                name: name,
                lastConnectedAt: lastConnectedAt,
                contactsSince: contactsSince,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String publicKey,
                required String name,
                required int lastConnectedAt,
                Value<int> contactsSince = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RadiosCompanion.insert(
                publicKey: publicKey,
                name: name,
                lastConnectedAt: lastConnectedAt,
                contactsSince: contactsSince,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RadiosTable, Radio>(table),
                  $$RadiosTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                contactsRefs = false,
                channelsRefs = false,
                messagesRefs = false,
                threadStatesRefs = false,
                discoveredRefs = false,
                telemetrySamplesRefs = false,
                radioStatsSamplesRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (contactsRefs) db.contacts,
                    if (channelsRefs) db.channels,
                    if (messagesRefs) db.messages,
                    if (threadStatesRefs) db.threadStates,
                    if (discoveredRefs) db.discovered,
                    if (telemetrySamplesRefs) db.telemetrySamples,
                    if (radioStatsSamplesRefs) db.radioStatsSamples,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (contactsRefs)
                        await $_getPrefetchedDataByColumns<
                          Radio,
                          $RadiosTable,
                          Contact,
                          $ContactsTable
                        >(
                          currentTable: table,
                          referencedTable: $$RadiosTableReferences
                              ._contactsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$RadiosTableReferences(
                                db,
                                table,
                                p0,
                              ).contactsRefs,
                          currentColumn: 'public_key',
                          referencedColumn: 'radio_key',
                          typedResults: items,
                        ),
                      if (channelsRefs)
                        await $_getPrefetchedDataByColumns<
                          Radio,
                          $RadiosTable,
                          Channel,
                          $ChannelsTable
                        >(
                          currentTable: table,
                          referencedTable: $$RadiosTableReferences
                              ._channelsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$RadiosTableReferences(
                                db,
                                table,
                                p0,
                              ).channelsRefs,
                          currentColumn: 'public_key',
                          referencedColumn: 'radio_key',
                          typedResults: items,
                        ),
                      if (messagesRefs)
                        await $_getPrefetchedDataByColumns<
                          Radio,
                          $RadiosTable,
                          Message,
                          $MessagesTable
                        >(
                          currentTable: table,
                          referencedTable: $$RadiosTableReferences
                              ._messagesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$RadiosTableReferences(
                                db,
                                table,
                                p0,
                              ).messagesRefs,
                          currentColumn: 'public_key',
                          referencedColumn: 'radio_key',
                          typedResults: items,
                        ),
                      if (threadStatesRefs)
                        await $_getPrefetchedDataByColumns<
                          Radio,
                          $RadiosTable,
                          ThreadState,
                          $ThreadStatesTable
                        >(
                          currentTable: table,
                          referencedTable: $$RadiosTableReferences
                              ._threadStatesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$RadiosTableReferences(
                                db,
                                table,
                                p0,
                              ).threadStatesRefs,
                          currentColumn: 'public_key',
                          referencedColumn: 'radio_key',
                          typedResults: items,
                        ),
                      if (discoveredRefs)
                        await $_getPrefetchedDataByColumns<
                          Radio,
                          $RadiosTable,
                          DiscoveredData,
                          $DiscoveredTable
                        >(
                          currentTable: table,
                          referencedTable: $$RadiosTableReferences
                              ._discoveredRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$RadiosTableReferences(
                                db,
                                table,
                                p0,
                              ).discoveredRefs,
                          currentColumn: 'public_key',
                          referencedColumn: 'radio_key',
                          typedResults: items,
                        ),
                      if (telemetrySamplesRefs)
                        await $_getPrefetchedDataByColumns<
                          Radio,
                          $RadiosTable,
                          TelemetrySample,
                          $TelemetrySamplesTable
                        >(
                          currentTable: table,
                          referencedTable: $$RadiosTableReferences
                              ._telemetrySamplesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$RadiosTableReferences(
                                db,
                                table,
                                p0,
                              ).telemetrySamplesRefs,
                          currentColumn: 'public_key',
                          referencedColumn: 'radio_key',
                          typedResults: items,
                        ),
                      if (radioStatsSamplesRefs)
                        await $_getPrefetchedDataByColumns<
                          Radio,
                          $RadiosTable,
                          RadioStatsSample,
                          $RadioStatsSamplesTable
                        >(
                          currentTable: table,
                          referencedTable: $$RadiosTableReferences
                              ._radioStatsSamplesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$RadiosTableReferences(
                                db,
                                table,
                                p0,
                              ).radioStatsSamplesRefs,
                          currentColumn: 'public_key',
                          referencedColumn: 'radio_key',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$RadiosTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $RadiosTable,
      Radio,
      $$RadiosTableFilterComposer,
      $$RadiosTableOrderingComposer,
      $$RadiosTableAnnotationComposer,
      $$RadiosTableCreateCompanionBuilder,
      $$RadiosTableUpdateCompanionBuilder,
      (Radio, $$RadiosTableReferences),
      Radio,
      PrefetchHooks Function({
        bool contactsRefs,
        bool channelsRefs,
        bool messagesRefs,
        bool threadStatesRefs,
        bool discoveredRefs,
        bool telemetrySamplesRefs,
        bool radioStatsSamplesRefs,
      })
    >;
typedef $$ContactsTableCreateCompanionBuilder = ContactsCompanion Function({
  required String radioKey,
  required String publicKey,
  required String name,
  required int type,
  required int flags,
  required int outPathLength,
  required Uint8List outPath,
  required int lastAdvert,
  Value<double?> latitude,
  Value<double?> longitude,
  required int lastModified,
  Value<int> rowid,
});
typedef $$ContactsTableUpdateCompanionBuilder = ContactsCompanion Function({
  Value<String> radioKey,
  Value<String> publicKey,
  Value<String> name,
  Value<int> type,
  Value<int> flags,
  Value<int> outPathLength,
  Value<Uint8List> outPath,
  Value<int> lastAdvert,
  Value<double?> latitude,
  Value<double?> longitude,
  Value<int> lastModified,
  Value<int> rowid,
});

final class $$ContactsTableReferences
    extends BaseReferences<_$MeshDatabase, $ContactsTable, Contact> {
  $$ContactsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $RadiosTable _radioKeyTable(_$MeshDatabase db) =>
      db.radios.createAlias('contacts__radio_key__radios__public_key');

  $$RadiosTableProcessedTableManager get radioKey {
    final $_column = $_itemColumn<String>('radio_key')!;

    final manager = $$RadiosTableTableManager(
      $_db,
      $_db.radios,
    ).filter((f) => f.publicKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_radioKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$ContactsTableFilterComposer
    extends Composer<_$MeshDatabase, $ContactsTable> {
  $$ContactsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get flags => $composableBuilder(
    column: $table.flags,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get outPathLength => $composableBuilder(
    column: $table.outPathLength,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get outPath => $composableBuilder(
    column: $table.outPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastAdvert => $composableBuilder(
    column: $table.lastAdvert,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastModified => $composableBuilder(
    column: $table.lastModified,
    builder: (column) => ColumnFilters(column),
  );

  $$RadiosTableFilterComposer get radioKey {
    final $$RadiosTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableFilterComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ContactsTableOrderingComposer
    extends Composer<_$MeshDatabase, $ContactsTable> {
  $$ContactsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get flags => $composableBuilder(
    column: $table.flags,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get outPathLength => $composableBuilder(
    column: $table.outPathLength,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get outPath => $composableBuilder(
    column: $table.outPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastAdvert => $composableBuilder(
    column: $table.lastAdvert,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastModified => $composableBuilder(
    column: $table.lastModified,
    builder: (column) => ColumnOrderings(column),
  );

  $$RadiosTableOrderingComposer get radioKey {
    final $$RadiosTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableOrderingComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ContactsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $ContactsTable> {
  $$ContactsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get publicKey =>
      $composableBuilder(column: $table.publicKey, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<int> get flags =>
      $composableBuilder(column: $table.flags, builder: (column) => column);

  GeneratedColumn<int> get outPathLength => $composableBuilder(
    column: $table.outPathLength,
    builder: (column) => column,
  );

  GeneratedColumn<Uint8List> get outPath =>
      $composableBuilder(column: $table.outPath, builder: (column) => column);

  GeneratedColumn<int> get lastAdvert => $composableBuilder(
    column: $table.lastAdvert,
    builder: (column) => column,
  );

  GeneratedColumn<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => column);

  GeneratedColumn<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => column);

  GeneratedColumn<int> get lastModified => $composableBuilder(
    column: $table.lastModified,
    builder: (column) => column,
  );

  $$RadiosTableAnnotationComposer get radioKey {
    final $$RadiosTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableAnnotationComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ContactsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $ContactsTable,
          Contact,
          $$ContactsTableFilterComposer,
          $$ContactsTableOrderingComposer,
          $$ContactsTableAnnotationComposer,
          $$ContactsTableCreateCompanionBuilder,
          $$ContactsTableUpdateCompanionBuilder,
          (Contact, $$ContactsTableReferences),
          Contact,
          PrefetchHooks Function({bool radioKey})
        > {
  $$ContactsTableTableManager(_$MeshDatabase db, $ContactsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ContactsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ContactsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ContactsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> radioKey = const Value.absent(),
                Value<String> publicKey = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> type = const Value.absent(),
                Value<int> flags = const Value.absent(),
                Value<int> outPathLength = const Value.absent(),
                Value<Uint8List> outPath = const Value.absent(),
                Value<int> lastAdvert = const Value.absent(),
                Value<double?> latitude = const Value.absent(),
                Value<double?> longitude = const Value.absent(),
                Value<int> lastModified = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ContactsCompanion(
                radioKey: radioKey,
                publicKey: publicKey,
                name: name,
                type: type,
                flags: flags,
                outPathLength: outPathLength,
                outPath: outPath,
                lastAdvert: lastAdvert,
                latitude: latitude,
                longitude: longitude,
                lastModified: lastModified,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String radioKey,
                required String publicKey,
                required String name,
                required int type,
                required int flags,
                required int outPathLength,
                required Uint8List outPath,
                required int lastAdvert,
                Value<double?> latitude = const Value.absent(),
                Value<double?> longitude = const Value.absent(),
                required int lastModified,
                Value<int> rowid = const Value.absent(),
              }) => ContactsCompanion.insert(
                radioKey: radioKey,
                publicKey: publicKey,
                name: name,
                type: type,
                flags: flags,
                outPathLength: outPathLength,
                outPath: outPath,
                lastAdvert: lastAdvert,
                latitude: latitude,
                longitude: longitude,
                lastModified: lastModified,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ContactsTable, Contact>(table),
                  $$ContactsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({radioKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (radioKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.radioKey,
                        referencedTable: $$ContactsTableReferences
                            ._radioKeyTable(db),
                        referencedColumn: $$ContactsTableReferences
                            ._radioKeyTable(db)
                            .publicKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ContactsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $ContactsTable,
      Contact,
      $$ContactsTableFilterComposer,
      $$ContactsTableOrderingComposer,
      $$ContactsTableAnnotationComposer,
      $$ContactsTableCreateCompanionBuilder,
      $$ContactsTableUpdateCompanionBuilder,
      (Contact, $$ContactsTableReferences),
      Contact,
      PrefetchHooks Function({bool radioKey})
    >;
typedef $$ChannelsTableCreateCompanionBuilder = ChannelsCompanion Function({
  required String radioKey,
  required int slot,
  required String name,
  required Uint8List secret,
  Value<int> rowid,
});
typedef $$ChannelsTableUpdateCompanionBuilder = ChannelsCompanion Function({
  Value<String> radioKey,
  Value<int> slot,
  Value<String> name,
  Value<Uint8List> secret,
  Value<int> rowid,
});

final class $$ChannelsTableReferences
    extends BaseReferences<_$MeshDatabase, $ChannelsTable, Channel> {
  $$ChannelsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $RadiosTable _radioKeyTable(_$MeshDatabase db) =>
      db.radios.createAlias('channels__radio_key__radios__public_key');

  $$RadiosTableProcessedTableManager get radioKey {
    final $_column = $_itemColumn<String>('radio_key')!;

    final manager = $$RadiosTableTableManager(
      $_db,
      $_db.radios,
    ).filter((f) => f.publicKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_radioKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$ChannelsTableFilterComposer
    extends Composer<_$MeshDatabase, $ChannelsTable> {
  $$ChannelsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get slot => $composableBuilder(
    column: $table.slot,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get secret => $composableBuilder(
    column: $table.secret,
    builder: (column) => ColumnFilters(column),
  );

  $$RadiosTableFilterComposer get radioKey {
    final $$RadiosTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableFilterComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ChannelsTableOrderingComposer
    extends Composer<_$MeshDatabase, $ChannelsTable> {
  $$ChannelsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get slot => $composableBuilder(
    column: $table.slot,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get secret => $composableBuilder(
    column: $table.secret,
    builder: (column) => ColumnOrderings(column),
  );

  $$RadiosTableOrderingComposer get radioKey {
    final $$RadiosTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableOrderingComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ChannelsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $ChannelsTable> {
  $$ChannelsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get slot =>
      $composableBuilder(column: $table.slot, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<Uint8List> get secret =>
      $composableBuilder(column: $table.secret, builder: (column) => column);

  $$RadiosTableAnnotationComposer get radioKey {
    final $$RadiosTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableAnnotationComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ChannelsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $ChannelsTable,
          Channel,
          $$ChannelsTableFilterComposer,
          $$ChannelsTableOrderingComposer,
          $$ChannelsTableAnnotationComposer,
          $$ChannelsTableCreateCompanionBuilder,
          $$ChannelsTableUpdateCompanionBuilder,
          (Channel, $$ChannelsTableReferences),
          Channel,
          PrefetchHooks Function({bool radioKey})
        > {
  $$ChannelsTableTableManager(_$MeshDatabase db, $ChannelsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChannelsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChannelsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChannelsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> radioKey = const Value.absent(),
                Value<int> slot = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<Uint8List> secret = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChannelsCompanion(
                radioKey: radioKey,
                slot: slot,
                name: name,
                secret: secret,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String radioKey,
                required int slot,
                required String name,
                required Uint8List secret,
                Value<int> rowid = const Value.absent(),
              }) => ChannelsCompanion.insert(
                radioKey: radioKey,
                slot: slot,
                name: name,
                secret: secret,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ChannelsTable, Channel>(table),
                  $$ChannelsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({radioKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (radioKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.radioKey,
                        referencedTable: $$ChannelsTableReferences
                            ._radioKeyTable(db),
                        referencedColumn: $$ChannelsTableReferences
                            ._radioKeyTable(db)
                            .publicKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ChannelsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $ChannelsTable,
      Channel,
      $$ChannelsTableFilterComposer,
      $$ChannelsTableOrderingComposer,
      $$ChannelsTableAnnotationComposer,
      $$ChannelsTableCreateCompanionBuilder,
      $$ChannelsTableUpdateCompanionBuilder,
      (Channel, $$ChannelsTableReferences),
      Channel,
      PrefetchHooks Function({bool radioKey})
    >;
typedef $$MessagesTableCreateCompanionBuilder = MessagesCompanion Function({
  Value<int> id,
  required String radioKey,
  required MessageKind kind,
  required String thread,
  required bool outgoing,
  required String body,
  Value<String?> senderName,
  required int sentAt,
  required int storedAt,
  required MessageStatus status,
  Value<int> attempts,
  Value<int?> ackCode,
  Value<bool?> flooded,
  Value<int?> pathLength,
  Value<double?> snr,
  Value<int> textType,
  Value<String?> authorPrefix,
  Value<String?> region,
  Value<String?> signer,
  Value<bool?> signatureValid,
  Value<String?> dedupeKey,
  Value<String?> hiddenBy,
});
typedef $$MessagesTableUpdateCompanionBuilder = MessagesCompanion Function({
  Value<int> id,
  Value<String> radioKey,
  Value<MessageKind> kind,
  Value<String> thread,
  Value<bool> outgoing,
  Value<String> body,
  Value<String?> senderName,
  Value<int> sentAt,
  Value<int> storedAt,
  Value<MessageStatus> status,
  Value<int> attempts,
  Value<int?> ackCode,
  Value<bool?> flooded,
  Value<int?> pathLength,
  Value<double?> snr,
  Value<int> textType,
  Value<String?> authorPrefix,
  Value<String?> region,
  Value<String?> signer,
  Value<bool?> signatureValid,
  Value<String?> dedupeKey,
  Value<String?> hiddenBy,
});

final class $$MessagesTableReferences
    extends BaseReferences<_$MeshDatabase, $MessagesTable, Message> {
  $$MessagesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $RadiosTable _radioKeyTable(_$MeshDatabase db) =>
      db.radios.createAlias('messages__radio_key__radios__public_key');

  $$RadiosTableProcessedTableManager get radioKey {
    final $_column = $_itemColumn<String>('radio_key')!;

    final manager = $$RadiosTableTableManager(
      $_db,
      $_db.radios,
    ).filter((f) => f.publicKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_radioKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$MessagesTableFilterComposer
    extends Composer<_$MeshDatabase, $MessagesTable> {
  $$MessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<MessageKind, MessageKind, int> get kind =>
      $composableBuilder(
        column: $table.kind,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnFilters<String> get thread => $composableBuilder(
    column: $table.thread,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get outgoing => $composableBuilder(
    column: $table.outgoing,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get senderName => $composableBuilder(
    column: $table.senderName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sentAt => $composableBuilder(
    column: $table.sentAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get storedAt => $composableBuilder(
    column: $table.storedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<MessageStatus, MessageStatus, int>
  get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnWithTypeConverterFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get ackCode => $composableBuilder(
    column: $table.ackCode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get flooded => $composableBuilder(
    column: $table.flooded,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pathLength => $composableBuilder(
    column: $table.pathLength,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get snr => $composableBuilder(
    column: $table.snr,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get textType => $composableBuilder(
    column: $table.textType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get authorPrefix => $composableBuilder(
    column: $table.authorPrefix,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get region => $composableBuilder(
    column: $table.region,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get signer => $composableBuilder(
    column: $table.signer,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get signatureValid => $composableBuilder(
    column: $table.signatureValid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get dedupeKey => $composableBuilder(
    column: $table.dedupeKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get hiddenBy => $composableBuilder(
    column: $table.hiddenBy,
    builder: (column) => ColumnFilters(column),
  );

  $$RadiosTableFilterComposer get radioKey {
    final $$RadiosTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableFilterComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$MessagesTableOrderingComposer
    extends Composer<_$MeshDatabase, $MessagesTable> {
  $$MessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get thread => $composableBuilder(
    column: $table.thread,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get outgoing => $composableBuilder(
    column: $table.outgoing,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get senderName => $composableBuilder(
    column: $table.senderName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sentAt => $composableBuilder(
    column: $table.sentAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get storedAt => $composableBuilder(
    column: $table.storedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get ackCode => $composableBuilder(
    column: $table.ackCode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get flooded => $composableBuilder(
    column: $table.flooded,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pathLength => $composableBuilder(
    column: $table.pathLength,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get snr => $composableBuilder(
    column: $table.snr,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get textType => $composableBuilder(
    column: $table.textType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get authorPrefix => $composableBuilder(
    column: $table.authorPrefix,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get region => $composableBuilder(
    column: $table.region,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get signer => $composableBuilder(
    column: $table.signer,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get signatureValid => $composableBuilder(
    column: $table.signatureValid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get dedupeKey => $composableBuilder(
    column: $table.dedupeKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get hiddenBy => $composableBuilder(
    column: $table.hiddenBy,
    builder: (column) => ColumnOrderings(column),
  );

  $$RadiosTableOrderingComposer get radioKey {
    final $$RadiosTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableOrderingComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$MessagesTableAnnotationComposer
    extends Composer<_$MeshDatabase, $MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumnWithTypeConverter<MessageKind, int> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get thread =>
      $composableBuilder(column: $table.thread, builder: (column) => column);

  GeneratedColumn<bool> get outgoing =>
      $composableBuilder(column: $table.outgoing, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<String> get senderName => $composableBuilder(
    column: $table.senderName,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sentAt =>
      $composableBuilder(column: $table.sentAt, builder: (column) => column);

  GeneratedColumn<int> get storedAt =>
      $composableBuilder(column: $table.storedAt, builder: (column) => column);

  GeneratedColumnWithTypeConverter<MessageStatus, int> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<int> get ackCode =>
      $composableBuilder(column: $table.ackCode, builder: (column) => column);

  GeneratedColumn<bool> get flooded =>
      $composableBuilder(column: $table.flooded, builder: (column) => column);

  GeneratedColumn<int> get pathLength => $composableBuilder(
    column: $table.pathLength,
    builder: (column) => column,
  );

  GeneratedColumn<double> get snr =>
      $composableBuilder(column: $table.snr, builder: (column) => column);

  GeneratedColumn<int> get textType =>
      $composableBuilder(column: $table.textType, builder: (column) => column);

  GeneratedColumn<String> get authorPrefix => $composableBuilder(
    column: $table.authorPrefix,
    builder: (column) => column,
  );

  GeneratedColumn<String> get region =>
      $composableBuilder(column: $table.region, builder: (column) => column);

  GeneratedColumn<String> get signer =>
      $composableBuilder(column: $table.signer, builder: (column) => column);

  GeneratedColumn<bool> get signatureValid => $composableBuilder(
    column: $table.signatureValid,
    builder: (column) => column,
  );

  GeneratedColumn<String> get dedupeKey =>
      $composableBuilder(column: $table.dedupeKey, builder: (column) => column);

  GeneratedColumn<String> get hiddenBy =>
      $composableBuilder(column: $table.hiddenBy, builder: (column) => column);

  $$RadiosTableAnnotationComposer get radioKey {
    final $$RadiosTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableAnnotationComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$MessagesTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $MessagesTable,
          Message,
          $$MessagesTableFilterComposer,
          $$MessagesTableOrderingComposer,
          $$MessagesTableAnnotationComposer,
          $$MessagesTableCreateCompanionBuilder,
          $$MessagesTableUpdateCompanionBuilder,
          (Message, $$MessagesTableReferences),
          Message,
          PrefetchHooks Function({bool radioKey})
        > {
  $$MessagesTableTableManager(_$MeshDatabase db, $MessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> radioKey = const Value.absent(),
                Value<MessageKind> kind = const Value.absent(),
                Value<String> thread = const Value.absent(),
                Value<bool> outgoing = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<String?> senderName = const Value.absent(),
                Value<int> sentAt = const Value.absent(),
                Value<int> storedAt = const Value.absent(),
                Value<MessageStatus> status = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<int?> ackCode = const Value.absent(),
                Value<bool?> flooded = const Value.absent(),
                Value<int?> pathLength = const Value.absent(),
                Value<double?> snr = const Value.absent(),
                Value<int> textType = const Value.absent(),
                Value<String?> authorPrefix = const Value.absent(),
                Value<String?> region = const Value.absent(),
                Value<String?> signer = const Value.absent(),
                Value<bool?> signatureValid = const Value.absent(),
                Value<String?> dedupeKey = const Value.absent(),
                Value<String?> hiddenBy = const Value.absent(),
              }) => MessagesCompanion(
                id: id,
                radioKey: radioKey,
                kind: kind,
                thread: thread,
                outgoing: outgoing,
                body: body,
                senderName: senderName,
                sentAt: sentAt,
                storedAt: storedAt,
                status: status,
                attempts: attempts,
                ackCode: ackCode,
                flooded: flooded,
                pathLength: pathLength,
                snr: snr,
                textType: textType,
                authorPrefix: authorPrefix,
                region: region,
                signer: signer,
                signatureValid: signatureValid,
                dedupeKey: dedupeKey,
                hiddenBy: hiddenBy,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String radioKey,
                required MessageKind kind,
                required String thread,
                required bool outgoing,
                required String body,
                Value<String?> senderName = const Value.absent(),
                required int sentAt,
                required int storedAt,
                required MessageStatus status,
                Value<int> attempts = const Value.absent(),
                Value<int?> ackCode = const Value.absent(),
                Value<bool?> flooded = const Value.absent(),
                Value<int?> pathLength = const Value.absent(),
                Value<double?> snr = const Value.absent(),
                Value<int> textType = const Value.absent(),
                Value<String?> authorPrefix = const Value.absent(),
                Value<String?> region = const Value.absent(),
                Value<String?> signer = const Value.absent(),
                Value<bool?> signatureValid = const Value.absent(),
                Value<String?> dedupeKey = const Value.absent(),
                Value<String?> hiddenBy = const Value.absent(),
              }) => MessagesCompanion.insert(
                id: id,
                radioKey: radioKey,
                kind: kind,
                thread: thread,
                outgoing: outgoing,
                body: body,
                senderName: senderName,
                sentAt: sentAt,
                storedAt: storedAt,
                status: status,
                attempts: attempts,
                ackCode: ackCode,
                flooded: flooded,
                pathLength: pathLength,
                snr: snr,
                textType: textType,
                authorPrefix: authorPrefix,
                region: region,
                signer: signer,
                signatureValid: signatureValid,
                dedupeKey: dedupeKey,
                hiddenBy: hiddenBy,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$MessagesTable, Message>(table),
                  $$MessagesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({radioKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (radioKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.radioKey,
                        referencedTable: $$MessagesTableReferences
                            ._radioKeyTable(db),
                        referencedColumn: $$MessagesTableReferences
                            ._radioKeyTable(db)
                            .publicKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$MessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $MessagesTable,
      Message,
      $$MessagesTableFilterComposer,
      $$MessagesTableOrderingComposer,
      $$MessagesTableAnnotationComposer,
      $$MessagesTableCreateCompanionBuilder,
      $$MessagesTableUpdateCompanionBuilder,
      (Message, $$MessagesTableReferences),
      Message,
      PrefetchHooks Function({bool radioKey})
    >;
typedef $$SettingsTableCreateCompanionBuilder = SettingsCompanion Function({
  required String key,
  required String value,
  Value<int> rowid,
});
typedef $$SettingsTableUpdateCompanionBuilder = SettingsCompanion Function({
  Value<String> key,
  Value<String> value,
  Value<int> rowid,
});

class $$SettingsTableFilterComposer
    extends Composer<_$MeshDatabase, $SettingsTable> {
  $$SettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SettingsTableOrderingComposer
    extends Composer<_$MeshDatabase, $SettingsTable> {
  $$SettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SettingsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $SettingsTable> {
  $$SettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$SettingsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $SettingsTable,
          Setting,
          $$SettingsTableFilterComposer,
          $$SettingsTableOrderingComposer,
          $$SettingsTableAnnotationComposer,
          $$SettingsTableCreateCompanionBuilder,
          $$SettingsTableUpdateCompanionBuilder,
          (Setting, BaseReferences<_$MeshDatabase, $SettingsTable, Setting>),
          Setting,
          PrefetchHooks Function()
        > {
  $$SettingsTableTableManager(_$MeshDatabase db, $SettingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SettingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => SettingsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback: ({
            required String key,
            required String value,
            Value<int> rowid = const Value.absent(),
          }) => SettingsCompanion.insert(key: key, value: value, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SettingsTable, Setting>(table),
                  BaseReferences<_$MeshDatabase, $SettingsTable, Setting>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $SettingsTable,
      Setting,
      $$SettingsTableFilterComposer,
      $$SettingsTableOrderingComposer,
      $$SettingsTableAnnotationComposer,
      $$SettingsTableCreateCompanionBuilder,
      $$SettingsTableUpdateCompanionBuilder,
      (Setting, BaseReferences<_$MeshDatabase, $SettingsTable, Setting>),
      Setting,
      PrefetchHooks Function()
    >;
typedef $$ThreadStatesTableCreateCompanionBuilder =
    ThreadStatesCompanion Function({
      required String radioKey,
      required String thread,
      Value<int> lastReadId,
      Value<bool> muted,
      Value<bool> silent,
      Value<int> rowid,
    });
typedef $$ThreadStatesTableUpdateCompanionBuilder =
    ThreadStatesCompanion Function({
      Value<String> radioKey,
      Value<String> thread,
      Value<int> lastReadId,
      Value<bool> muted,
      Value<bool> silent,
      Value<int> rowid,
    });

final class $$ThreadStatesTableReferences
    extends BaseReferences<_$MeshDatabase, $ThreadStatesTable, ThreadState> {
  $$ThreadStatesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $RadiosTable _radioKeyTable(_$MeshDatabase db) =>
      db.radios.createAlias('thread_states__radio_key__radios__public_key');

  $$RadiosTableProcessedTableManager get radioKey {
    final $_column = $_itemColumn<String>('radio_key')!;

    final manager = $$RadiosTableTableManager(
      $_db,
      $_db.radios,
    ).filter((f) => f.publicKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_radioKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$ThreadStatesTableFilterComposer
    extends Composer<_$MeshDatabase, $ThreadStatesTable> {
  $$ThreadStatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get thread => $composableBuilder(
    column: $table.thread,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastReadId => $composableBuilder(
    column: $table.lastReadId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get muted => $composableBuilder(
    column: $table.muted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get silent => $composableBuilder(
    column: $table.silent,
    builder: (column) => ColumnFilters(column),
  );

  $$RadiosTableFilterComposer get radioKey {
    final $$RadiosTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableFilterComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ThreadStatesTableOrderingComposer
    extends Composer<_$MeshDatabase, $ThreadStatesTable> {
  $$ThreadStatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get thread => $composableBuilder(
    column: $table.thread,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastReadId => $composableBuilder(
    column: $table.lastReadId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get muted => $composableBuilder(
    column: $table.muted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get silent => $composableBuilder(
    column: $table.silent,
    builder: (column) => ColumnOrderings(column),
  );

  $$RadiosTableOrderingComposer get radioKey {
    final $$RadiosTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableOrderingComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ThreadStatesTableAnnotationComposer
    extends Composer<_$MeshDatabase, $ThreadStatesTable> {
  $$ThreadStatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get thread =>
      $composableBuilder(column: $table.thread, builder: (column) => column);

  GeneratedColumn<int> get lastReadId => $composableBuilder(
    column: $table.lastReadId,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get muted =>
      $composableBuilder(column: $table.muted, builder: (column) => column);

  GeneratedColumn<bool> get silent =>
      $composableBuilder(column: $table.silent, builder: (column) => column);

  $$RadiosTableAnnotationComposer get radioKey {
    final $$RadiosTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableAnnotationComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ThreadStatesTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $ThreadStatesTable,
          ThreadState,
          $$ThreadStatesTableFilterComposer,
          $$ThreadStatesTableOrderingComposer,
          $$ThreadStatesTableAnnotationComposer,
          $$ThreadStatesTableCreateCompanionBuilder,
          $$ThreadStatesTableUpdateCompanionBuilder,
          (ThreadState, $$ThreadStatesTableReferences),
          ThreadState,
          PrefetchHooks Function({bool radioKey})
        > {
  $$ThreadStatesTableTableManager(_$MeshDatabase db, $ThreadStatesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ThreadStatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ThreadStatesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ThreadStatesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> radioKey = const Value.absent(),
                Value<String> thread = const Value.absent(),
                Value<int> lastReadId = const Value.absent(),
                Value<bool> muted = const Value.absent(),
                Value<bool> silent = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ThreadStatesCompanion(
                radioKey: radioKey,
                thread: thread,
                lastReadId: lastReadId,
                muted: muted,
                silent: silent,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String radioKey,
                required String thread,
                Value<int> lastReadId = const Value.absent(),
                Value<bool> muted = const Value.absent(),
                Value<bool> silent = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ThreadStatesCompanion.insert(
                radioKey: radioKey,
                thread: thread,
                lastReadId: lastReadId,
                muted: muted,
                silent: silent,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ThreadStatesTable, ThreadState>(table),
                  $$ThreadStatesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({radioKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (radioKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.radioKey,
                        referencedTable: $$ThreadStatesTableReferences
                            ._radioKeyTable(db),
                        referencedColumn: $$ThreadStatesTableReferences
                            ._radioKeyTable(db)
                            .publicKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ThreadStatesTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $ThreadStatesTable,
      ThreadState,
      $$ThreadStatesTableFilterComposer,
      $$ThreadStatesTableOrderingComposer,
      $$ThreadStatesTableAnnotationComposer,
      $$ThreadStatesTableCreateCompanionBuilder,
      $$ThreadStatesTableUpdateCompanionBuilder,
      (ThreadState, $$ThreadStatesTableReferences),
      ThreadState,
      PrefetchHooks Function({bool radioKey})
    >;
typedef $$DiscoveredTableCreateCompanionBuilder = DiscoveredCompanion Function({
  required String radioKey,
  required String publicKey,
  required String name,
  required int type,
  Value<double?> latitude,
  Value<double?> longitude,
  required int lastAdvert,
  required int heardAt,
  Value<int> rowid,
});
typedef $$DiscoveredTableUpdateCompanionBuilder = DiscoveredCompanion Function({
  Value<String> radioKey,
  Value<String> publicKey,
  Value<String> name,
  Value<int> type,
  Value<double?> latitude,
  Value<double?> longitude,
  Value<int> lastAdvert,
  Value<int> heardAt,
  Value<int> rowid,
});

final class $$DiscoveredTableReferences
    extends BaseReferences<_$MeshDatabase, $DiscoveredTable, DiscoveredData> {
  $$DiscoveredTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $RadiosTable _radioKeyTable(_$MeshDatabase db) =>
      db.radios.createAlias('discovered__radio_key__radios__public_key');

  $$RadiosTableProcessedTableManager get radioKey {
    final $_column = $_itemColumn<String>('radio_key')!;

    final manager = $$RadiosTableTableManager(
      $_db,
      $_db.radios,
    ).filter((f) => f.publicKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_radioKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$DiscoveredTableFilterComposer
    extends Composer<_$MeshDatabase, $DiscoveredTable> {
  $$DiscoveredTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastAdvert => $composableBuilder(
    column: $table.lastAdvert,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get heardAt => $composableBuilder(
    column: $table.heardAt,
    builder: (column) => ColumnFilters(column),
  );

  $$RadiosTableFilterComposer get radioKey {
    final $$RadiosTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableFilterComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DiscoveredTableOrderingComposer
    extends Composer<_$MeshDatabase, $DiscoveredTable> {
  $$DiscoveredTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get publicKey => $composableBuilder(
    column: $table.publicKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastAdvert => $composableBuilder(
    column: $table.lastAdvert,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get heardAt => $composableBuilder(
    column: $table.heardAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$RadiosTableOrderingComposer get radioKey {
    final $$RadiosTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableOrderingComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DiscoveredTableAnnotationComposer
    extends Composer<_$MeshDatabase, $DiscoveredTable> {
  $$DiscoveredTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get publicKey =>
      $composableBuilder(column: $table.publicKey, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => column);

  GeneratedColumn<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => column);

  GeneratedColumn<int> get lastAdvert => $composableBuilder(
    column: $table.lastAdvert,
    builder: (column) => column,
  );

  GeneratedColumn<int> get heardAt =>
      $composableBuilder(column: $table.heardAt, builder: (column) => column);

  $$RadiosTableAnnotationComposer get radioKey {
    final $$RadiosTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableAnnotationComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DiscoveredTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $DiscoveredTable,
          DiscoveredData,
          $$DiscoveredTableFilterComposer,
          $$DiscoveredTableOrderingComposer,
          $$DiscoveredTableAnnotationComposer,
          $$DiscoveredTableCreateCompanionBuilder,
          $$DiscoveredTableUpdateCompanionBuilder,
          (DiscoveredData, $$DiscoveredTableReferences),
          DiscoveredData,
          PrefetchHooks Function({bool radioKey})
        > {
  $$DiscoveredTableTableManager(_$MeshDatabase db, $DiscoveredTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DiscoveredTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DiscoveredTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DiscoveredTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> radioKey = const Value.absent(),
                Value<String> publicKey = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> type = const Value.absent(),
                Value<double?> latitude = const Value.absent(),
                Value<double?> longitude = const Value.absent(),
                Value<int> lastAdvert = const Value.absent(),
                Value<int> heardAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DiscoveredCompanion(
                radioKey: radioKey,
                publicKey: publicKey,
                name: name,
                type: type,
                latitude: latitude,
                longitude: longitude,
                lastAdvert: lastAdvert,
                heardAt: heardAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String radioKey,
                required String publicKey,
                required String name,
                required int type,
                Value<double?> latitude = const Value.absent(),
                Value<double?> longitude = const Value.absent(),
                required int lastAdvert,
                required int heardAt,
                Value<int> rowid = const Value.absent(),
              }) => DiscoveredCompanion.insert(
                radioKey: radioKey,
                publicKey: publicKey,
                name: name,
                type: type,
                latitude: latitude,
                longitude: longitude,
                lastAdvert: lastAdvert,
                heardAt: heardAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DiscoveredTable, DiscoveredData>(table),
                  $$DiscoveredTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({radioKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (radioKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.radioKey,
                        referencedTable: $$DiscoveredTableReferences
                            ._radioKeyTable(db),
                        referencedColumn: $$DiscoveredTableReferences
                            ._radioKeyTable(db)
                            .publicKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$DiscoveredTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $DiscoveredTable,
      DiscoveredData,
      $$DiscoveredTableFilterComposer,
      $$DiscoveredTableOrderingComposer,
      $$DiscoveredTableAnnotationComposer,
      $$DiscoveredTableCreateCompanionBuilder,
      $$DiscoveredTableUpdateCompanionBuilder,
      (DiscoveredData, $$DiscoveredTableReferences),
      DiscoveredData,
      PrefetchHooks Function({bool radioKey})
    >;
typedef $$TelemetrySamplesTableCreateCompanionBuilder =
    TelemetrySamplesCompanion Function({
      Value<int> id,
      required String radioKey,
      required String nodeKey,
      required int at,
      required Uint8List data,
    });
typedef $$TelemetrySamplesTableUpdateCompanionBuilder =
    TelemetrySamplesCompanion Function({
      Value<int> id,
      Value<String> radioKey,
      Value<String> nodeKey,
      Value<int> at,
      Value<Uint8List> data,
    });

final class $$TelemetrySamplesTableReferences
    extends
        BaseReferences<
          _$MeshDatabase,
          $TelemetrySamplesTable,
          TelemetrySample
        > {
  $$TelemetrySamplesTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $RadiosTable _radioKeyTable(_$MeshDatabase db) =>
      db.radios.createAlias('telemetry_samples__radio_key__radios__public_key');

  $$RadiosTableProcessedTableManager get radioKey {
    final $_column = $_itemColumn<String>('radio_key')!;

    final manager = $$RadiosTableTableManager(
      $_db,
      $_db.radios,
    ).filter((f) => f.publicKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_radioKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$TelemetrySamplesTableFilterComposer
    extends Composer<_$MeshDatabase, $TelemetrySamplesTable> {
  $$TelemetrySamplesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nodeKey => $composableBuilder(
    column: $table.nodeKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => ColumnFilters(column),
  );

  $$RadiosTableFilterComposer get radioKey {
    final $$RadiosTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableFilterComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TelemetrySamplesTableOrderingComposer
    extends Composer<_$MeshDatabase, $TelemetrySamplesTable> {
  $$TelemetrySamplesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nodeKey => $composableBuilder(
    column: $table.nodeKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => ColumnOrderings(column),
  );

  $$RadiosTableOrderingComposer get radioKey {
    final $$RadiosTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableOrderingComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TelemetrySamplesTableAnnotationComposer
    extends Composer<_$MeshDatabase, $TelemetrySamplesTable> {
  $$TelemetrySamplesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get nodeKey =>
      $composableBuilder(column: $table.nodeKey, builder: (column) => column);

  GeneratedColumn<int> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<Uint8List> get data =>
      $composableBuilder(column: $table.data, builder: (column) => column);

  $$RadiosTableAnnotationComposer get radioKey {
    final $$RadiosTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableAnnotationComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TelemetrySamplesTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $TelemetrySamplesTable,
          TelemetrySample,
          $$TelemetrySamplesTableFilterComposer,
          $$TelemetrySamplesTableOrderingComposer,
          $$TelemetrySamplesTableAnnotationComposer,
          $$TelemetrySamplesTableCreateCompanionBuilder,
          $$TelemetrySamplesTableUpdateCompanionBuilder,
          (TelemetrySample, $$TelemetrySamplesTableReferences),
          TelemetrySample,
          PrefetchHooks Function({bool radioKey})
        > {
  $$TelemetrySamplesTableTableManager(
    _$MeshDatabase db,
    $TelemetrySamplesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TelemetrySamplesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TelemetrySamplesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TelemetrySamplesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> radioKey = const Value.absent(),
                Value<String> nodeKey = const Value.absent(),
                Value<int> at = const Value.absent(),
                Value<Uint8List> data = const Value.absent(),
              }) => TelemetrySamplesCompanion(
                id: id,
                radioKey: radioKey,
                nodeKey: nodeKey,
                at: at,
                data: data,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String radioKey,
                required String nodeKey,
                required int at,
                required Uint8List data,
              }) => TelemetrySamplesCompanion.insert(
                id: id,
                radioKey: radioKey,
                nodeKey: nodeKey,
                at: at,
                data: data,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TelemetrySamplesTable, TelemetrySample>(table),
                  $$TelemetrySamplesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({radioKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (radioKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.radioKey,
                        referencedTable: $$TelemetrySamplesTableReferences
                            ._radioKeyTable(db),
                        referencedColumn: $$TelemetrySamplesTableReferences
                            ._radioKeyTable(db)
                            .publicKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$TelemetrySamplesTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $TelemetrySamplesTable,
      TelemetrySample,
      $$TelemetrySamplesTableFilterComposer,
      $$TelemetrySamplesTableOrderingComposer,
      $$TelemetrySamplesTableAnnotationComposer,
      $$TelemetrySamplesTableCreateCompanionBuilder,
      $$TelemetrySamplesTableUpdateCompanionBuilder,
      (TelemetrySample, $$TelemetrySamplesTableReferences),
      TelemetrySample,
      PrefetchHooks Function({bool radioKey})
    >;
typedef $$RadioStatsSamplesTableCreateCompanionBuilder =
    RadioStatsSamplesCompanion Function({
      Value<int> id,
      required String radioKey,
      required int at,
      required int noiseFloor,
      required int lastRssi,
      required double lastSnr,
      required int txAirSeconds,
      required int rxAirSeconds,
    });
typedef $$RadioStatsSamplesTableUpdateCompanionBuilder =
    RadioStatsSamplesCompanion Function({
      Value<int> id,
      Value<String> radioKey,
      Value<int> at,
      Value<int> noiseFloor,
      Value<int> lastRssi,
      Value<double> lastSnr,
      Value<int> txAirSeconds,
      Value<int> rxAirSeconds,
    });

final class $$RadioStatsSamplesTableReferences
    extends
        BaseReferences<
          _$MeshDatabase,
          $RadioStatsSamplesTable,
          RadioStatsSample
        > {
  $$RadioStatsSamplesTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $RadiosTable _radioKeyTable(_$MeshDatabase db) => db.radios
      .createAlias('radio_stats_samples__radio_key__radios__public_key');

  $$RadiosTableProcessedTableManager get radioKey {
    final $_column = $_itemColumn<String>('radio_key')!;

    final manager = $$RadiosTableTableManager(
      $_db,
      $_db.radios,
    ).filter((f) => f.publicKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_radioKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$RadioStatsSamplesTableFilterComposer
    extends Composer<_$MeshDatabase, $RadioStatsSamplesTable> {
  $$RadioStatsSamplesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get noiseFloor => $composableBuilder(
    column: $table.noiseFloor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastRssi => $composableBuilder(
    column: $table.lastRssi,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get lastSnr => $composableBuilder(
    column: $table.lastSnr,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get txAirSeconds => $composableBuilder(
    column: $table.txAirSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get rxAirSeconds => $composableBuilder(
    column: $table.rxAirSeconds,
    builder: (column) => ColumnFilters(column),
  );

  $$RadiosTableFilterComposer get radioKey {
    final $$RadiosTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableFilterComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RadioStatsSamplesTableOrderingComposer
    extends Composer<_$MeshDatabase, $RadioStatsSamplesTable> {
  $$RadioStatsSamplesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get noiseFloor => $composableBuilder(
    column: $table.noiseFloor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastRssi => $composableBuilder(
    column: $table.lastRssi,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get lastSnr => $composableBuilder(
    column: $table.lastSnr,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get txAirSeconds => $composableBuilder(
    column: $table.txAirSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get rxAirSeconds => $composableBuilder(
    column: $table.rxAirSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  $$RadiosTableOrderingComposer get radioKey {
    final $$RadiosTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableOrderingComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RadioStatsSamplesTableAnnotationComposer
    extends Composer<_$MeshDatabase, $RadioStatsSamplesTable> {
  $$RadioStatsSamplesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<int> get noiseFloor => $composableBuilder(
    column: $table.noiseFloor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lastRssi =>
      $composableBuilder(column: $table.lastRssi, builder: (column) => column);

  GeneratedColumn<double> get lastSnr =>
      $composableBuilder(column: $table.lastSnr, builder: (column) => column);

  GeneratedColumn<int> get txAirSeconds => $composableBuilder(
    column: $table.txAirSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<int> get rxAirSeconds => $composableBuilder(
    column: $table.rxAirSeconds,
    builder: (column) => column,
  );

  $$RadiosTableAnnotationComposer get radioKey {
    final $$RadiosTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.radioKey,
      referencedTable: $db.radios,
      getReferencedColumn: (t) => t.publicKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RadiosTableAnnotationComposer(
            $db: $db,
            $table: $db.radios,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RadioStatsSamplesTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $RadioStatsSamplesTable,
          RadioStatsSample,
          $$RadioStatsSamplesTableFilterComposer,
          $$RadioStatsSamplesTableOrderingComposer,
          $$RadioStatsSamplesTableAnnotationComposer,
          $$RadioStatsSamplesTableCreateCompanionBuilder,
          $$RadioStatsSamplesTableUpdateCompanionBuilder,
          (RadioStatsSample, $$RadioStatsSamplesTableReferences),
          RadioStatsSample,
          PrefetchHooks Function({bool radioKey})
        > {
  $$RadioStatsSamplesTableTableManager(
    _$MeshDatabase db,
    $RadioStatsSamplesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RadioStatsSamplesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RadioStatsSamplesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RadioStatsSamplesTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> radioKey = const Value.absent(),
                Value<int> at = const Value.absent(),
                Value<int> noiseFloor = const Value.absent(),
                Value<int> lastRssi = const Value.absent(),
                Value<double> lastSnr = const Value.absent(),
                Value<int> txAirSeconds = const Value.absent(),
                Value<int> rxAirSeconds = const Value.absent(),
              }) => RadioStatsSamplesCompanion(
                id: id,
                radioKey: radioKey,
                at: at,
                noiseFloor: noiseFloor,
                lastRssi: lastRssi,
                lastSnr: lastSnr,
                txAirSeconds: txAirSeconds,
                rxAirSeconds: rxAirSeconds,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String radioKey,
                required int at,
                required int noiseFloor,
                required int lastRssi,
                required double lastSnr,
                required int txAirSeconds,
                required int rxAirSeconds,
              }) => RadioStatsSamplesCompanion.insert(
                id: id,
                radioKey: radioKey,
                at: at,
                noiseFloor: noiseFloor,
                lastRssi: lastRssi,
                lastSnr: lastSnr,
                txAirSeconds: txAirSeconds,
                rxAirSeconds: rxAirSeconds,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RadioStatsSamplesTable, RadioStatsSample>(table),
                  $$RadioStatsSamplesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({radioKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (radioKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.radioKey,
                        referencedTable: $$RadioStatsSamplesTableReferences
                            ._radioKeyTable(db),
                        referencedColumn: $$RadioStatsSamplesTableReferences
                            ._radioKeyTable(db)
                            .publicKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$RadioStatsSamplesTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $RadioStatsSamplesTable,
      RadioStatsSample,
      $$RadioStatsSamplesTableFilterComposer,
      $$RadioStatsSamplesTableOrderingComposer,
      $$RadioStatsSamplesTableAnnotationComposer,
      $$RadioStatsSamplesTableCreateCompanionBuilder,
      $$RadioStatsSamplesTableUpdateCompanionBuilder,
      (RadioStatsSample, $$RadioStatsSamplesTableReferences),
      RadioStatsSample,
      PrefetchHooks Function({bool radioKey})
    >;
typedef $$TracksTableCreateCompanionBuilder = TracksCompanion Function({
  Value<int> id,
  required String name,
  required int startedAt,
  Value<int?> endedAt,
});
typedef $$TracksTableUpdateCompanionBuilder = TracksCompanion Function({
  Value<int> id,
  Value<String> name,
  Value<int> startedAt,
  Value<int?> endedAt,
});

final class $$TracksTableReferences
    extends BaseReferences<_$MeshDatabase, $TracksTable, Track> {
  $$TracksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$TrackPointsTable, List<TrackPoint>>
  _trackPointsRefsTable(_$MeshDatabase db) => MultiTypedResultKey.fromTable(
    db.trackPoints,
    aliasName: 'tracks__id__track_points__track',
  );

  $$TrackPointsTableProcessedTableManager get trackPointsRefs {
    final manager = $$TrackPointsTableTableManager(
      $_db,
      $_db.trackPoints,
    ).filter((f) => f.track.id.sqlEquals($_itemColumn<int>('id')!));

    final cache = $_typedResult.readTableOrNull(_trackPointsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$TracksTableFilterComposer
    extends Composer<_$MeshDatabase, $TracksTable> {
  $$TracksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endedAt => $composableBuilder(
    column: $table.endedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> trackPointsRefs(
    Expression<bool> Function($$TrackPointsTableFilterComposer f) f,
  ) {
    final $$TrackPointsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.trackPoints,
      getReferencedColumn: (t) => t.track,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TrackPointsTableFilterComposer(
            $db: $db,
            $table: $db.trackPoints,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TracksTableOrderingComposer
    extends Composer<_$MeshDatabase, $TracksTable> {
  $$TracksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endedAt => $composableBuilder(
    column: $table.endedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TracksTableAnnotationComposer
    extends Composer<_$MeshDatabase, $TracksTable> {
  $$TracksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<int> get endedAt =>
      $composableBuilder(column: $table.endedAt, builder: (column) => column);

  Expression<T> trackPointsRefs<T extends Object>(
    Expression<T> Function($$TrackPointsTableAnnotationComposer a) f,
  ) {
    final $$TrackPointsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.trackPoints,
      getReferencedColumn: (t) => t.track,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TrackPointsTableAnnotationComposer(
            $db: $db,
            $table: $db.trackPoints,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TracksTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $TracksTable,
          Track,
          $$TracksTableFilterComposer,
          $$TracksTableOrderingComposer,
          $$TracksTableAnnotationComposer,
          $$TracksTableCreateCompanionBuilder,
          $$TracksTableUpdateCompanionBuilder,
          (Track, $$TracksTableReferences),
          Track,
          PrefetchHooks Function({bool trackPointsRefs})
        > {
  $$TracksTableTableManager(_$MeshDatabase db, $TracksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TracksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TracksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TracksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> startedAt = const Value.absent(),
                Value<int?> endedAt = const Value.absent(),
              }) => TracksCompanion(
                id: id,
                name: name,
                startedAt: startedAt,
                endedAt: endedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String name,
                required int startedAt,
                Value<int?> endedAt = const Value.absent(),
              }) => TracksCompanion.insert(
                id: id,
                name: name,
                startedAt: startedAt,
                endedAt: endedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TracksTable, Track>(table),
                  $$TracksTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({trackPointsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (trackPointsRefs) db.trackPoints],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (trackPointsRefs)
                    await $_getPrefetchedDataByColumns<
                      Track,
                      $TracksTable,
                      TrackPoint,
                      $TrackPointsTable
                    >(
                      currentTable: table,
                      referencedTable: $$TracksTableReferences
                          ._trackPointsRefsTable(db),
                      managerFromTypedResult: (p0) => $$TracksTableReferences(
                        db,
                        table,
                        p0,
                      ).trackPointsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'track',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$TracksTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $TracksTable,
      Track,
      $$TracksTableFilterComposer,
      $$TracksTableOrderingComposer,
      $$TracksTableAnnotationComposer,
      $$TracksTableCreateCompanionBuilder,
      $$TracksTableUpdateCompanionBuilder,
      (Track, $$TracksTableReferences),
      Track,
      PrefetchHooks Function({bool trackPointsRefs})
    >;
typedef $$TrackPointsTableCreateCompanionBuilder =
    TrackPointsCompanion Function({
      Value<int> id,
      required int track,
      required int at,
      required double latitude,
      required double longitude,
      Value<double?> altitude,
    });
typedef $$TrackPointsTableUpdateCompanionBuilder =
    TrackPointsCompanion Function({
      Value<int> id,
      Value<int> track,
      Value<int> at,
      Value<double> latitude,
      Value<double> longitude,
      Value<double?> altitude,
    });

final class $$TrackPointsTableReferences
    extends BaseReferences<_$MeshDatabase, $TrackPointsTable, TrackPoint> {
  $$TrackPointsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $TracksTable _trackTable(_$MeshDatabase db) =>
      db.tracks.createAlias('track_points__track__tracks__id');

  $$TracksTableProcessedTableManager get track {
    final $_column = $_itemColumn<int>('track')!;

    final manager = $$TracksTableTableManager(
      $_db,
      $_db.tracks,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_trackTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$TrackPointsTableFilterComposer
    extends Composer<_$MeshDatabase, $TrackPointsTable> {
  $$TrackPointsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get altitude => $composableBuilder(
    column: $table.altitude,
    builder: (column) => ColumnFilters(column),
  );

  $$TracksTableFilterComposer get track {
    final $$TracksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.track,
      referencedTable: $db.tracks,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TracksTableFilterComposer(
            $db: $db,
            $table: $db.tracks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TrackPointsTableOrderingComposer
    extends Composer<_$MeshDatabase, $TrackPointsTable> {
  $$TrackPointsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get altitude => $composableBuilder(
    column: $table.altitude,
    builder: (column) => ColumnOrderings(column),
  );

  $$TracksTableOrderingComposer get track {
    final $$TracksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.track,
      referencedTable: $db.tracks,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TracksTableOrderingComposer(
            $db: $db,
            $table: $db.tracks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TrackPointsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $TrackPointsTable> {
  $$TrackPointsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => column);

  GeneratedColumn<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => column);

  GeneratedColumn<double> get altitude =>
      $composableBuilder(column: $table.altitude, builder: (column) => column);

  $$TracksTableAnnotationComposer get track {
    final $$TracksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.track,
      referencedTable: $db.tracks,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TracksTableAnnotationComposer(
            $db: $db,
            $table: $db.tracks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TrackPointsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $TrackPointsTable,
          TrackPoint,
          $$TrackPointsTableFilterComposer,
          $$TrackPointsTableOrderingComposer,
          $$TrackPointsTableAnnotationComposer,
          $$TrackPointsTableCreateCompanionBuilder,
          $$TrackPointsTableUpdateCompanionBuilder,
          (TrackPoint, $$TrackPointsTableReferences),
          TrackPoint,
          PrefetchHooks Function({bool track})
        > {
  $$TrackPointsTableTableManager(_$MeshDatabase db, $TrackPointsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TrackPointsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TrackPointsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TrackPointsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> track = const Value.absent(),
                Value<int> at = const Value.absent(),
                Value<double> latitude = const Value.absent(),
                Value<double> longitude = const Value.absent(),
                Value<double?> altitude = const Value.absent(),
              }) => TrackPointsCompanion(
                id: id,
                track: track,
                at: at,
                latitude: latitude,
                longitude: longitude,
                altitude: altitude,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int track,
                required int at,
                required double latitude,
                required double longitude,
                Value<double?> altitude = const Value.absent(),
              }) => TrackPointsCompanion.insert(
                id: id,
                track: track,
                at: at,
                latitude: latitude,
                longitude: longitude,
                altitude: altitude,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TrackPointsTable, TrackPoint>(table),
                  $$TrackPointsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({track = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (track) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.track,
                        referencedTable: $$TrackPointsTableReferences
                            ._trackTable(db),
                        referencedColumn: $$TrackPointsTableReferences
                            ._trackTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$TrackPointsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $TrackPointsTable,
      TrackPoint,
      $$TrackPointsTableFilterComposer,
      $$TrackPointsTableOrderingComposer,
      $$TrackPointsTableAnnotationComposer,
      $$TrackPointsTableCreateCompanionBuilder,
      $$TrackPointsTableUpdateCompanionBuilder,
      (TrackPoint, $$TrackPointsTableReferences),
      TrackPoint,
      PrefetchHooks Function({bool track})
    >;
typedef $$WardrivesTableCreateCompanionBuilder = WardrivesCompanion Function({
  Value<int> id,
  required String name,
  required int startedAt,
  Value<int?> endedAt,
});
typedef $$WardrivesTableUpdateCompanionBuilder = WardrivesCompanion Function({
  Value<int> id,
  Value<String> name,
  Value<int> startedAt,
  Value<int?> endedAt,
});

final class $$WardrivesTableReferences
    extends BaseReferences<_$MeshDatabase, $WardrivesTable, WardriveRow> {
  $$WardrivesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$WardrivePingsTable, List<WardrivePing>>
  _wardrivePingsRefsTable(_$MeshDatabase db) => MultiTypedResultKey.fromTable(
    db.wardrivePings,
    aliasName: 'wardrives__id__wardrive_pings__drive',
  );

  $$WardrivePingsTableProcessedTableManager get wardrivePingsRefs {
    final manager = $$WardrivePingsTableTableManager(
      $_db,
      $_db.wardrivePings,
    ).filter((f) => f.drive.id.sqlEquals($_itemColumn<int>('id')!));

    final cache = $_typedResult.readTableOrNull(_wardrivePingsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$WardrivesTableFilterComposer
    extends Composer<_$MeshDatabase, $WardrivesTable> {
  $$WardrivesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endedAt => $composableBuilder(
    column: $table.endedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> wardrivePingsRefs(
    Expression<bool> Function($$WardrivePingsTableFilterComposer f) f,
  ) {
    final $$WardrivePingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.wardrivePings,
      getReferencedColumn: (t) => t.drive,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivePingsTableFilterComposer(
            $db: $db,
            $table: $db.wardrivePings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$WardrivesTableOrderingComposer
    extends Composer<_$MeshDatabase, $WardrivesTable> {
  $$WardrivesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endedAt => $composableBuilder(
    column: $table.endedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$WardrivesTableAnnotationComposer
    extends Composer<_$MeshDatabase, $WardrivesTable> {
  $$WardrivesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<int> get endedAt =>
      $composableBuilder(column: $table.endedAt, builder: (column) => column);

  Expression<T> wardrivePingsRefs<T extends Object>(
    Expression<T> Function($$WardrivePingsTableAnnotationComposer a) f,
  ) {
    final $$WardrivePingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.wardrivePings,
      getReferencedColumn: (t) => t.drive,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivePingsTableAnnotationComposer(
            $db: $db,
            $table: $db.wardrivePings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$WardrivesTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $WardrivesTable,
          WardriveRow,
          $$WardrivesTableFilterComposer,
          $$WardrivesTableOrderingComposer,
          $$WardrivesTableAnnotationComposer,
          $$WardrivesTableCreateCompanionBuilder,
          $$WardrivesTableUpdateCompanionBuilder,
          (WardriveRow, $$WardrivesTableReferences),
          WardriveRow,
          PrefetchHooks Function({bool wardrivePingsRefs})
        > {
  $$WardrivesTableTableManager(_$MeshDatabase db, $WardrivesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WardrivesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WardrivesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WardrivesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> startedAt = const Value.absent(),
                Value<int?> endedAt = const Value.absent(),
              }) => WardrivesCompanion(
                id: id,
                name: name,
                startedAt: startedAt,
                endedAt: endedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String name,
                required int startedAt,
                Value<int?> endedAt = const Value.absent(),
              }) => WardrivesCompanion.insert(
                id: id,
                name: name,
                startedAt: startedAt,
                endedAt: endedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WardrivesTable, WardriveRow>(table),
                  $$WardrivesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({wardrivePingsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (wardrivePingsRefs) db.wardrivePings,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (wardrivePingsRefs)
                    await $_getPrefetchedDataByColumns<
                      WardriveRow,
                      $WardrivesTable,
                      WardrivePing,
                      $WardrivePingsTable
                    >(
                      currentTable: table,
                      referencedTable: $$WardrivesTableReferences
                          ._wardrivePingsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$WardrivesTableReferences(
                            db,
                            table,
                            p0,
                          ).wardrivePingsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'drive',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$WardrivesTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $WardrivesTable,
      WardriveRow,
      $$WardrivesTableFilterComposer,
      $$WardrivesTableOrderingComposer,
      $$WardrivesTableAnnotationComposer,
      $$WardrivesTableCreateCompanionBuilder,
      $$WardrivesTableUpdateCompanionBuilder,
      (WardriveRow, $$WardrivesTableReferences),
      WardriveRow,
      PrefetchHooks Function({bool wardrivePingsRefs})
    >;
typedef $$WardrivePingsTableCreateCompanionBuilder =
    WardrivePingsCompanion Function({
      Value<int> id,
      required int drive,
      required int at,
      required double latitude,
      required double longitude,
    });
typedef $$WardrivePingsTableUpdateCompanionBuilder =
    WardrivePingsCompanion Function({
      Value<int> id,
      Value<int> drive,
      Value<int> at,
      Value<double> latitude,
      Value<double> longitude,
    });

final class $$WardrivePingsTableReferences
    extends BaseReferences<_$MeshDatabase, $WardrivePingsTable, WardrivePing> {
  $$WardrivePingsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $WardrivesTable _driveTable(_$MeshDatabase db) =>
      db.wardrives.createAlias('wardrive_pings__drive__wardrives__id');

  $$WardrivesTableProcessedTableManager get drive {
    final $_column = $_itemColumn<int>('drive')!;

    final manager = $$WardrivesTableTableManager(
      $_db,
      $_db.wardrives,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_driveTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<$WardriveHitsTable, List<WardriveHit>>
  _wardriveHitsRefsTable(_$MeshDatabase db) => MultiTypedResultKey.fromTable(
    db.wardriveHits,
    aliasName: 'wardrive_pings__id__wardrive_hits__ping',
  );

  $$WardriveHitsTableProcessedTableManager get wardriveHitsRefs {
    final manager = $$WardriveHitsTableTableManager(
      $_db,
      $_db.wardriveHits,
    ).filter((f) => f.ping.id.sqlEquals($_itemColumn<int>('id')!));

    final cache = $_typedResult.readTableOrNull(_wardriveHitsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$WardrivePingsTableFilterComposer
    extends Composer<_$MeshDatabase, $WardrivePingsTable> {
  $$WardrivePingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnFilters(column),
  );

  $$WardrivesTableFilterComposer get drive {
    final $$WardrivesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.drive,
      referencedTable: $db.wardrives,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivesTableFilterComposer(
            $db: $db,
            $table: $db.wardrives,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> wardriveHitsRefs(
    Expression<bool> Function($$WardriveHitsTableFilterComposer f) f,
  ) {
    final $$WardriveHitsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.wardriveHits,
      getReferencedColumn: (t) => t.ping,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardriveHitsTableFilterComposer(
            $db: $db,
            $table: $db.wardriveHits,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$WardrivePingsTableOrderingComposer
    extends Composer<_$MeshDatabase, $WardrivePingsTable> {
  $$WardrivePingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnOrderings(column),
  );

  $$WardrivesTableOrderingComposer get drive {
    final $$WardrivesTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.drive,
      referencedTable: $db.wardrives,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivesTableOrderingComposer(
            $db: $db,
            $table: $db.wardrives,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WardrivePingsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $WardrivePingsTable> {
  $$WardrivePingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => column);

  GeneratedColumn<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => column);

  $$WardrivesTableAnnotationComposer get drive {
    final $$WardrivesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.drive,
      referencedTable: $db.wardrives,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivesTableAnnotationComposer(
            $db: $db,
            $table: $db.wardrives,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> wardriveHitsRefs<T extends Object>(
    Expression<T> Function($$WardriveHitsTableAnnotationComposer a) f,
  ) {
    final $$WardriveHitsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.wardriveHits,
      getReferencedColumn: (t) => t.ping,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardriveHitsTableAnnotationComposer(
            $db: $db,
            $table: $db.wardriveHits,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$WardrivePingsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $WardrivePingsTable,
          WardrivePing,
          $$WardrivePingsTableFilterComposer,
          $$WardrivePingsTableOrderingComposer,
          $$WardrivePingsTableAnnotationComposer,
          $$WardrivePingsTableCreateCompanionBuilder,
          $$WardrivePingsTableUpdateCompanionBuilder,
          (WardrivePing, $$WardrivePingsTableReferences),
          WardrivePing,
          PrefetchHooks Function({bool drive, bool wardriveHitsRefs})
        > {
  $$WardrivePingsTableTableManager(_$MeshDatabase db, $WardrivePingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WardrivePingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WardrivePingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WardrivePingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> drive = const Value.absent(),
                Value<int> at = const Value.absent(),
                Value<double> latitude = const Value.absent(),
                Value<double> longitude = const Value.absent(),
              }) => WardrivePingsCompanion(
                id: id,
                drive: drive,
                at: at,
                latitude: latitude,
                longitude: longitude,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int drive,
                required int at,
                required double latitude,
                required double longitude,
              }) => WardrivePingsCompanion.insert(
                id: id,
                drive: drive,
                at: at,
                latitude: latitude,
                longitude: longitude,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WardrivePingsTable, WardrivePing>(table),
                  $$WardrivePingsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({drive = false, wardriveHitsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (wardriveHitsRefs) db.wardriveHits],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (drive) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.drive,
                        referencedTable: $$WardrivePingsTableReferences
                            ._driveTable(db),
                        referencedColumn: $$WardrivePingsTableReferences
                            ._driveTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [
                  if (wardriveHitsRefs)
                    await $_getPrefetchedDataByColumns<
                      WardrivePing,
                      $WardrivePingsTable,
                      WardriveHit,
                      $WardriveHitsTable
                    >(
                      currentTable: table,
                      referencedTable: $$WardrivePingsTableReferences
                          ._wardriveHitsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$WardrivePingsTableReferences(
                            db,
                            table,
                            p0,
                          ).wardriveHitsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'ping',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$WardrivePingsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $WardrivePingsTable,
      WardrivePing,
      $$WardrivePingsTableFilterComposer,
      $$WardrivePingsTableOrderingComposer,
      $$WardrivePingsTableAnnotationComposer,
      $$WardrivePingsTableCreateCompanionBuilder,
      $$WardrivePingsTableUpdateCompanionBuilder,
      (WardrivePing, $$WardrivePingsTableReferences),
      WardrivePing,
      PrefetchHooks Function({bool drive, bool wardriveHitsRefs})
    >;
typedef $$WardriveHitsTableCreateCompanionBuilder =
    WardriveHitsCompanion Function({
      Value<int> id,
      required int ping,
      required String repeaterKey,
      required double heardUs,
      required double weHeard,
      required int rssi,
    });
typedef $$WardriveHitsTableUpdateCompanionBuilder =
    WardriveHitsCompanion Function({
      Value<int> id,
      Value<int> ping,
      Value<String> repeaterKey,
      Value<double> heardUs,
      Value<double> weHeard,
      Value<int> rssi,
    });

final class $$WardriveHitsTableReferences
    extends BaseReferences<_$MeshDatabase, $WardriveHitsTable, WardriveHit> {
  $$WardriveHitsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $WardrivePingsTable _pingTable(_$MeshDatabase db) =>
      db.wardrivePings.createAlias('wardrive_hits__ping__wardrive_pings__id');

  $$WardrivePingsTableProcessedTableManager get ping {
    final $_column = $_itemColumn<int>('ping')!;

    final manager = $$WardrivePingsTableTableManager(
      $_db,
      $_db.wardrivePings,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_pingTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$WardriveHitsTableFilterComposer
    extends Composer<_$MeshDatabase, $WardriveHitsTable> {
  $$WardriveHitsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get repeaterKey => $composableBuilder(
    column: $table.repeaterKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get heardUs => $composableBuilder(
    column: $table.heardUs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get weHeard => $composableBuilder(
    column: $table.weHeard,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get rssi => $composableBuilder(
    column: $table.rssi,
    builder: (column) => ColumnFilters(column),
  );

  $$WardrivePingsTableFilterComposer get ping {
    final $$WardrivePingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ping,
      referencedTable: $db.wardrivePings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivePingsTableFilterComposer(
            $db: $db,
            $table: $db.wardrivePings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WardriveHitsTableOrderingComposer
    extends Composer<_$MeshDatabase, $WardriveHitsTable> {
  $$WardriveHitsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get repeaterKey => $composableBuilder(
    column: $table.repeaterKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get heardUs => $composableBuilder(
    column: $table.heardUs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get weHeard => $composableBuilder(
    column: $table.weHeard,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get rssi => $composableBuilder(
    column: $table.rssi,
    builder: (column) => ColumnOrderings(column),
  );

  $$WardrivePingsTableOrderingComposer get ping {
    final $$WardrivePingsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ping,
      referencedTable: $db.wardrivePings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivePingsTableOrderingComposer(
            $db: $db,
            $table: $db.wardrivePings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WardriveHitsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $WardriveHitsTable> {
  $$WardriveHitsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get repeaterKey => $composableBuilder(
    column: $table.repeaterKey,
    builder: (column) => column,
  );

  GeneratedColumn<double> get heardUs =>
      $composableBuilder(column: $table.heardUs, builder: (column) => column);

  GeneratedColumn<double> get weHeard =>
      $composableBuilder(column: $table.weHeard, builder: (column) => column);

  GeneratedColumn<int> get rssi =>
      $composableBuilder(column: $table.rssi, builder: (column) => column);

  $$WardrivePingsTableAnnotationComposer get ping {
    final $$WardrivePingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.ping,
      referencedTable: $db.wardrivePings,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$WardrivePingsTableAnnotationComposer(
            $db: $db,
            $table: $db.wardrivePings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$WardriveHitsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $WardriveHitsTable,
          WardriveHit,
          $$WardriveHitsTableFilterComposer,
          $$WardriveHitsTableOrderingComposer,
          $$WardriveHitsTableAnnotationComposer,
          $$WardriveHitsTableCreateCompanionBuilder,
          $$WardriveHitsTableUpdateCompanionBuilder,
          (WardriveHit, $$WardriveHitsTableReferences),
          WardriveHit,
          PrefetchHooks Function({bool ping})
        > {
  $$WardriveHitsTableTableManager(_$MeshDatabase db, $WardriveHitsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WardriveHitsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WardriveHitsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WardriveHitsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> ping = const Value.absent(),
                Value<String> repeaterKey = const Value.absent(),
                Value<double> heardUs = const Value.absent(),
                Value<double> weHeard = const Value.absent(),
                Value<int> rssi = const Value.absent(),
              }) => WardriveHitsCompanion(
                id: id,
                ping: ping,
                repeaterKey: repeaterKey,
                heardUs: heardUs,
                weHeard: weHeard,
                rssi: rssi,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int ping,
                required String repeaterKey,
                required double heardUs,
                required double weHeard,
                required int rssi,
              }) => WardriveHitsCompanion.insert(
                id: id,
                ping: ping,
                repeaterKey: repeaterKey,
                heardUs: heardUs,
                weHeard: weHeard,
                rssi: rssi,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WardriveHitsTable, WardriveHit>(table),
                  $$WardriveHitsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({ping = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (ping) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.ping,
                        referencedTable: $$WardriveHitsTableReferences
                            ._pingTable(db),
                        referencedColumn: $$WardriveHitsTableReferences
                            ._pingTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$WardriveHitsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $WardriveHitsTable,
      WardriveHit,
      $$WardriveHitsTableFilterComposer,
      $$WardriveHitsTableOrderingComposer,
      $$WardriveHitsTableAnnotationComposer,
      $$WardriveHitsTableCreateCompanionBuilder,
      $$WardriveHitsTableUpdateCompanionBuilder,
      (WardriveHit, $$WardriveHitsTableReferences),
      WardriveHit,
      PrefetchHooks Function({bool ping})
    >;
typedef $$HeardPathsTableCreateCompanionBuilder = HeardPathsCompanion Function({
  Value<int> id,
  required String radioKey,
  required String hops,
  required int hashBytes,
  required int count,
  Value<double?> lastSnr,
  required int lastAt,
});
typedef $$HeardPathsTableUpdateCompanionBuilder = HeardPathsCompanion Function({
  Value<int> id,
  Value<String> radioKey,
  Value<String> hops,
  Value<int> hashBytes,
  Value<int> count,
  Value<double?> lastSnr,
  Value<int> lastAt,
});

class $$HeardPathsTableFilterComposer
    extends Composer<_$MeshDatabase, $HeardPathsTable> {
  $$HeardPathsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get hops => $composableBuilder(
    column: $table.hops,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get hashBytes => $composableBuilder(
    column: $table.hashBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get count => $composableBuilder(
    column: $table.count,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get lastSnr => $composableBuilder(
    column: $table.lastSnr,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HeardPathsTableOrderingComposer
    extends Composer<_$MeshDatabase, $HeardPathsTable> {
  $$HeardPathsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get hops => $composableBuilder(
    column: $table.hops,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get hashBytes => $composableBuilder(
    column: $table.hashBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get count => $composableBuilder(
    column: $table.count,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get lastSnr => $composableBuilder(
    column: $table.lastSnr,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HeardPathsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $HeardPathsTable> {
  $$HeardPathsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get radioKey =>
      $composableBuilder(column: $table.radioKey, builder: (column) => column);

  GeneratedColumn<String> get hops =>
      $composableBuilder(column: $table.hops, builder: (column) => column);

  GeneratedColumn<int> get hashBytes =>
      $composableBuilder(column: $table.hashBytes, builder: (column) => column);

  GeneratedColumn<int> get count =>
      $composableBuilder(column: $table.count, builder: (column) => column);

  GeneratedColumn<double> get lastSnr =>
      $composableBuilder(column: $table.lastSnr, builder: (column) => column);

  GeneratedColumn<int> get lastAt =>
      $composableBuilder(column: $table.lastAt, builder: (column) => column);
}

class $$HeardPathsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $HeardPathsTable,
          HeardPathRow,
          $$HeardPathsTableFilterComposer,
          $$HeardPathsTableOrderingComposer,
          $$HeardPathsTableAnnotationComposer,
          $$HeardPathsTableCreateCompanionBuilder,
          $$HeardPathsTableUpdateCompanionBuilder,
          (
            HeardPathRow,
            BaseReferences<_$MeshDatabase, $HeardPathsTable, HeardPathRow>,
          ),
          HeardPathRow,
          PrefetchHooks Function()
        > {
  $$HeardPathsTableTableManager(_$MeshDatabase db, $HeardPathsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HeardPathsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HeardPathsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HeardPathsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> radioKey = const Value.absent(),
                Value<String> hops = const Value.absent(),
                Value<int> hashBytes = const Value.absent(),
                Value<int> count = const Value.absent(),
                Value<double?> lastSnr = const Value.absent(),
                Value<int> lastAt = const Value.absent(),
              }) => HeardPathsCompanion(
                id: id,
                radioKey: radioKey,
                hops: hops,
                hashBytes: hashBytes,
                count: count,
                lastSnr: lastSnr,
                lastAt: lastAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String radioKey,
                required String hops,
                required int hashBytes,
                required int count,
                Value<double?> lastSnr = const Value.absent(),
                required int lastAt,
              }) => HeardPathsCompanion.insert(
                id: id,
                radioKey: radioKey,
                hops: hops,
                hashBytes: hashBytes,
                count: count,
                lastSnr: lastSnr,
                lastAt: lastAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$HeardPathsTable, HeardPathRow>(table),
                  BaseReferences<
                    _$MeshDatabase,
                    $HeardPathsTable,
                    HeardPathRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HeardPathsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $HeardPathsTable,
      HeardPathRow,
      $$HeardPathsTableFilterComposer,
      $$HeardPathsTableOrderingComposer,
      $$HeardPathsTableAnnotationComposer,
      $$HeardPathsTableCreateCompanionBuilder,
      $$HeardPathsTableUpdateCompanionBuilder,
      (
        HeardPathRow,
        BaseReferences<_$MeshDatabase, $HeardPathsTable, HeardPathRow>,
      ),
      HeardPathRow,
      PrefetchHooks Function()
    >;
typedef $$PhotoChunksTableCreateCompanionBuilder =
    PhotoChunksCompanion Function({
      required String radioKey,
      required int photoId,
      required int idx,
      required int count,
      required Uint8List data,
      Value<int> rowid,
    });
typedef $$PhotoChunksTableUpdateCompanionBuilder =
    PhotoChunksCompanion Function({
      Value<String> radioKey,
      Value<int> photoId,
      Value<int> idx,
      Value<int> count,
      Value<Uint8List> data,
      Value<int> rowid,
    });

class $$PhotoChunksTableFilterComposer
    extends Composer<_$MeshDatabase, $PhotoChunksTable> {
  $$PhotoChunksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get photoId => $composableBuilder(
    column: $table.photoId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get idx => $composableBuilder(
    column: $table.idx,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get count => $composableBuilder(
    column: $table.count,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PhotoChunksTableOrderingComposer
    extends Composer<_$MeshDatabase, $PhotoChunksTable> {
  $$PhotoChunksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get photoId => $composableBuilder(
    column: $table.photoId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get idx => $composableBuilder(
    column: $table.idx,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get count => $composableBuilder(
    column: $table.count,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get data => $composableBuilder(
    column: $table.data,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PhotoChunksTableAnnotationComposer
    extends Composer<_$MeshDatabase, $PhotoChunksTable> {
  $$PhotoChunksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get radioKey =>
      $composableBuilder(column: $table.radioKey, builder: (column) => column);

  GeneratedColumn<int> get photoId =>
      $composableBuilder(column: $table.photoId, builder: (column) => column);

  GeneratedColumn<int> get idx =>
      $composableBuilder(column: $table.idx, builder: (column) => column);

  GeneratedColumn<int> get count =>
      $composableBuilder(column: $table.count, builder: (column) => column);

  GeneratedColumn<Uint8List> get data =>
      $composableBuilder(column: $table.data, builder: (column) => column);
}

class $$PhotoChunksTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $PhotoChunksTable,
          PhotoChunk,
          $$PhotoChunksTableFilterComposer,
          $$PhotoChunksTableOrderingComposer,
          $$PhotoChunksTableAnnotationComposer,
          $$PhotoChunksTableCreateCompanionBuilder,
          $$PhotoChunksTableUpdateCompanionBuilder,
          (
            PhotoChunk,
            BaseReferences<_$MeshDatabase, $PhotoChunksTable, PhotoChunk>,
          ),
          PhotoChunk,
          PrefetchHooks Function()
        > {
  $$PhotoChunksTableTableManager(_$MeshDatabase db, $PhotoChunksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PhotoChunksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PhotoChunksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PhotoChunksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> radioKey = const Value.absent(),
                Value<int> photoId = const Value.absent(),
                Value<int> idx = const Value.absent(),
                Value<int> count = const Value.absent(),
                Value<Uint8List> data = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PhotoChunksCompanion(
                radioKey: radioKey,
                photoId: photoId,
                idx: idx,
                count: count,
                data: data,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String radioKey,
                required int photoId,
                required int idx,
                required int count,
                required Uint8List data,
                Value<int> rowid = const Value.absent(),
              }) => PhotoChunksCompanion.insert(
                radioKey: radioKey,
                photoId: photoId,
                idx: idx,
                count: count,
                data: data,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PhotoChunksTable, PhotoChunk>(table),
                  BaseReferences<_$MeshDatabase, $PhotoChunksTable, PhotoChunk>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PhotoChunksTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $PhotoChunksTable,
      PhotoChunk,
      $$PhotoChunksTableFilterComposer,
      $$PhotoChunksTableOrderingComposer,
      $$PhotoChunksTableAnnotationComposer,
      $$PhotoChunksTableCreateCompanionBuilder,
      $$PhotoChunksTableUpdateCompanionBuilder,
      (
        PhotoChunk,
        BaseReferences<_$MeshDatabase, $PhotoChunksTable, PhotoChunk>,
      ),
      PhotoChunk,
      PrefetchHooks Function()
    >;
typedef $$JournalNodesTableCreateCompanionBuilder =
    JournalNodesCompanion Function({
      required String radioKey,
      required String nodeKey,
      required String name,
      required int type,
      required int firstHeard,
      required int lastHeard,
      required int heardCount,
      Value<String> tags,
      Value<String> note,
      Value<int> rowid,
    });
typedef $$JournalNodesTableUpdateCompanionBuilder =
    JournalNodesCompanion Function({
      Value<String> radioKey,
      Value<String> nodeKey,
      Value<String> name,
      Value<int> type,
      Value<int> firstHeard,
      Value<int> lastHeard,
      Value<int> heardCount,
      Value<String> tags,
      Value<String> note,
      Value<int> rowid,
    });

class $$JournalNodesTableFilterComposer
    extends Composer<_$MeshDatabase, $JournalNodesTable> {
  $$JournalNodesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nodeKey => $composableBuilder(
    column: $table.nodeKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get firstHeard => $composableBuilder(
    column: $table.firstHeard,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastHeard => $composableBuilder(
    column: $table.lastHeard,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get heardCount => $composableBuilder(
    column: $table.heardCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );
}

class $$JournalNodesTableOrderingComposer
    extends Composer<_$MeshDatabase, $JournalNodesTable> {
  $$JournalNodesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nodeKey => $composableBuilder(
    column: $table.nodeKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get firstHeard => $composableBuilder(
    column: $table.firstHeard,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastHeard => $composableBuilder(
    column: $table.lastHeard,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get heardCount => $composableBuilder(
    column: $table.heardCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$JournalNodesTableAnnotationComposer
    extends Composer<_$MeshDatabase, $JournalNodesTable> {
  $$JournalNodesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get radioKey =>
      $composableBuilder(column: $table.radioKey, builder: (column) => column);

  GeneratedColumn<String> get nodeKey =>
      $composableBuilder(column: $table.nodeKey, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<int> get firstHeard => $composableBuilder(
    column: $table.firstHeard,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lastHeard =>
      $composableBuilder(column: $table.lastHeard, builder: (column) => column);

  GeneratedColumn<int> get heardCount => $composableBuilder(
    column: $table.heardCount,
    builder: (column) => column,
  );

  GeneratedColumn<String> get tags =>
      $composableBuilder(column: $table.tags, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);
}

class $$JournalNodesTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $JournalNodesTable,
          JournalNode,
          $$JournalNodesTableFilterComposer,
          $$JournalNodesTableOrderingComposer,
          $$JournalNodesTableAnnotationComposer,
          $$JournalNodesTableCreateCompanionBuilder,
          $$JournalNodesTableUpdateCompanionBuilder,
          (
            JournalNode,
            BaseReferences<_$MeshDatabase, $JournalNodesTable, JournalNode>,
          ),
          JournalNode,
          PrefetchHooks Function()
        > {
  $$JournalNodesTableTableManager(_$MeshDatabase db, $JournalNodesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$JournalNodesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$JournalNodesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$JournalNodesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> radioKey = const Value.absent(),
                Value<String> nodeKey = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> type = const Value.absent(),
                Value<int> firstHeard = const Value.absent(),
                Value<int> lastHeard = const Value.absent(),
                Value<int> heardCount = const Value.absent(),
                Value<String> tags = const Value.absent(),
                Value<String> note = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => JournalNodesCompanion(
                radioKey: radioKey,
                nodeKey: nodeKey,
                name: name,
                type: type,
                firstHeard: firstHeard,
                lastHeard: lastHeard,
                heardCount: heardCount,
                tags: tags,
                note: note,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String radioKey,
                required String nodeKey,
                required String name,
                required int type,
                required int firstHeard,
                required int lastHeard,
                required int heardCount,
                Value<String> tags = const Value.absent(),
                Value<String> note = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => JournalNodesCompanion.insert(
                radioKey: radioKey,
                nodeKey: nodeKey,
                name: name,
                type: type,
                firstHeard: firstHeard,
                lastHeard: lastHeard,
                heardCount: heardCount,
                tags: tags,
                note: note,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$JournalNodesTable, JournalNode>(table),
                  BaseReferences<
                    _$MeshDatabase,
                    $JournalNodesTable,
                    JournalNode
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$JournalNodesTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $JournalNodesTable,
      JournalNode,
      $$JournalNodesTableFilterComposer,
      $$JournalNodesTableOrderingComposer,
      $$JournalNodesTableAnnotationComposer,
      $$JournalNodesTableCreateCompanionBuilder,
      $$JournalNodesTableUpdateCompanionBuilder,
      (
        JournalNode,
        BaseReferences<_$MeshDatabase, $JournalNodesTable, JournalNode>,
      ),
      JournalNode,
      PrefetchHooks Function()
    >;
typedef $$JournalSightingsTableCreateCompanionBuilder =
    JournalSightingsCompanion Function({
      Value<int> id,
      required String radioKey,
      required String nodeKey,
      required int at,
      Value<double?> snr,
      Value<int?> hops,
      Value<double?> latitude,
      Value<double?> longitude,
    });
typedef $$JournalSightingsTableUpdateCompanionBuilder =
    JournalSightingsCompanion Function({
      Value<int> id,
      Value<String> radioKey,
      Value<String> nodeKey,
      Value<int> at,
      Value<double?> snr,
      Value<int?> hops,
      Value<double?> latitude,
      Value<double?> longitude,
    });

class $$JournalSightingsTableFilterComposer
    extends Composer<_$MeshDatabase, $JournalSightingsTable> {
  $$JournalSightingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nodeKey => $composableBuilder(
    column: $table.nodeKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get snr => $composableBuilder(
    column: $table.snr,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get hops => $composableBuilder(
    column: $table.hops,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnFilters(column),
  );
}

class $$JournalSightingsTableOrderingComposer
    extends Composer<_$MeshDatabase, $JournalSightingsTable> {
  $$JournalSightingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nodeKey => $composableBuilder(
    column: $table.nodeKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get snr => $composableBuilder(
    column: $table.snr,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get hops => $composableBuilder(
    column: $table.hops,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get latitude => $composableBuilder(
    column: $table.latitude,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get longitude => $composableBuilder(
    column: $table.longitude,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$JournalSightingsTableAnnotationComposer
    extends Composer<_$MeshDatabase, $JournalSightingsTable> {
  $$JournalSightingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get radioKey =>
      $composableBuilder(column: $table.radioKey, builder: (column) => column);

  GeneratedColumn<String> get nodeKey =>
      $composableBuilder(column: $table.nodeKey, builder: (column) => column);

  GeneratedColumn<int> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<double> get snr =>
      $composableBuilder(column: $table.snr, builder: (column) => column);

  GeneratedColumn<int> get hops =>
      $composableBuilder(column: $table.hops, builder: (column) => column);

  GeneratedColumn<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => column);

  GeneratedColumn<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => column);
}

class $$JournalSightingsTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $JournalSightingsTable,
          JournalSighting,
          $$JournalSightingsTableFilterComposer,
          $$JournalSightingsTableOrderingComposer,
          $$JournalSightingsTableAnnotationComposer,
          $$JournalSightingsTableCreateCompanionBuilder,
          $$JournalSightingsTableUpdateCompanionBuilder,
          (
            JournalSighting,
            BaseReferences<
              _$MeshDatabase,
              $JournalSightingsTable,
              JournalSighting
            >,
          ),
          JournalSighting,
          PrefetchHooks Function()
        > {
  $$JournalSightingsTableTableManager(
    _$MeshDatabase db,
    $JournalSightingsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$JournalSightingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$JournalSightingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$JournalSightingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> radioKey = const Value.absent(),
                Value<String> nodeKey = const Value.absent(),
                Value<int> at = const Value.absent(),
                Value<double?> snr = const Value.absent(),
                Value<int?> hops = const Value.absent(),
                Value<double?> latitude = const Value.absent(),
                Value<double?> longitude = const Value.absent(),
              }) => JournalSightingsCompanion(
                id: id,
                radioKey: radioKey,
                nodeKey: nodeKey,
                at: at,
                snr: snr,
                hops: hops,
                latitude: latitude,
                longitude: longitude,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String radioKey,
                required String nodeKey,
                required int at,
                Value<double?> snr = const Value.absent(),
                Value<int?> hops = const Value.absent(),
                Value<double?> latitude = const Value.absent(),
                Value<double?> longitude = const Value.absent(),
              }) => JournalSightingsCompanion.insert(
                id: id,
                radioKey: radioKey,
                nodeKey: nodeKey,
                at: at,
                snr: snr,
                hops: hops,
                latitude: latitude,
                longitude: longitude,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$JournalSightingsTable, JournalSighting>(table),
                  BaseReferences<
                    _$MeshDatabase,
                    $JournalSightingsTable,
                    JournalSighting
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$JournalSightingsTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $JournalSightingsTable,
      JournalSighting,
      $$JournalSightingsTableFilterComposer,
      $$JournalSightingsTableOrderingComposer,
      $$JournalSightingsTableAnnotationComposer,
      $$JournalSightingsTableCreateCompanionBuilder,
      $$JournalSightingsTableUpdateCompanionBuilder,
      (
        JournalSighting,
        BaseReferences<_$MeshDatabase, $JournalSightingsTable, JournalSighting>,
      ),
      JournalSighting,
      PrefetchHooks Function()
    >;
typedef $$RemovedMessagesTableCreateCompanionBuilder =
    RemovedMessagesCompanion Function({
      required String fingerprint,
      required int at,
      Value<int> rowid,
    });
typedef $$RemovedMessagesTableUpdateCompanionBuilder =
    RemovedMessagesCompanion Function({
      Value<String> fingerprint,
      Value<int> at,
      Value<int> rowid,
    });

class $$RemovedMessagesTableFilterComposer
    extends Composer<_$MeshDatabase, $RemovedMessagesTable> {
  $$RemovedMessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RemovedMessagesTableOrderingComposer
    extends Composer<_$MeshDatabase, $RemovedMessagesTable> {
  $$RemovedMessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RemovedMessagesTableAnnotationComposer
    extends Composer<_$MeshDatabase, $RemovedMessagesTable> {
  $$RemovedMessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => column,
  );

  GeneratedColumn<int> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);
}

class $$RemovedMessagesTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $RemovedMessagesTable,
          RemovedMessage,
          $$RemovedMessagesTableFilterComposer,
          $$RemovedMessagesTableOrderingComposer,
          $$RemovedMessagesTableAnnotationComposer,
          $$RemovedMessagesTableCreateCompanionBuilder,
          $$RemovedMessagesTableUpdateCompanionBuilder,
          (
            RemovedMessage,
            BaseReferences<
              _$MeshDatabase,
              $RemovedMessagesTable,
              RemovedMessage
            >,
          ),
          RemovedMessage,
          PrefetchHooks Function()
        > {
  $$RemovedMessagesTableTableManager(
    _$MeshDatabase db,
    $RemovedMessagesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RemovedMessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RemovedMessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RemovedMessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> fingerprint = const Value.absent(),
                Value<int> at = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RemovedMessagesCompanion(
                fingerprint: fingerprint,
                at: at,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String fingerprint,
                required int at,
                Value<int> rowid = const Value.absent(),
              }) => RemovedMessagesCompanion.insert(
                fingerprint: fingerprint,
                at: at,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RemovedMessagesTable, RemovedMessage>(table),
                  BaseReferences<
                    _$MeshDatabase,
                    $RemovedMessagesTable,
                    RemovedMessage
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RemovedMessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $RemovedMessagesTable,
      RemovedMessage,
      $$RemovedMessagesTableFilterComposer,
      $$RemovedMessagesTableOrderingComposer,
      $$RemovedMessagesTableAnnotationComposer,
      $$RemovedMessagesTableCreateCompanionBuilder,
      $$RemovedMessagesTableUpdateCompanionBuilder,
      (
        RemovedMessage,
        BaseReferences<_$MeshDatabase, $RemovedMessagesTable, RemovedMessage>,
      ),
      RemovedMessage,
      PrefetchHooks Function()
    >;
typedef $$BookmarksTableCreateCompanionBuilder = BookmarksCompanion Function({
  Value<int> id,
  required String radioKey,
  required String thread,
  required String title,
  Value<String?> author,
  required String body,
  required int sentAt,
  required int savedAt,
});
typedef $$BookmarksTableUpdateCompanionBuilder = BookmarksCompanion Function({
  Value<int> id,
  Value<String> radioKey,
  Value<String> thread,
  Value<String> title,
  Value<String?> author,
  Value<String> body,
  Value<int> sentAt,
  Value<int> savedAt,
});

class $$BookmarksTableFilterComposer
    extends Composer<_$MeshDatabase, $BookmarksTable> {
  $$BookmarksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get thread => $composableBuilder(
    column: $table.thread,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get author => $composableBuilder(
    column: $table.author,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sentAt => $composableBuilder(
    column: $table.sentAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get savedAt => $composableBuilder(
    column: $table.savedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$BookmarksTableOrderingComposer
    extends Composer<_$MeshDatabase, $BookmarksTable> {
  $$BookmarksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get radioKey => $composableBuilder(
    column: $table.radioKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get thread => $composableBuilder(
    column: $table.thread,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get author => $composableBuilder(
    column: $table.author,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sentAt => $composableBuilder(
    column: $table.sentAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get savedAt => $composableBuilder(
    column: $table.savedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$BookmarksTableAnnotationComposer
    extends Composer<_$MeshDatabase, $BookmarksTable> {
  $$BookmarksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get radioKey =>
      $composableBuilder(column: $table.radioKey, builder: (column) => column);

  GeneratedColumn<String> get thread =>
      $composableBuilder(column: $table.thread, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get author =>
      $composableBuilder(column: $table.author, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<int> get sentAt =>
      $composableBuilder(column: $table.sentAt, builder: (column) => column);

  GeneratedColumn<int> get savedAt =>
      $composableBuilder(column: $table.savedAt, builder: (column) => column);
}

class $$BookmarksTableTableManager
    extends
        RootTableManager<
          _$MeshDatabase,
          $BookmarksTable,
          Bookmark,
          $$BookmarksTableFilterComposer,
          $$BookmarksTableOrderingComposer,
          $$BookmarksTableAnnotationComposer,
          $$BookmarksTableCreateCompanionBuilder,
          $$BookmarksTableUpdateCompanionBuilder,
          (Bookmark, BaseReferences<_$MeshDatabase, $BookmarksTable, Bookmark>),
          Bookmark,
          PrefetchHooks Function()
        > {
  $$BookmarksTableTableManager(_$MeshDatabase db, $BookmarksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BookmarksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$BookmarksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BookmarksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> radioKey = const Value.absent(),
                Value<String> thread = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> author = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<int> sentAt = const Value.absent(),
                Value<int> savedAt = const Value.absent(),
              }) => BookmarksCompanion(
                id: id,
                radioKey: radioKey,
                thread: thread,
                title: title,
                author: author,
                body: body,
                sentAt: sentAt,
                savedAt: savedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String radioKey,
                required String thread,
                required String title,
                Value<String?> author = const Value.absent(),
                required String body,
                required int sentAt,
                required int savedAt,
              }) => BookmarksCompanion.insert(
                id: id,
                radioKey: radioKey,
                thread: thread,
                title: title,
                author: author,
                body: body,
                sentAt: sentAt,
                savedAt: savedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$BookmarksTable, Bookmark>(table),
                  BaseReferences<_$MeshDatabase, $BookmarksTable, Bookmark>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$BookmarksTableProcessedTableManager =
    ProcessedTableManager<
      _$MeshDatabase,
      $BookmarksTable,
      Bookmark,
      $$BookmarksTableFilterComposer,
      $$BookmarksTableOrderingComposer,
      $$BookmarksTableAnnotationComposer,
      $$BookmarksTableCreateCompanionBuilder,
      $$BookmarksTableUpdateCompanionBuilder,
      (Bookmark, BaseReferences<_$MeshDatabase, $BookmarksTable, Bookmark>),
      Bookmark,
      PrefetchHooks Function()
    >;

class $MeshDatabaseManager {
  final _$MeshDatabase _db;
  $MeshDatabaseManager(this._db);
  $$RadiosTableTableManager get radios =>
      $$RadiosTableTableManager(_db, _db.radios);
  $$ContactsTableTableManager get contacts =>
      $$ContactsTableTableManager(_db, _db.contacts);
  $$ChannelsTableTableManager get channels =>
      $$ChannelsTableTableManager(_db, _db.channels);
  $$MessagesTableTableManager get messages =>
      $$MessagesTableTableManager(_db, _db.messages);
  $$SettingsTableTableManager get settings =>
      $$SettingsTableTableManager(_db, _db.settings);
  $$ThreadStatesTableTableManager get threadStates =>
      $$ThreadStatesTableTableManager(_db, _db.threadStates);
  $$DiscoveredTableTableManager get discovered =>
      $$DiscoveredTableTableManager(_db, _db.discovered);
  $$TelemetrySamplesTableTableManager get telemetrySamples =>
      $$TelemetrySamplesTableTableManager(_db, _db.telemetrySamples);
  $$RadioStatsSamplesTableTableManager get radioStatsSamples =>
      $$RadioStatsSamplesTableTableManager(_db, _db.radioStatsSamples);
  $$TracksTableTableManager get tracks =>
      $$TracksTableTableManager(_db, _db.tracks);
  $$TrackPointsTableTableManager get trackPoints =>
      $$TrackPointsTableTableManager(_db, _db.trackPoints);
  $$WardrivesTableTableManager get wardrives =>
      $$WardrivesTableTableManager(_db, _db.wardrives);
  $$WardrivePingsTableTableManager get wardrivePings =>
      $$WardrivePingsTableTableManager(_db, _db.wardrivePings);
  $$WardriveHitsTableTableManager get wardriveHits =>
      $$WardriveHitsTableTableManager(_db, _db.wardriveHits);
  $$HeardPathsTableTableManager get heardPaths =>
      $$HeardPathsTableTableManager(_db, _db.heardPaths);
  $$PhotoChunksTableTableManager get photoChunks =>
      $$PhotoChunksTableTableManager(_db, _db.photoChunks);
  $$JournalNodesTableTableManager get journalNodes =>
      $$JournalNodesTableTableManager(_db, _db.journalNodes);
  $$JournalSightingsTableTableManager get journalSightings =>
      $$JournalSightingsTableTableManager(_db, _db.journalSightings);
  $$RemovedMessagesTableTableManager get removedMessages =>
      $$RemovedMessagesTableTableManager(_db, _db.removedMessages);
  $$BookmarksTableTableManager get bookmarks =>
      $$BookmarksTableTableManager(_db, _db.bookmarks);
}
