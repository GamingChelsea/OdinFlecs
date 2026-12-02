package Flecs

import "core:thread"

SystemCallback :: #type proc(it: ^Iter)

SystemDesc :: struct {
    name:          string,
    terms:         []Term,
    expr:          string,
    phase:         EntityId,
    callback:      SystemCallback,
    interval:      f32,
    rate:          i32,
    tickSource:    EntityId,
    multiThreaded: bool,
    immediate:     bool,
    userData:      rawptr,
    cacheKind:     CacheKind,
    groupBy:       EntityId,
    groupByProc:   GroupByProc,
    groupByCtx:    rawptr,
    orderBy:       EntityId,
    orderByCmp:    OrderByCmpProc,
}

System :: struct {
    entity:        EntityId,
    query:         ^Query,
    callback:      SystemCallback,
    interval:      f32,
    rate:          i32,
    tickSource:    EntityId,
    timeElapsed:   f32,
    tickCount:     i32,
    multiThreaded: bool,
    immediate:     bool,
    userData:      rawptr,
}

CreateSystem :: proc(world: ^World, desc: SystemDesc) -> ^System {
    sys := new(System, world.allocator)
    sys.entity = NewEntity(world, desc.name)
    AddId(world, sys.entity, IdSystem)

    phase := desc.phase != NullEntity ? desc.phase : IdOnUpdate
    AddPair(world, sys.entity, IdDependsOn, phase)

    sys.callback = desc.callback
    sys.interval = desc.interval
    sys.rate = desc.rate
    sys.tickSource = desc.tickSource
    sys.multiThreaded = desc.multiThreaded
    sys.immediate = desc.immediate
    sys.userData = desc.userData

    if len(desc.terms) > 0 || desc.expr != "" {
        qDesc := QueryDesc{
            terms       = desc.terms,
            expr        = desc.expr,
            cacheKind   = desc.cacheKind == .Default ? .Auto : desc.cacheKind,
            groupBy     = desc.groupBy,
            groupByProc = desc.groupByProc,
            groupByCtx  = desc.groupByCtx,
            orderBy     = desc.orderBy,
            orderByCmp  = desc.orderByCmp,
        }
        sys.query = CreateQuery(world, qDesc)
    }

    world.systems[sys.entity] = sys
    append(&world.systemList, sys)
    return sys
}

SetInterval :: proc(world: ^World, sys: ^System, interval: f32) {
    sys.interval = interval
}

SetRate :: proc(world: ^World, sys: ^System, rate: i32, tickSource: EntityId = NullEntity) {
    sys.rate = rate
    if tickSource != NullEntity {
        sys.tickSource = tickSource
    }
}

CreateTimer :: proc(world: ^World, interval: f32, name: string = "") -> EntityId {
    e := NewEntity(world, name)
    Set(world, e, TickSource{tick = false, timeElapsed = 0})
    Set(world, e, Timer{timeout = interval, active = true})
    return e
}

RunSystem :: proc(world: ^World, sys: ^System, deltaTime: f32) {
    if sys == nil || sys.callback == nil {
        return
    }
    if !IsAlive(world, sys.entity) || HasId(world, sys.entity, IdDisabled) {
        return
    }

    // Check TickSource / interval / rate
    dt := deltaTime
    if sys.tickSource != NullEntity {
        ts := Get(world, sys.tickSource, TickSource)
        if ts == nil || !ts.tick {
            return
        }
        dt = ts.timeElapsed
    } else if sys.interval > 0 {
        sys.timeElapsed += deltaTime
        if sys.timeElapsed < sys.interval {
            return
        }
        dt = sys.timeElapsed
        sys.timeElapsed = 0
    }

    if sys.rate > 0 {
        sys.tickCount += 1
        if sys.tickCount < sys.rate {
            return
        }
        sys.tickCount = 0
    }

    // Task (no query terms): invoke once
    if sys.query == nil {
        it := Iter{
            world     = world,
            deltaTime = dt,
            param     = sys.userData,
        }
        sys.callback(&it)
        return
    }

    // Immediate systems opt out of readonly staging
    wasReadonly := world.readonly
    if sys.immediate && wasReadonly {
        DeferEnd(world)
    }

    it := QueryIter(sys.query)
    it.deltaTime = dt
    it.param = sys.userData

    if sys.multiThreaded && len(world.stages) > 1 {
        RunSystemMultiThreaded(world, sys, &it)
    } else {
        for QueryNext(&it) {
            it.deltaTime = dt
            it.param = sys.userData
            sys.callback(&it)
        }
    }

    if sys.immediate && wasReadonly {
        DeferBegin(world)
    }
}

@(private)
WorkerTaskData :: struct {
    sys:       ^System,
    it:        Iter,
    startRow:  int,
    endRow:    int,
    deltaTime: f32,
}

@(private)
RunSystemMultiThreaded :: proc(world: ^World, sys: ^System, baseIt: ^Iter) {
    threadCount := len(world.stages)
    for QueryNext(baseIt) {
        if baseIt.count < threadCount * 4 {
            baseIt.deltaTime = baseIt.deltaTime
            baseIt.param = sys.userData
            sys.callback(baseIt)
            continue
        }

        chunkSize := (baseIt.count + threadCount - 1) / threadCount
        threads := make([dynamic]^thread.Thread, 0, threadCount, context.temp_allocator)
        tasks := make([]WorkerTaskData, threadCount, context.temp_allocator)

        for tIdx in 0 ..< threadCount {
            start := tIdx * chunkSize
            if start >= baseIt.count { break }
            end := min(start + chunkSize, baseIt.count)
            sliceCount := end - start

            subIt := baseIt^
            subIt.count = sliceCount
            subIt.offset = start
            subIt.entities = baseIt.entities[start:end]
            subIt.param = sys.userData
            for fIdx in 0 ..< baseIt.fieldCount {
                if IsSelf(&subIt, fIdx) && baseIt.ptrs[fIdx] != nil && baseIt.sizes[fIdx] > 0 {
                    subIt.ptrs[fIdx] = rawptr(uintptr(baseIt.ptrs[fIdx]) + uintptr(start * baseIt.sizes[fIdx]))
                }
            }

            tasks[tIdx] = WorkerTaskData{
                sys       = sys,
                it        = subIt,
                startRow  = start,
                endRow    = end,
                deltaTime = baseIt.deltaTime,
            }

            th := thread.create_and_start_with_data(&tasks[tIdx], proc(data: rawptr) {
                task := cast(^WorkerTaskData)data
                task.sys.callback(&task.it)
            })
            append(&threads, th)
        }

        for th in threads {
            thread.join(th)
            thread.destroy(th)
        }
    }
}
