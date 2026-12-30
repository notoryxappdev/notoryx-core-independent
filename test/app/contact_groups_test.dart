import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/contact_groups.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late ProviderContainer container;
  final radio = 'aa' * 32, spare = 'bb' * 32;
  final ann = '01' * 32, bo = '02' * 32;

  setUp(() {
    db = MeshDatabase.inMemory();
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    for (final key in [radio, spare]) {
      container.listen(contactGroupsProvider(key), (_, _) {});
    }
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  GroupEditor edit([String? key]) =>
      container.read(groupEditorProvider(key ?? radio));

  Future<List<ContactGroup>> groups([String? key]) async {
    await pumpEventQueue(times: 50);
    return container.read(contactGroupsProvider(key ?? radio)).requireValue;
  }

  Future<List<String>> names([String? key]) async => [
    for (final g in await groups(key)) g.name,
  ];

  test('groups are listed by name', () async {
    expect(await groups(), isEmpty);
    await edit().add('Repeaters north');
    await edit().add('family');
    await edit().add('Élan');
    expect(await names(), ['Élan', 'family', 'Repeaters north']);
  });

  test('a contact can be in several groups, and leave one', () async {
    final family = await edit().add('Family', members: {ann});
    final trail = await edit().add('Trail');
    await edit().setMember(trail, ann, inside: true);
    await edit().setMember(trail, bo, inside: true);
    await edit().setMember(trail, bo, inside: true);
    expect(
      {for (final g in await groups()) g.name: g.members},
      {
        'Family': {ann},
        'Trail': {ann, bo},
      },
    );
    await edit().setMember(family, ann, inside: false);
    expect(
      {for (final g in await groups()) g.name: g.members},
      {
        'Family': <String>{},
        'Trail': {ann, bo},
      },
    );
  });

  test('changes made at the same moment all count', () async {
    final id = await edit().add('Family');
    await Future.wait([
      edit().setMember(id, ann, inside: true),
      edit().setMember(id, bo, inside: true),
      edit().add('Trail'),
    ]);
    expect(await names(), ['Family', 'Trail']);
    expect((await groups()).first.members, {ann, bo});
  });

  test('a name is trimmed, not empty and not used twice', () async {
    final id = await edit().add('  Family ');
    expect(await names(), ['Family']);
    for (final empty in ['', '   ', '\u200b']) {
      await expectLater(edit().add(empty), throwsA(GroupNameProblem.missing));
      await expectLater(
        edit().rename(id, empty),
        throwsA(GroupNameProblem.missing),
      );
    }
    for (final same in ['Family', ' family ', 'FAMILÝ']) {
      await expectLater(edit().add(same), throwsA(GroupNameProblem.taken));
    }
    final other = await edit().add('Trail');
    await expectLater(
      edit().rename(other, 'family'),
      throwsA(GroupNameProblem.taken),
    );
    expect(await names(), ['Family', 'Trail']);
  });

  test('a renamed group keeps its members', () async {
    final id = await edit().add('Family', members: {ann});
    await edit().rename(id, 'FAMILY'); // its own name is no clash
    await edit().rename(id, 'Home');
    final home = (await groups()).single;
    expect((home.id, home.name), (id, 'Home'));
    expect(home.members, {ann});
  });

  test('removing a group leaves the others alone', () async {
    final id = await edit().add('Family', members: {ann});
    final trail = await edit().add('Trail', members: {ann});
    await edit().remove(id);
    expect((await groups()).single.members, {ann});
    await edit().remove(trail);
    expect(await groups(), isEmpty);
    expect(
      await container.read(storeProvider).watchSettingsWithPrefix('').first,
      isEmpty,
    );
  });

  test('each radio has its own groups', () async {
    await edit().add('Family');
    await edit(spare).add('Family');
    await edit(spare).add('Trail');
    expect(await names(), ['Family']);
    expect(await names(spare), ['Family', 'Trail']);
  });

  test('entries that cannot be read are left out', () async {
    final store = container.read(storeProvider);
    for (final (raw, expected) in [
      ('nonsense', <String>[]),
      ('{}', <String>[]),
      ('[1,{"id":"2"},{"id":"3","name":"Trail","members":[4,"x"]}]', ['Trail']),
    ]) {
      await store.saveSetting('contact_groups:$radio', raw);
      expect(await names(), expected, reason: raw);
    }
    expect((await groups()).single.members, {'x'});
  });
}
