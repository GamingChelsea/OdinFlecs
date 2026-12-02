# Component Traits

Traits are tags and pairs attached to component or relationship entities to configure storage, cleanup, instantiation, and constraint behavior.

## Storage & Performance Traits

| Trait | Effect |
|---|---|
| `IdSparse` | Stores component in an out-of-table `SparseSet` for **pointer stability** across archetype moves |
| `IdDontFragment` | Stores component out-of-table without creating new archetype tables |
| `IdCanToggle` | Enables per-entity `EnableComponent` / `IsComponentEnabled` bitsets without moving archetypes |
| `IdSingleton` | Marks component as world-level singleton |

```odin
posId := Flecs.RegisterComponent(world, Position)
Flecs.AddTrait(world, posId, Flecs.IdSparse)
```

## Cleanup Policies (`OnDelete` & `OnDeleteTarget`)

Control what happens when a component or relationship target is deleted:

| Policy | `SetOnDelete(world, id, policy)` | `SetOnDeleteTarget(world, rel, policy)` |
|---|---|---|
| `IdRemove` (default) | Removes `id` from entities | Removes `(rel, target)` from entities |
| `IdDelete` | Deletes entities that have `id` | Deletes entities that have `(rel, target)` |
| `IdPanic` | Panics if any entity still has `id` | Panics if any entity still has `(rel, target)` |

`IdChildOf` is bootstrapped with `SetOnDeleteTarget(world, Flecs.IdChildOf, Flecs.IdDelete)` so deleting a parent recursively deletes all descendants.

## Relationship Constraints

- `IdExclusive`: At most one target per entity for this relationship; adding a new target replaces the old one.
- `IdSymmetric`: Adding `(Rel, B)` to `A` automatically adds `(Rel, A)` to `B`.
- `IdAcyclic`: Prevents cycles in relationship chains (panics on cycle).
- `IdTransitive`: Enables transitive matching along relationship chains.
- `IdTraversable`: Marks relationship as safe for `Up` / `Cascade` query traversal.
- `IdPairIsTag`: Forces all pairs with this relationship to carry no data.
