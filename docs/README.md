# OdinFlecs

A high-performance, archetype-based Entity Component System (ECS) written natively in **Odin**, inspired by **Flecs** and using **C#-style naming conventions** (`PascalCase` for types, procedures, constants, and enum values; `camelCase` for fields and parameters).

## Core Features

- **64-bit Entity & Pair IDs**: Generation-tracked handles (`IsAlive`, `GetGeneration`), O(1) paged `EntityIndex`, and 64-bit `(Relationship, Target)` pairs.
- **Archetype / SoA Storage**: Contiguous columnar `Table`s, `componentMap` O(1) lookup, `bloomFilter` query rejection, and O(1) cached `TableGraph` transitions.
- **Relationships & Traits**: Wildcards (`*`, `_`), component-valued pairs, `Exclusive`, `Symmetric`, `Acyclic`, `Sparse`, `DontFragment`, `CanToggle`, `OnDelete` / `OnDeleteTarget`.
- **Hierarchies & Prefabs**: `ChildOf` trees with depth-last cleanup, `OrderedChildren`, `IsA` inheritance (`Override`, `Inherit`, `DontInherit`), `AutoOverride`, and prefab `Slot`s.
- **Queries & Observers**: Query DSL, cached & uncached queries, `Up` & `Cascade` traversal, `GroupBy`, `OrderBy`, `QueryChanged`, `OnAdd` / `OnSet` / `OnRemove` observers, and `isMonitor`.
- **Systems & Multi-Threading**: Built-in pipeline phases (`OnStart` to `OnStore`), `Progress` with sync points, deferred `Stage` commands, `Timer` / `TickSource`, and `SetThreads` worker dispatch.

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

## Quick Example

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
