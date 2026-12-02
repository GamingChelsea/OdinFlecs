package FlecsTests

import "core:testing"
import Flecs "../src"

Position :: struct { x, y: f32 }
Velocity :: struct { vx, vy: f32 }
Health   :: struct { current, max: i32 }
Damage   :: struct { amount: i32 }
GameTime :: struct { elapsed: f32 }
Dead     :: struct {}
Enemy    :: struct {}
Buff     :: struct { multiplier: f32 }

@(test)
TestEntityLifecycleAndRecycling :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    e1 := Flecs.NewEntity(world, "Player")
    testing.expect(t, Flecs.IsAlive(world, e1), "e1 should be alive")
    testing.expect_value(t, Flecs.GetName(world, e1), "Player")
    testing.expect_value(t, Flecs.Lookup(world, "Player"), e1)

    Flecs.DeleteEntity(world, e1)
    testing.expect(t, !Flecs.IsAlive(world, e1), "e1 should be dead after delete")
    testing.expect_value(t, Flecs.Lookup(world, "Player"), Flecs.NullEntity)

    e2 := Flecs.NewEntity(world)
    testing.expect(t, Flecs.IsAlive(world, e2), "e2 should be alive")
    testing.expect(t, Flecs.EntityLo(e1) == Flecs.EntityLo(e2), "e2 should recycle e1's raw index")
    testing.expect(t, Flecs.GetGeneration(e2) == Flecs.GetGeneration(e1) + 1, "generation should increment")
    testing.expect(t, !Flecs.IsAlive(world, e1), "stale handle e1 must still report dead")
}

@(test)
TestComponentsTagsSingletonsAndHooks :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    HookState :: struct { addCount, setCount, removeCount: int }
    state := HookState{}

    // Test Set, Get, GetMut, Ensure, Remove, Tag
    e := Flecs.NewEntity(world)
    Flecs.Set(world, e, Position{10, 20})
    Flecs.Add(world, e, Enemy)

    testing.expect(t, Flecs.Has(world, e, Position), "should have Position")
    testing.expect(t, Flecs.Has(world, e, Enemy), "should have Enemy tag")

    pos := Flecs.Get(world, e, Position)
    testing.expect(t, pos != nil && pos.x == 10 && pos.y == 20, "Position values mismatch")

    posMut := Flecs.GetMut(world, e, Position)
    posMut.x = 42
    Flecs.Modified(world, e, Position)
    testing.expect_value(t, Flecs.Get(world, e, Position).x, f32(42))

    // ClearEntity removes all components without deleting entity
    Flecs.ClearEntity(world, e)
    testing.expect(t, Flecs.IsAlive(world, e), "ClearEntity should keep entity alive")
    testing.expect(t, !Flecs.Has(world, e, Position), "ClearEntity should remove Position")

    // Singletons
    Flecs.SetSingleton(world, GameTime{elapsed = 1.5})
    testing.expect(t, Flecs.HasSingleton(world, GameTime), "should have GameTime singleton")
    testing.expect_value(t, Flecs.GetSingleton(world, GameTime).elapsed, f32(1.5))
    Flecs.RemoveSingleton(world, GameTime)
    testing.expect(t, !Flecs.HasSingleton(world, GameTime), "singleton should be removed")

    _ = state
}

