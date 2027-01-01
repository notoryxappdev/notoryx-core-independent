import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/network_look.dart';

void main() {
  test('tells no network, a new one and another one apart', () {
    expect(networkChange(null, {'a'}), isNull);
    expect(networkChange(null, {}), NetworkChange.gone);
    expect(networkChange({'a'}, {}), NetworkChange.gone);
    expect(networkChange({}, {}), isNull);
    expect(networkChange({}, {'a'}), NetworkChange.found);
    expect(networkChange({'a'}, {'a', 'b'}), NetworkChange.found);
    expect(networkChange({'a', 'b'}, {'a'}), isNull);
    expect(networkChange({'a'}, {'b'}), NetworkChange.replaced);
  });

  test('looks until closed, and nothing is made of not knowing', () {
    fakeAsync((async) {
      Set<String>? now = {'a'};
      var looks = 0;
      final changes = <NetworkChange>[];
      final look = NetworkLook(() async {
        looks++;
        return now;
      }, changes.add);
      async.elapse(const Duration(seconds: 25));
      now = null;
      async.elapse(networkLookEvery);
      now = {};
      async.elapse(networkLookEvery);
      now = {'b'};
      async.elapse(networkLookEvery);
      expect(changes, [NetworkChange.gone, NetworkChange.replaced]);
      look.close();
      final before = looks;
      async.elapse(const Duration(minutes: 5));
      expect(looks, before);
    });
  });

  test('another network after a moment without any is another one', () {
    fakeAsync((async) {
      Set<String>? now = {'a', 'c'};
      final changes = <NetworkChange>[];
      final look = NetworkLook(() async => now, changes.add);
      void next(Set<String>? found) {
        now = found;
        async.elapse(networkLookEvery);
      }

      async.flushMicrotasks();
      next({});
      next(null);
      next({});
      next({'b'});
      expect(changes, [NetworkChange.gone, NetworkChange.replaced]);
      // Back on the same one, nothing was lost.
      changes.clear();
      next({});
      next({'b', 'd'});
      expect(changes, [NetworkChange.gone, NetworkChange.found]);
      look.close();
    });
  });

  test('the first network after starting without one is just found', () {
    fakeAsync((async) {
      var now = <String>{};
      final changes = <NetworkChange>[];
      final look = NetworkLook(() async => now, changes.add);
      async.flushMicrotasks();
      now = {'a'};
      async.elapse(networkLookEvery);
      expect(changes, [NetworkChange.gone, NetworkChange.found]);
      look.close();
    });
  });
}
