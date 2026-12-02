package TowerDefense

import "core:fmt"
import Flecs "../../src"

Position  :: struct { x, y: f32 }
PathDist  :: struct { distToGoal: f32 }
Shield    :: struct { strength: i32 }
GridCell  :: struct {}

// Spatial Module demonstrating ImportModule + SetScope
SpatialModule :: proc(world: ^Flecs.World, mod: Flecs.EntityId) {
    Flecs.RegisterComponent(world, Position, "Position")
    Flecs.RegisterComponent(world, GridCell, "GridCell")
}

main :: proc() {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    Flecs.ImportModule(world, "Spatial", SpatialModule)

    posId := Flecs.GetComponentId(world, Position)
    distId := Flecs.RegisterComponent(world, PathDist, "PathDist")
    shieldId := Flecs.RegisterComponent(world, Shield, "Shield")
    Flecs.AddTrait(world, shieldId, Flecs.IdCanToggle)

    cellRel := Flecs.NewEntity(world, "InCell")
    Flecs.AddTrait(world, cellRel, Flecs.IdExclusive)

    cell0 := Flecs.NewEntity(world, "Cell_0_0")
    cell1 := Flecs.NewEntity(world, "Cell_1_0")

    // Spawn enemies in different grid cells with varying distances to goal
    for i in 0 ..< 4 {
        e := Flecs.NewEntity(world, fmt.tprintf("Goblin_%d", i))
        Flecs.Set(world, e, Position{f32(i * 10), 0})
        Flecs.Set(world, e, PathDist{distToGoal = f32(40 - i * 10)})
        Flecs.Set(world, e, Shield{strength = 50})
        Flecs.AddPair(world, e, cellRel, i < 2 ? cell0 : cell1)
        if i == 0 {
            // Disable shield on Goblin_0 without moving archetypes
            Flecs.EnableComponent(world, e, shieldId, false)
        }
    }

    // Cached query grouped by spatial GridCell and ordered by closest to goal
    q := Flecs.CreateQuery(world, Flecs.QueryDesc{
        terms      = {Flecs.MakeTerm(posId), Flecs.MakeTerm(distId)},
        cacheKind  = .All,
        groupBy    = cellRel,
        orderBy    = distId,
        orderByCmp = proc(e1: Flecs.EntityId, p1: rawptr, e2: Flecs.EntityId, p2: rawptr) -> int {
            d1 := (cast(^PathDist)p1).distToGoal
            d2 := (cast(^PathDist)p2).distToGoal
            if d1 < d2 { return -1 }
            if d1 > d2 { return 1 }
            return 0
        },
    })
    defer Flecs.DestroyQuery(q)

    it := Flecs.QueryIter(q)
    for Flecs.QueryNext(&it) {
        cellName := Flecs.GetName(world, Flecs.EntityId(it.groupId))
        dists := Flecs.Field(&it, PathDist, 1)
        fmt.printf("Group [%s]: %d enemies\n", cellName, it.count)
        for i in 0 ..< it.count {
            e := it.entities[i]
            shieldOn := Flecs.IsComponentEnabled(world, e, shieldId)
            fmt.printf("  - %s (dist=%.1f, shieldEnabled=%v)\n",
                Flecs.GetName(world, e), dists[i].distToGoal, shieldOn)
        }
    }
}
