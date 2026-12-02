# Hierarchies Manual

Hierarchies in OdinFlecs are built using the built-in `IdChildOf` relationship.

## Creating & Querying Hierarchies

```odin
ship := Flecs.NewEntity(world, "SpaceShip")
cockpit := Flecs.NewEntity(world, "Cockpit")
Flecs.SetParent(world, cockpit, ship)

parent := Flecs.Parent(world, cockpit)   // returns ship
children := Flecs.Children(world, ship)  // returns []EntityId{cockpit}
```

## Recursive Cleanup

Because `IdChildOf` has `(IdOnDeleteTarget, IdDelete)`, calling `DeleteEntity(world, ship)` automatically deletes `cockpit` and all nested descendants depth-last (children before parents).

## Ordered Children

By default, `Children(world, parent)` iterates child tables in archetype order. To preserve explicit or insertion order even when children move between archetypes, attach `IdOrderedChildren` or call `SetChildOrder(world, parent, orderedSlice)`.

## Hierarchy Traversal in Queries

- **Up Traversal** (`TermRefFlag.Up`): Resolves a component from the entity's parent chain (e.g., reading a parent's `Transform`). When a field comes from an ancestor, `IsSelf(it, index)` is `false` and `Field(it, T, index)` returns a 1-element slice shared across the table!
- **Cascade Traversal** (`TermRefFlag.Cascade`): Groups and sorts matched tables by `HierarchyDepth` (roots at depth 0 first, then depth 1, etc.) — ideal for hierarchical transform propagation in a single pass.
