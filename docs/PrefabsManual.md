# Prefabs Manual

Prefabs are reusable entity templates tagged with `IdPrefab`. Prefab entities are automatically excluded from normal queries unless `IdPrefab` is explicitly included in the query.

## Creating & Instantiating Prefabs

```odin
shipPrefab := Flecs.NewPrefab(world, "ShipPrefab")
Flecs.Set(world, shipPrefab, Health{100, 100})

playerShip := Flecs.Instantiate(world, shipPrefab, "PlayerShip")
```

## Instantiation Policies (`OnInstantiate`)

Configure how each component behaves when `Instantiate(world, prefab)` is called via `SetOnInstantiate(world, compId, policy)`:

| Policy | Behavior |
|---|---|
| `IdOverride` (default) | Copies the component value onto the new instance |
| `IdInherit` | Shares the component on the prefab (read via `Get` and `IsSelf == false` in queries); setting it on the instance creates a local override |
| `IdDontInherit` | Component is not copied or inherited by instances |

## Auto-Override

Use `AutoOverride(world, prefab, T)` to mark a specific prefab component to be copied onto instances even if the component's default policy is `IdInherit`.

## Prefab Hierarchies & Slots

Prefabs can have child entities. When instantiated, the child subtree is instantiated under the new instance, and each child receives `(IdSlotOf, prefabChild)` so you can look it up directly:

```odin
instTurret := Flecs.Slot(world, playerShip, turretPrefab)
```