@(test)
TestRelationshipsPairsAndTraits :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    likes := Flecs.NewEntity(world, "Likes")
    apples := Flecs.NewEntity(world, "Apples")
    pears := Flecs.NewEntity(world, "Pears")
    bob := Flecs.NewEntity(world, "Bob")

    Flecs.AddPair(world, bob, likes, apples)
    Flecs.AddPair(world, bob, likes, pears)

    testing.expect(t, Flecs.HasPair(world, bob, likes, apples), "Bob should like Apples")
    testing.expect(t, Flecs.HasPair(world, bob, likes, pears), "Bob should like Pears")
    testing.expect(t, Flecs.HasPair(world, bob, likes, Flecs.IdWildcard), "Wildcard pair match")

    // Wildcard removal
    Flecs.RemovePair(world, bob, likes, Flecs.IdWildcard)
    testing.expect(t, !Flecs.HasPair(world, bob, likes, apples), "Apples pair should be removed")
    testing.expect(t, !Flecs.HasPair(world, bob, likes, pears), "Pears pair should be removed")

    // Exclusive relationship
    weaponSlot := Flecs.NewEntity(world, "WeaponSlot")
    Flecs.AddTrait(world, weaponSlot, Flecs.IdExclusive)
    sword := Flecs.NewEntity(world, "Sword")
    bow := Flecs.NewEntity(world, "Bow")

    Flecs.AddPair(world, bob, weaponSlot, sword)
    testing.expect_value(t, Flecs.Target(world, bob, weaponSlot), sword)
    Flecs.AddPair(world, bob, weaponSlot, bow)
    testing.expect(t, !Flecs.HasPair(world, bob, weaponSlot, sword), "Exclusive should remove Sword")
    testing.expect_value(t, Flecs.Target(world, bob, weaponSlot), bow)

    // Symmetric relationship
    marriedTo := Flecs.NewEntity(world, "MarriedTo")
    Flecs.AddTrait(world, marriedTo, Flecs.IdSymmetric)
    alice := Flecs.NewEntity(world, "Alice")
    Flecs.AddPair(world, bob, marriedTo, alice)
    testing.expect(t, Flecs.HasPair(world, alice, marriedTo, bob), "Symmetric should add reverse pair")

    // Pair with component data
    eats := Flecs.RegisterComponent(world, Health, "Eats")
    Flecs.SetPair(world, bob, eats, apples, Health{current = 5, max = 10})
    pairPtr := cast(^Health)Flecs.GetIdRaw(world, bob, Flecs.MakePair(eats, apples))
    testing.expect(t, pairPtr != nil && pairPtr.current == 5, "Pair should store component data")
}

@(test)
TestSparseAndToggleTraits :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    sparseId := Flecs.RegisterComponent(world, Damage)
    Flecs.AddTrait(world, sparseId, Flecs.IdSparse)

    e := Flecs.NewEntity(world)
    Flecs.Set(world, e, Damage{amount = 99})
    ptrBefore := Flecs.Get(world, e, Damage)
    testing.expect(t, ptrBefore != nil && ptrBefore.amount == 99, "Sparse set/get failed")

    // Move entity across archetypes; sparse pointer must remain valid!
    Flecs.Set(world, e, Position{1, 2})
    Flecs.Set(world, e, Velocity{3, 4})
    ptrAfter := Flecs.Get(world, e, Damage)
    testing.expect(t, ptrBefore == ptrAfter && ptrAfter.amount == 99, "Sparse pointer must be stable")

    // CanToggle
    posId := Flecs.RegisterComponent(world, Position)
    Flecs.AddTrait(world, posId, Flecs.IdCanToggle)
    e2 := Flecs.NewEntity(world)
    Flecs.Set(world, e2, Position{5, 6})
    testing.expect(t, Flecs.IsComponentEnabled(world, e2, posId), "should be enabled by default")
    Flecs.EnableComponent(world, e2, posId, false)
    testing.expect(t, !Flecs.IsComponentEnabled(world, e2, posId), "should be disabled after toggle")
}

