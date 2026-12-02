# Quickstart

This guide introduces the core building blocks of **OdinFlecs**: Worlds, Entities, Components, Tags, Pairs, Hierarchies, Queries, and Systems.

## Creating a World

All ECS state lives inside a `World`. You can create multiple independent worlds if needed.

```odin
world := Flecs.CreateWorld()
defer Flecs.DestroyWorld(world)
```

## Entities & Components

Entities are 64-bit `EntityId` handles (`u64`). Components are plain Odin structs, and Tags are zero-sized structs (`struct {}`).

```odin
Position :: struct { x, y: f32 }
Enemy    :: struct {} // Tag (zero size, no memory column allocated)

e := Flecs.NewEntity(world, "Goblin")
Flecs.Set(world, e, Position{10, 20})
Flecs.Add(world, e, Enemy)

pos := Flecs.Get(world, e, Position)
```

## Relationships & Pairs

A **Pair** combines two entities `(Relationship, Target)` into a single 64-bit `Id`.

```odin
likes := Flecs.NewEntity(world, "Likes")
apples := Flecs.NewEntity(world, "Apples")

Flecs.AddPair(world, e, likes, apples)
if Flecs.HasPair(world, e, likes, apples) {
    // ...
}
```

## Hierarchies

Built-in `IdChildOf` creates parent-child trees with automatic recursive deletion and hierarchical path lookup:

```odin
ship := Flecs.NewEntity(world, "SpaceShip")
cockpit := Flecs.NewEntity(world, "Cockpit")
Flecs.SetParent(world, cockpit, ship)

found := Flecs.Lookup(world, "SpaceShip.Cockpit") // returns cockpit
```

## Queries & Systems

Queries iterate over contiguous component arrays (`Field(it, T, index)`):

```odin
posId := Flecs.RegisterComponent(world, Position, "Position")
velId := Flecs.RegisterComponent(world, Velocity, "Velocity")

Flecs.CreateSystem(world, Flecs.SystemDesc{
    name     = "MoveSystem",
    phase    = Flecs.IdOnUpdate,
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

Flecs.Progress(world, 0.016)
```
