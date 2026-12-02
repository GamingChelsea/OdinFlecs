# Game Development Examples

Three complete, runnable game-development examples are included in `examples/`.

## 1. Space Shooter (`examples/SpaceShooter`)
Demonstrates:
- Prefabs (`NewPrefab`, `Instantiate`) and child `Slot`s (`TurretPrefab`)
- Pipeline phases (`IdOnUpdate`, `IdPostUpdate`)
- `CreateTimer` / `tickSource` for weapon cooldowns
- Deferred entity spawning & `DeleteEntity` during `Progress`

Run:
```powershell
odin run examples/SpaceShooter
```

## 2. RPG Inventory & Status Effects (`examples/RpgInventory`)
Demonstrates:
- `IdExclusive` equipment slot relationships (`EquippedWeapon`)
- Component-valued pairs (`SetPair` with `ItemBonus`)
- `IdOnSet` observers for stat changes
- `isMonitor = true` multi-term monitors (`Poisoned` + `Stunned`)

Run:
```powershell
odin run examples/RpgInventory
```

## 3. Tower Defense Spatial Targeting (`examples/TowerDefense`)
Demonstrates:
- `ImportModule` for organizing components
- `IdCanToggle` bitset toggling (`EnableComponent` / `IsComponentEnabled`) without archetype moves
- Cached queries with spatial `groupBy` (`InCell`) and `orderBy` (`PathDist`)

Run:
```powershell
odin run examples/TowerDefense
```
