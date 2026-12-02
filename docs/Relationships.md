# Relationships & Pairs

Relationships allow entities to reference other entities as first-class components. A **Pair** is a 64-bit `Id` encoding `(Relationship, Target)`.

## Terminology

| Term | Meaning |
|---|---|
| **Pair** | `MakePair(first, second)` with `PairFlag` set |
| **Relationship** (`first`) | The first element of a pair (`PairFirst(world, pair)`) |
| **Target** (`second`) | The second element of a pair (`PairSecond(world, pair)`) |
| **Wildcard** | `IdWildcard` (`*`) matches all pairs; `IdAny` (`_`) matches at most one |

## Adding & Querying Pairs

An entity can have multiple targets for the same relationship:

```odin
eats := Flecs.NewEntity(world, "Eats")
apples := Flecs.NewEntity(world, "Apples")
pears := Flecs.NewEntity(world, "Pears")

Flecs.AddPair(world, bob, eats, apples)
Flecs.AddPair(world, bob, eats, pears)

hasAny := Flecs.HasPair(world, bob, eats, Flecs.IdWildcard) // true
firstTarget := Flecs.Target(world, bob, eats, 0)         // apples
```

## Pair Data Rules

A pair can carry component data (`SetPair`):
1. If `first` has `IdPairIsTag`, the pair stores **no data**.
2. Else if `first` is a registered component with `size > 0`, the pair stores `first`'s type.
3. Else if `second` is a registered component with `size > 0`, the pair stores `second`'s type.
4. Otherwise, the pair is a tag.

## Built-in Relationships

- `IdChildOf`: Parent-child hierarchies (`Exclusive`, `Acyclic`, `Traversable`, `OnDeleteTarget(Delete)`).
- `IdIsA`: Prefab / prototype inheritance (`Acyclic`, `Transitive`, `Traversable`).
- `IdDependsOn`: System and phase execution ordering (`Acyclic`, `Traversable`).
- `IdWith`: Automatically adds companion components when an ID is added.
