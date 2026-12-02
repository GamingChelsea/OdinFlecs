# Observers & Monitors Manual

Observers react immediately when structural or data events occur (`IdOnAdd`, `IdOnSet`, `IdOnRemove`, or custom events via `Emit`).

## Creating an Observer

```odin
Flecs.CreateObserver(world, Flecs.ObserverDesc{
    events   = {Flecs.IdOnAdd, Flecs.IdOnSet},
    terms    = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
    callback = proc(it: ^Flecs.Iter) {
        p := Flecs.Field(it, Position, 0)
        // ...
    },
})
```

Multi-term observers are deduplicated per event via `world.eventId` so they fire at most once even if multiple terms match in a single operation.

## Monitors (`isMonitor = true`)

A **Monitor** fires `IdOnAdd` when an entity **starts** matching all terms of a query, and `IdOnRemove` when it **stops** matching (automatically inverting `.Not` terms).

## `yieldExisting`

Set `yieldExisting = true` in `ObserverDesc` to immediately invoke the observer for all entities that already match when the observer is created.

## When to Use Observers vs. Hooks vs. Systems

- **Hooks** (`SetHooks`): Component-level invariants and memory management (`ctor`, `dtor`, `onAdd`, `onRemove`).
- **Observers**: Infrequent structural reactions (e.g., spawning a physics body when `Collider` + `RigidBody` are added).
- **Systems**: Per-frame bulk data processing. Always prefer Systems over `OnSet` observers for continuous updates.
