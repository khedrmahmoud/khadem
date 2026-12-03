import '../../../contracts/database/seeder.dart';
import 'seeder_exceptions.dart';

/// Resolves execution order across [Seeder] instances using topological sorting
/// with cycle detection and priority tie-breaking.
class SeederDependencyResolver {
  const SeederDependencyResolver._();

  /// Orders all [seeders] so every `dependsOn` prerequisite runs first.
  ///
  /// Throws [SeederDependencyException] if a dependency is missing or a cyclic
  /// dependency graph is detected.
  static List<Seeder> resolveAll(List<Seeder> seeders) {
    if (seeders.isEmpty) {
      return const [];
    }

    final byType = <Type, Seeder>{};
    final orderIndex = <Seeder, int>{};

    for (var i = 0; i < seeders.length; i++) {
      final seeder = seeders[i];
      byType[seeder.runtimeType] = seeder;
      orderIndex[seeder] = i;
    }

    // Validate all declared dependencies exist and check cycles via DFS.
    _detectCycles(seeders, byType);

    // Kahn's topological sort with deterministic priority tie-breaking.
    final inDegree = <Seeder, int>{for (final s in seeders) s: 0};
    final dependents = <Seeder, List<Seeder>>{for (final s in seeders) s: []};

    for (final seeder in seeders) {
      final seenDeps = <Seeder>{};
      for (final depType in seeder.dependsOn) {
        final dep = byType[depType];
        if (dep == null) {
          throw SeederDependencyException(
            'Seeder "${seeder.name}" depends on unregistered seeder type "$depType".',
          );
        }
        if (seenDeps.add(dep)) {
          dependents[dep]!.add(seeder);
          inDegree[seeder] = inDegree[seeder]! + 1;
        }
      }
    }

    int compareReady(Seeder a, Seeder b) {
      final priorityCompare = a.priority.compareTo(b.priority);
      if (priorityCompare != 0) {
        return priorityCompare;
      }
      return orderIndex[a]!.compareTo(orderIndex[b]!);
    }

    final ready = seeders.where((s) => inDegree[s] == 0).toList()
      ..sort(compareReady);
    final sorted = <Seeder>[];

    while (ready.isNotEmpty) {
      final current = ready.removeAt(0);
      sorted.add(current);

      for (final next in dependents[current]!) {
        final updated = inDegree[next]! - 1;
        inDegree[next] = updated;
        if (updated == 0) {
          ready.add(next);
          ready.sort(compareReady);
        }
      }
    }

    if (sorted.length != seeders.length) {
      throw SeederDependencyException(
        'Circular seeder dependency detected while sorting execution graph.',
      );
    }

    return sorted;
  }

  /// Resolves the minimal ordered subgraph required to run [target] along with
  /// all of its transitive `dependsOn` prerequisites.
  static List<Seeder> resolveTarget(
    Seeder target,
    List<Seeder> registeredSeeders,
  ) {
    final byType = <Type, Seeder>{
      for (final s in registeredSeeders) s.runtimeType: s,
    };
    byType[target.runtimeType] = target;

    final required = <Seeder>{};
    final visiting = <Type>[];

    void collect(Seeder node) {
      if (required.contains(node)) {
        return;
      }
      if (visiting.contains(node.runtimeType)) {
        final cycleStart = visiting.indexOf(node.runtimeType);
        final cycle = [
          ...visiting.sublist(cycleStart).map((t) => byType[t]?.name ?? '$t'),
          node.name,
        ];
        throw SeederDependencyException(
          'Circular seeder dependency detected: ${cycle.join(' -> ')}',
        );
      }

      visiting.add(node.runtimeType);
      for (final depType in node.dependsOn) {
        final dep = byType[depType];
        if (dep == null) {
          throw SeederDependencyException(
            'Seeder "${node.name}" depends on unregistered seeder type "$depType".',
          );
        }
        collect(dep);
      }
      visiting.removeLast();
      required.add(node);
    }

    collect(target);

    final orderedCandidates = [
      for (final s in registeredSeeders)
        if (required.contains(s)) s,
      if (!registeredSeeders.contains(target)) target,
    ];

    return resolveAll(orderedCandidates);
  }

  static void _detectCycles(List<Seeder> seeders, Map<Type, Seeder> byType) {
    // 0 = unvisited, 1 = visiting, 2 = visited
    final state = <Seeder, int>{};
    final stack = <Seeder>[];

    void visit(Seeder node) {
      final nodeState = state[node] ?? 0;
      if (nodeState == 2) return;
      if (nodeState == 1) {
        final cycleStart = stack.indexOf(node);
        final pathNames = [
          ...stack.sublist(cycleStart).map((s) => s.name),
          node.name,
        ];
        throw SeederDependencyException(
          'Circular seeder dependency detected: ${pathNames.join(' -> ')}',
          details: {'cycle': pathNames},
        );
      }

      state[node] = 1;
      stack.add(node);

      for (final depType in node.dependsOn) {
        final dep = byType[depType];
        if (dep == null) {
          throw SeederDependencyException(
            'Seeder "${node.name}" depends on unregistered seeder type "$depType".',
          );
        }
        visit(dep);
      }

      stack.removeLast();
      state[node] = 2;
    }

    for (final seeder in seeders) {
      visit(seeder);
    }
  }
}
