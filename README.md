# OdinFlecs

Docs https://gamingchelsea.github.io/OdinFlecs/

A high-performance, archetype-based Entity Component System (ECS) written natively in **Odin**, deeply inspired by **Flecs** and designed with **C#-style naming conventions** (`PascalCase` for types, procedures, constants, and enum values; `camelCase` for struct fields and parameters).

## Features

- **64-bit Entity & Pair Encoding**: Generation-tracked entity IDs (`EntityLo`, `GetGeneration`, `IsAlive`), O(1) paged sparse-dense `EntityIndex`, and 64-bit relationship pairs (`MakePair`, `PairFlag`, `AutoOverrideFlag`, `ToggleFlag`).
- **Archetype / Columnar Storage**: Contiguous Structure-of-Arrays (SoA) `Table` columns with O(1) `componentMap` lookup, 64-bit `bloomFilter` query rejection, and O(1) cached `TableGraph` transitions (`TableTraverseAdd`, `TableTraverseRemove`).
- **Relationships & Pairs**: First-class `(Relationship, Target)` pairs, `*` (`IdWildcard`) & `_` (`IdAny`) wildcards, component-valued pairs, `Exclusive`, `Symmetric`, `Acyclic`, `Transitive`, `PairIsTag`, and `With`.
- **Hierarchies & Prefabs**: `ChildOf` trees with depth-last recursive deletion (`OnDeleteTarget(Delete)`), `OrderedChildren`, `IsA` prefab inheritance (`Override`/`Inherit`/`DontInherit`), `AutoOverride`, and prefab child `Slot` lookup.
- **Component Traits & Out-of-Table Storage**: `Sparse` & `DontFragment` sparse sets for pointer stability, `CanToggle` per-entity bitsets without archetype moves, and `OnDelete` / `OnDeleteTarget` cleanup policies (`Remove`, `Delete`, `Panic`).
- **Query Engine & DSL**: Uncached and cached queries, Flecs Query Language (`"Position, Velocity, !Dead"`), `Up` & `Cascade` hierarchy traversal, `GroupBy`, `OrderBy`, and `QueryChanged` dirty-state change detection.
- **Observers & Monitors**: Reactive `IdOnAdd`, `IdOnSet`, `IdOnRemove`, custom `Emit` events, multi-term event deduplication, `yieldExisting`, and `isMonitor` enter/leave tracking.
- **Systems, Pipelines & Multi-threading**: Built-in phases (`OnStart` through `OnStore`), `Progress` with automatic sync points, per-thread `Stage` & deferred `Commands` (`DeferBegin`/`DeferEnd`), `Timer`/`TickSource`, and multi-threaded `System` execution (`SetThreads`).

## Benchmarks (`odin run benchmarks -o:speed`)

| Benchmark | Count | Time | Throughput |
|---|---|---|---|
| Create Entities | 100,000 | 4.887 ms | 48.87 ns/ent |
| Set 2 Components (`Position` + `Velocity`) | 100,000 | 40.872 ms | 408.72 ns/ent |
| Query Iter (Uncached) | 100,000 | 0.345 ms | 3.46 ns/ent |
| Query Iter (Cached) | 100,000 | 0.125 ms | 1.25 ns/ent |
| Query Iter (Cached) | 1,000,000 | 0.668 ms | 0.67 ns/ent |
| Fragmented Iter (64 Archetypes) | 100,000 | 0.159 ms | 1.59 ns/ent |
| Sparse Dense-Array Iteration | 100,000 | 0.019 ms | 0.19 ns/ent |
| System Progress (1 Thread) | 1,000,000 | 2.242 ms | 2.24 ns/ent |
| System Progress (4 Threads) | 1,000,000 | 0.496 ms | 0.50 ns/ent |

## Quickstart

```odin
package Main

import "core:fmt"
import Flecs "src"

Position :: struct { x, y: f32 }
Velocity :: struct { vx, vy: f32 }

main :: proc() {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    posId := Flecs.RegisterComponent(world, Position, "Position")
    velId := Flecs.RegisterComponent(world, Velocity, "Velocity")

    Flecs.CreateSystem(world, Flecs.SystemDesc{
        name     = "Move",
        terms    = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
        callback = proc(it: ^Flecs.Iter) {
            p := Flecs.Field(it, Position, 0)
            v := Flecs.Field(it, Velocity, 1)
            for i in 0 ..< it.count {
                p[i].x += v[i].vx * it.deltaTime
                p[i].y += v[i].vy * it.deltaTime
            }
        },
    })

    e := Flecs.NewEntity(world, "Player")
    Flecs.Set(world, e, Position{0, 0})
    Flecs.Set(world, e, Velocity{10, 5})

    Flecs.Progress(world, 0.016)
    pos := Flecs.Get(world, e, Position)
    fmt.printf("Player at (%.3f, %.3f)\n", pos.x, pos.y)
}
```

## Documentation

- [Quickstart](docs/Quickstart.md)
- [Entities & Components](docs/EntitiesComponents.md)
- [Relationships & Pairs](docs/Relationships.md)
- [Component Traits](docs/ComponentTraits.md)
- [Hierarchies Manual](docs/HierarchiesManual.md)
- [Prefabs Manual](docs/PrefabsManual.md)
- [Queries Manual](docs/Queries.md)
- [Observers & Monitors](docs/ObserversManual.md)
- [Systems & Pipelines](docs/Systems.md)

## Game Development Examples

- [SpaceShooter](examples/SpaceShooter/SpaceShooter.odin) — Prefabs, Slots, Timers, Phases, Deferred spawning/cleanup
- [RpgInventory](examples/RpgInventory/RpgInventory.odin) — Exclusive pairs, Relationship data, Observers, Monitors
- [TowerDefense](examples/TowerDefense/TowerDefense.odin) — Spatial `GroupBy`, `OrderBy`, `CanToggle`, Modules

## Running Tests & Benchmarks

```powershell
odin test tests
odin run benchmarks -o:speed
```
