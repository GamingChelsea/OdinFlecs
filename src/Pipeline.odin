package Flecs

import "core:time"

// ============================================================================
// Built-in Phases, Custom Pipelines, and World.Progress
// ============================================================================

@(private)
InitBuiltinPipeline :: proc(w: ^World) {
    phases := [?]EntityId{
        IdOnLoad,
        IdPostLoad,
        IdPreUpdate,
        IdOnUpdate,
        IdOnValidate,
        IdPostUpdate,
        IdPreStore,
        IdOnStore,
    }

    AddId(w, IdOnStart, IdPhase)
    for p, i in phases {
        AddId(w, p, IdPhase)
        if i > 0 {
            AddPair(w, p, IdDependsOn, phases[i - 1])
        }
    }
    w.pipeline = IdPipeline
}

Progress :: proc(world: ^World, deltaTime: f32 = 0) -> bool {
    if world.isFini {
        return false
    }

    // Compute deltaTime if not provided
    dt := deltaTime
    now := time.tick_now()
    if dt <= 0 {
        if world.tickCount == 0 {
            dt = 1.0 / 60.0
        } else {
            dur := time.tick_diff(world.lastTickTime, now)
            dt = f32(time.duration_seconds(dur))
            if dt <= 0 { dt = 1.0 / 60.0 }
        }
    }
    world.lastTickTime = now
    world.deltaTime = dt
    world.worldTime += f64(dt)

    // Update active timers
    UpdateTimers(world, dt)

    // Run OnStart phase once on first tick
    if world.tickCount == 0 {
        RunPhaseSystems(world, IdOnStart, dt)
    }

    phases := [?]EntityId{
        IdOnLoad,
        IdPostLoad,
        IdPreUpdate,
        IdOnUpdate,
        IdOnValidate,
        IdPostUpdate,
        IdPreStore,
        IdOnStore,
    }

    DeferBegin(world)
    for phase in phases {
        RunPhaseSystems(world, phase, dt)
        // Sync point between phases so structural commands are visible to next phase
        DeferEnd(world)
        DeferBegin(world)
    }
    DeferEnd(world)

    world.tickCount += 1
    return !world.isFini
}

@(private)
RunPhaseSystems :: proc(world: ^World, phase: EntityId, dt: f32) {
    for sys in world.systemList {
        if HasPair(world, sys.entity, IdDependsOn, phase) {
            RunSystem(world, sys, dt)
        }
    }
}

@(private)
UpdateTimers :: proc(world: ^World, dt: f32) {
    timerId := GetComponentId(world, Timer)
    cr := ComponentIndexGet(&world.componentIndex, timerId)
    if cr == nil {
        return
    }
    for tr in cr.tables {
        t := tr.table
        if t.count == 0 { continue }
        colTimer := TableFindColumnIndex(t, timerId)
        colTs := TableFindColumnIndex(t, IdTickSource)
        if colTimer < 0 || colTs < 0 { continue }

        timers := (cast([^]Timer)t.columns[colTimer].data)[:t.count]
        ticks := (cast([^]TickSource)t.columns[colTs].data)[:t.count]

        for i in 0 ..< t.count {
            if !timers[i].active {
                ticks[i].tick = false
                continue
            }
            timers[i].time += dt
            if timers[i].time >= timers[i].timeout {
                ticks[i].tick = true
                ticks[i].timeElapsed = timers[i].time
                timers[i].time = 0
                if timers[i].singleShot {
                    timers[i].active = false
                }
            } else {
                ticks[i].tick = false
            }
        }
    }
}