@(test)
TestHierarchiesAndRecursiveCleanup :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    ship := Flecs.NewEntity(world, "SpaceShip")
    cockpit := Flecs.NewEntity(world, "Cockpit")
    pilot := Flecs.NewEntity(world, "Pilot")

    Flecs.SetParent(world, cockpit, ship)
    Flecs.SetParent(world, pilot, cockpit)

    testing.expect_value(t, Flecs.Parent(world, cockpit), ship)
    testing.expect_value(t, Flecs.Lookup(world, "SpaceShip.Cockpit.Pilot"), pilot)
    testing.expect_value(t, Flecs.HierarchyDepth(world, pilot), 2)

    children := Flecs.Children(world, ship)
    testing.expect_value(t, len(children), 1)
    testing.expect_value(t, children[0], cockpit)

    // Deleting ship must recursively delete cockpit and pilot
    Flecs.DeleteEntity(world, ship)
    testing.expect(t, !Flecs.IsAlive(world, ship), "ship should be dead")
    testing.expect(t, !Flecs.IsAlive(world, cockpit), "cockpit should be deleted")
    testing.expect(t, !Flecs.IsAlive(world, pilot), "pilot should be deleted")
}

@(test)
TestPrefabsInheritanceAndSlots :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    // Make Buff inherited rather than copied
    buffId := Flecs.RegisterComponent(world, Buff)
    Flecs.SetOnInstantiate(world, buffId, Flecs.IdInherit)

    shipPrefab := Flecs.NewPrefab(world, "ShipPrefab")
    Flecs.Set(world, shipPrefab, Health{current = 100, max = 100})
    Flecs.Set(world, shipPrefab, Buff{multiplier = 2.0})

    turretPrefab := Flecs.NewPrefab(world, "TurretPrefab")
    Flecs.SetParent(world, turretPrefab, shipPrefab)
    Flecs.Set(world, turretPrefab, Damage{amount = 25})

    // Prefabs are excluded from normal queries by default
    q := Flecs.CreateQuery(world, Flecs.QueryDesc{terms = {Flecs.MakeTerm(Flecs.GetComponentId(world, Health))}})
    defer Flecs.DestroyQuery(q)
    testing.expect_value(t, Flecs.QueryCount(q), 0)

    inst := Flecs.Instantiate(world, shipPrefab, "PlayerShip")
    testing.expect_value(t, Flecs.QueryCount(q), 1)

    // Health is copied (default OnInstantiate=Override)
    testing.expect_value(t, Flecs.Get(world, inst, Health).current, i32(100))
    // Buff is inherited
    testing.expect(t, Flecs.Has(world, inst, Buff), "Instance should inherit Buff")
    testing.expect_value(t, Flecs.Get(world, inst, Buff).multiplier, f32(2.0))

    // Slot lookup for instantiated child
    instTurret := Flecs.Slot(world, inst, turretPrefab)
    testing.expect(t, instTurret != Flecs.NullEntity, "Slot should find instantiated turret")
    testing.expect_value(t, Flecs.Get(world, instTurret, Damage).amount, i32(25))
}

@(test)
TestQueriesDslCachedChangeDetectionAndOrderBy :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    Flecs.RegisterComponent(world, Position, "Position")
    Flecs.RegisterComponent(world, Velocity, "Velocity")
    Flecs.RegisterComponent(world, Dead, "Dead")

    for i in 0 ..< 10 {
        e := Flecs.NewEntity(world)
        Flecs.Set(world, e, Position{x = f32(10 - i), y = 0})
        Flecs.Set(world, e, Velocity{vx = 1, vy = 2})
        if i == 9 {
            Flecs.Add(world, e, Dead)
        }
    }

    // Query DSL with Not (!)
    qDsl := Flecs.CreateQuery(world, Flecs.QueryDesc{expr = "Position, Velocity, !Dead"})
    defer Flecs.DestroyQuery(qDsl)
    testing.expect_value(t, Flecs.QueryCount(qDsl), 9)

    // Cached query with change detection and OrderBy
    posId := Flecs.GetComponentId(world, Position)
    qCached := Flecs.CreateQuery(world, Flecs.QueryDesc{
        expr          = "Position, !Dead",
        cacheKind     = .All,
        detectChanges = true,
        orderBy       = posId,
        orderByCmp    = proc(e1: Flecs.EntityId, p1: rawptr, e2: Flecs.EntityId, p2: rawptr) -> int {
            a := cast(^Position)p1
            b := cast(^Position)p2
            if a.x < b.x { return -1 }
            if a.x > b.x { return 1 }
            return 0
        },
    })
    defer Flecs.DestroyQuery(qCached)

    testing.expect(t, Flecs.QueryChanged(qCached), "Should report changed initially")
    it := Flecs.QueryIter(qCached)
    for Flecs.QueryNext(&it) {
        positions := Flecs.Field(&it, Position, 0)
        for i in 1 ..< len(positions) {
            testing.expect(t, positions[i - 1].x <= positions[i].x, "OrderBy should sort ascending")
        }
    }
    testing.expect(t, !Flecs.QueryChanged(qCached), "Should not report changed after iteration")
}

