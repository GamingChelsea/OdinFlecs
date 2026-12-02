# Systems, Pipelines, and Staging

## Systems

A `System` combines a cached `Query` with a callback and a pipeline phase:

```odin
Flecs.CreateSystem(world, Flecs.SystemDesc{
    name     = "PhysicsSystem",
    phase    = Flecs.IdOnUpdate,
    terms    = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
    callback = proc(it: ^Flecs.Iter) {
        // ...
    },
})
```

Systems with no query terms act as **Tasks** and run once per tick. Systems can be enabled/disabled at runtime via `EnableEntity(world, sys.entity)` / `DisableEntity(world, sys.entity)`.

## Built-in Pipeline Phases

`Progress(world, deltaTime)` executes phases in `DependsOn` order with automatic sync points between phases:
1. `IdOnStart` (runs once on tick 0)
2. `IdOnLoad`
3. `IdPostLoad`
4. `IdPreUpdate`
5. `IdOnUpdate` (default phase)
6. `IdOnValidate`
7. `IdPostUpdate`
8. `IdPreStore`
9. `IdOnStore`

## Deferred Commands & Staging

During `Progress`, the world enters **readonly mode** (`DeferBegin`). Any structural operations (`NewEntity`, `DeleteEntity`, `Add`, `Remove`, `Set`) are recorded into the `Stage` command buffer and flushed safely at the next sync point (`DeferEnd` / `Merge`).

Set `immediate = true` on `SystemDesc` to opt a system out of readonly staging.

## Timers & Rate Limiting

- **Interval**: Set `interval = 0.5` (seconds) on `SystemDesc` or `SetInterval(world, sys, 0.5)`.
- **Rate**: Set `rate = 10` to run every 10th tick.
- **Shared TickSource**: Create a timer with `CreateTimer(world, interval)` and pass it as `tickSource` to synchronize multiple systems.

## Multi-Threading

Call `SetThreads(world, 4)` and set `multiThreaded = true` on `SystemDesc` to automatically split large tables across worker threads!
