# Queries Manual

Queries match entities across archetype tables and yield contiguous SoA component slices for cache-friendly iteration.

## Creating Queries

### Programmatic Terms
```odin
q := Flecs.CreateQuery(world, Flecs.QueryDesc{
    terms = {
        Flecs.MakeTerm(posId),
        Flecs.MakeTerm(velId),
        Flecs.MakeTerm(deadId, .Not),
        Flecs.MakeTerm(shieldId, .Optional),
    },
})
defer Flecs.DestroyQuery(q)
```

### Query DSL (`expr`)
```odin
q := Flecs.CreateQuery(world, Flecs.QueryDesc{
    expr = "[in] Position, [out] Velocity, !Dead, ?Shield",
})
```

## Iterating Results

```odin
it := Flecs.QueryIter(q)
for Flecs.QueryNext(&it) {
    p := Flecs.Field(&it, Position, 0)
    v := Flecs.Field(&it, Velocity, 1)
    hasShield := Flecs.IsSet(&it, 3)

    for i in 0 ..< it.count {
        // Direct contiguous array access
        p[i].x += v[i].vx * it.deltaTime
    }
}
```

## Cached Queries, Grouping, Sorting & Change Detection

Setting `cacheKind = .All` (or `.Auto`) maintains a `QueryCache`:
- **Grouping (`groupBy` / `groupByProc`)**: Sorts matched tables by group ID (e.g., spatial grid cells or `Cascade` depth).
- **Sorting (`orderBy` / `orderByCmp`)**: Sorts entities and columns by a component comparator.
- **Change Detection (`detectChanges = true`)**: `QueryChanged(q)` checks table `dirtyState` version counters in O(matched tables) and returns `true` only if any matched component or entity count changed since the last iteration.