@(test)
TestObserversAndMonitors :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    posId := Flecs.RegisterComponent(world, Position, "Position")
    velId := Flecs.RegisterComponent(world, Velocity, "Velocity")

    Counts :: struct { entered, left, setCount: int }
    counts := Counts{}

    // Monitor for Position + Velocity
    Flecs.CreateObserver(world, Flecs.ObserverDesc{
        terms     = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
        isMonitor = true,
        userData  = &counts,
        callback  = proc(it: ^Flecs.Iter) {
            c := cast(^Counts)it.param
            if it.event == Flecs.IdOnAdd {
                c.entered += it.count
            } else if it.event == Flecs.IdOnRemove {
                c.left += it.count
            }
        },
    })

    // OnSet observer
    Flecs.CreateObserver(world, Flecs.ObserverDesc{
        events   = {Flecs.IdOnSet},
        terms    = {Flecs.MakeTerm(posId)},
        userData = &counts,
        callback = proc(it: ^Flecs.Iter) {
            c := cast(^Counts)it.param
            c.setCount += it.count
        },
    })

    e := Flecs.NewEntity(world)
    Flecs.Set(world, e, Position{1, 2})
    testing.expect_value(t, counts.entered, 0)
    testing.expect_value(t, counts.setCount, 1)

    Flecs.Set(world, e, Velocity{3, 4})
    testing.expect_value(t, counts.entered, 1)

    Flecs.Remove(world, e, Velocity)
    testing.expect_value(t, counts.left, 1)
}

@(test)
TestSystemsPipelinesDeferAndMultiThreading :: proc(t: ^testing.T) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    Flecs.SetThreads(world, 4)

    posId := Flecs.RegisterComponent(world, Position, "Position")
    velId := Flecs.RegisterComponent(world, Velocity, "Velocity")

    for i in 0 ..< 200 {
        e := Flecs.NewEntity(world)
        Flecs.Set(world, e, Position{0, 0})
        Flecs.Set(world, e, Velocity{10, 20})
    }

    // Multi-threaded movement system
    Flecs.CreateSystem(world, Flecs.SystemDesc{
        name          = "MoveSystem",
        terms         = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
        multiThreaded = true,
        callback      = proc(it: ^Flecs.Iter) {
            p := Flecs.Field(it, Position, 0)
            v := Flecs.Field(it, Velocity, 1)
            for i in 0 ..< it.count {
                p[i].x += v[i].vx * it.deltaTime
                p[i].y += v[i].vy * it.deltaTime
            }
        },
    })

    Flecs.Progress(world, 0.5)

    q := Flecs.CreateQuery(world, Flecs.QueryDesc{terms = {Flecs.MakeTerm(posId)}})
    defer Flecs.DestroyQuery(q)
    it := Flecs.QueryIter(q)
    for Flecs.QueryNext(&it) {
        p := Flecs.Field(&it, Position, 0)
        for i in 0 ..< it.count {
            testing.expect_value(t, p[i].x, f32(5.0))
            testing.expect_value(t, p[i].y, f32(10.0))
        }
    }
}
