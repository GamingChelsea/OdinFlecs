# Entities, Components, Tags, and Singletons

## Entity ID Encoding

Every `EntityId` (`distinct u64`) is laid out identically to Flecs:

| Bits | Purpose |
|---|---|
| `0..31` | 32-bit raw entity index (`EntityLo`) |
| `32..47` | 16-bit generation counter (`GetGeneration`) |
| `60..63` | ID flags (`PairFlag`, `AutoOverrideFlag`, `ToggleFlag`, `ValuePairFlag`) |

When an entity is deleted via `DeleteEntity`, its raw index is placed in the recyclable section of `EntityIndex.dense` with its generation incremented. Any stale `EntityId` handle immediately fails `IsAlive(world, staleId)`.

## Entity Operations

- `NewEntity(world, name)` / `NewEntities(world, count)`: Create entities individually or in bulk.
- `DeleteEntity(world, entity)`: Destroys the entity, runs cleanup policies (`OnDelete` / `OnDeleteTarget`), and recycles its ID.
- `ClearEntity(world, entity)`: Removes all components/pairs from the entity while keeping it alive.
- `DisableEntity(world, entity)` / `EnableEntity(world, entity)`: Adds/removes `IdDisabled`. Disabled entities are skipped by queries unless `IdDisabled` is explicitly queried.
- `SetName` / `GetName` / `Lookup`: Hierarchical dot-separated naming (`"Parent.Child"`).

## Component Operations

| Procedure | Behavior |
|---|---|
| `RegisterComponent(world, T, name)` | Registers Odin type `T` and returns its `EntityId` |
| `Add(world, e, T)` | Adds `T` (default-initialized) if not present |
| `Remove(world, e, T)` | Removes `T` and invokes `OnRemove` hooks/observers |
| `Get(world, e, T)` | Returns `^T` (checks `IsA` inheritance if not owned) or `nil` |
| `GetMut(world, e, T)` | Returns mutable `^T` owned directly by `e` |
| `Ensure(world, e, T)` | Adds `T` if missing and returns `^T` |
| `Set(world, e, value)` | Ensures `T`, copies `value`, and calls `Modified` (`IdOnSet`) |
| `Modified(world, e, T)` | Marks column dirty for change detection and fires `IdOnSet` |

## Type & Component Hooks

Use `SetHooks(world, T, TypeHooks{...})` to attach lifecycle callbacks:
- **Type hooks**: `ctor`, `dtor`, `copy`, `move`, `cmp`
- **Component hooks**: `onAdd`, `onSet`, `onRemove`, `onReplace`

## Singletons

Singletons store a component on the component's own `EntityId`, avoiding archetype fragmentation on a global entity:

```odin
GameConfig :: struct { gravity: f32 }

Flecs.SetSingleton(world, GameConfig{gravity = 9.81})
cfg := Flecs.GetSingleton(world, GameConfig)
```

## Modules

Use `ImportModule(world, name, initProc)` to group components, systems, and prefabs under a module scope (`SetScope` / `GetScope`).
