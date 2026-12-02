package FlecsBenchmarks

import "core:fmt"
import "core:time"
import Flecs "../src"

Position :: struct { x, y: f32 }
Velocity :: struct { vx, vy: f32 }
Health   :: struct { current, max: i32 }
TagA     :: struct {}
TagB     :: struct {}

BenchResult :: struct {
    name:     string,
    entities: int,
    elapsed:  time.Duration,
}

PrintBench :: proc(res: BenchResult) {
    ms := time.duration_milliseconds(res.elapsed)
    nsPerEntity := f64(time.duration_nanoseconds(res.elapsed)) / f64(max(res.entities, 1))
    fmt.printf("%-42s | %10d | %8.3f ms | %6.2f ns/ent\n", res.name, res.entities, ms, nsPerEntity)
}

main :: proc() {
    fmt.println("==========================================================================")
    fmt.println("OdinFlecs Performance Benchmarks (-o:speed)")
    fmt.println("==========================================================================")
    fmt.printf("%-42s | %10s | %11s | %s\n", "Benchmark", "Count", "Time", "Throughput")
    fmt.println("--------------------------------------------------------------------------")

    BenchEntityCreation(100_000)
    BenchAddRemoveComponents(100_000)
    BenchQueryIteration(100_000, false)
    BenchQueryIteration(100_000, true)
    BenchQueryIteration(1_000_000, true)
    BenchFragmentedIteration(100_000, 64)
    BenchSparseIteration(100_000)
    BenchMultiThreadedSystem(1_000_000, 1)
    BenchMultiThreadedSystem(1_000_000, 4)

    fmt.println("==========================================================================")
}

BenchEntityCreation :: proc(count: int) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    start := time.tick_now()
    for i in 0 ..< count {
        _ = Flecs.NewEntity(world)
    }
    elapsed := time.tick_since(start)
    PrintBench(BenchResult{"Create Entities (100k)", count, elapsed})
}

BenchAddRemoveComponents :: proc(count: int) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    entities := Flecs.NewEntities(world, count, context.allocator)
    defer delete(entities)

    Flecs.RegisterComponent(world, Position)
    Flecs.RegisterComponent(world, Velocity)

    start := time.tick_now()
    for e in entities {
        Flecs.Set(world, e, Position{1, 2})
        Flecs.Set(world, e, Velocity{3, 4})
    }
    elapsed := time.tick_since(start)
    PrintBench(BenchResult{"Set 2 Components (Position+Velocity)", count, elapsed})
}

BenchQueryIteration :: proc(count: int, cached: bool) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    posId := Flecs.RegisterComponent(world, Position)
    velId := Flecs.RegisterComponent(world, Velocity)

    entities := Flecs.NewEntities(world, count, context.allocator)
    defer delete(entities)
    for e in entities {
        Flecs.Set(world, e, Position{1, 2})
        Flecs.Set(world, e, Velocity{3, 4})
    }

    q := Flecs.CreateQuery(world, Flecs.QueryDesc{
        terms     = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
        cacheKind = cached ? .All : .None,
    })
    defer Flecs.DestroyQuery(q)

    // Warmup
    itW := Flecs.QueryIter(q)
    for Flecs.QueryNext(&itW) {}

    dt :: f32(0.016)
    start := time.tick_now()
    it := Flecs.QueryIter(q)
    for Flecs.QueryNext(&it) {
        p := Flecs.Field(&it, Position, 0)
        v := Flecs.Field(&it, Velocity, 1)
        for i in 0 ..< it.count {
            p[i].x += v[i].vx * dt
            p[i].y += v[i].vy * dt
        }
    }
    elapsed := time.tick_since(start)

    label := fmt.tprintf("Query Iter %dk (%s)", count / 1000, cached ? "Cached" : "Uncached")
    PrintBench(BenchResult{label, count, elapsed})
}

BenchFragmentedIteration :: proc(count: int, archetypes: int) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    posId := Flecs.RegisterComponent(world, Position)
    velId := Flecs.RegisterComponent(world, Velocity)

    tags := make([]Flecs.EntityId, archetypes)
    defer delete(tags)
    for &tg in tags {
        tg = Flecs.NewEntity(world)
    }

    entities := Flecs.NewEntities(world, count, context.allocator)
    defer delete(entities)
    for e, i in entities {
        Flecs.Set(world, e, Position{1, 2})
        Flecs.Set(world, e, Velocity{3, 4})
        Flecs.AddId(world, e, tags[i % archetypes])
    }

    q := Flecs.CreateQuery(world, Flecs.QueryDesc{
        terms     = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
        cacheKind = .All,
    })
    defer Flecs.DestroyQuery(q)

    start := time.tick_now()
    it := Flecs.QueryIter(q)
    for Flecs.QueryNext(&it) {
        p := Flecs.Field(&it, Position, 0)
        v := Flecs.Field(&it, Velocity, 1)
        for i in 0 ..< it.count {
            p[i].x += v[i].vx * 0.016
            p[i].y += v[i].vy * 0.016
        }
    }
    elapsed := time.tick_since(start)
    PrintBench(BenchResult{"Fragmented Iter (64 Archetypes)", count, elapsed})
}

BenchSparseIteration :: proc(count: int) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    dmgId := Flecs.RegisterComponent(world, Health)
    Flecs.AddTrait(world, dmgId, Flecs.IdSparse)

    entities := Flecs.NewEntities(world, count, context.allocator)
    defer delete(entities)
    for e in entities {
        Flecs.Set(world, e, Health{100, 100})
    }

    cr := Flecs.ComponentIndexGet(&world.componentIndex, dmgId)
    start := time.tick_now()
    data := (cast([^]Health)cr.sparse.data)[:cr.sparse.count]
    for &h in data {
        h.current -= 1
    }
    elapsed := time.tick_since(start)
    PrintBench(BenchResult{"Sparse Dense-Array Iteration", count, elapsed})
}

BenchMultiThreadedSystem :: proc(count: int, threads: int) {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)
    Flecs.SetThreads(world, threads)

    posId := Flecs.RegisterComponent(world, Position)
    velId := Flecs.RegisterComponent(world, Velocity)

    entities := Flecs.NewEntities(world, count, context.allocator)
    defer delete(entities)
    for e in entities {
        Flecs.Set(world, e, Position{1, 2})
        Flecs.Set(world, e, Velocity{3, 4})
    }

    Flecs.CreateSystem(world, Flecs.SystemDesc{
        terms         = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
        multiThreaded = threads > 1,
        callback      = proc(it: ^Flecs.Iter) {
            p := Flecs.Field(it, Position, 0)
            v := Flecs.Field(it, Velocity, 1)
            for i in 0 ..< it.count {
                p[i].x += v[i].vx * it.deltaTime
                p[i].y += v[i].vy * it.deltaTime
            }
        },
    })

    // Warmup
    Flecs.Progress(world, 0.016)

    start := time.tick_now()
    Flecs.Progress(world, 0.016)
    elapsed := time.tick_since(start)

    label := fmt.tprintf("System Progress 1M (%d Thread%s)", threads, threads == 1 ? "" : "s")
    PrintBench(BenchResult{label, count, elapsed})
}
