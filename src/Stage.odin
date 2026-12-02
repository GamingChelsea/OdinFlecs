package Flecs

import "core:mem"

Stage :: struct {
    id:         int,
    world:      ^World,
    deferCount: i32,
    commands:   [dynamic]Command,
    payloads:   [dynamic]byte,
    allocator:  mem.Allocator,
}

CreateStage :: proc(world: ^World, id: int, allocator := context.allocator) -> ^Stage {
    s := new(Stage, allocator)
    s.id = id
    s.world = world
    s.allocator = allocator
    s.commands = make([dynamic]Command, allocator)
    s.payloads = make([dynamic]byte, allocator)
    return s
}

DestroyStage :: proc(s: ^Stage) {
    if s == nil {
        return
    }
    delete(s.commands)
    delete(s.payloads)
    free(s, s.allocator)
}

GetMainStage :: #force_inline proc(world: ^World) -> ^Stage {
    return world.stages[0]
}

DeferBegin :: proc(world: ^World) -> bool {
    stage := GetMainStage(world)
    stage.deferCount += 1
    world.readonly = true
    return stage.deferCount == 1
}

DeferEnd :: proc(world: ^World) -> bool {
    stage := GetMainStage(world)
    if stage.deferCount <= 0 {
        return false
    }
    stage.deferCount -= 1
    if stage.deferCount == 0 {
        world.readonly = false
        for s in world.stages {
            FlushStageCommands(s)
        }
        return true
    }
    return false
}

IsDeferred :: #force_inline proc(world: ^World) -> bool {
    return world.readonly
}

Merge :: proc(world: ^World) {
    prev := world.readonly
    world.readonly = false
    for s in world.stages {
        FlushStageCommands(s)
    }
    world.readonly = prev
}

SetThreads :: proc(world: ^World, threads: int) {
    target := max(threads, 1)
    for len(world.stages) < target {
        idx := len(world.stages)
        append(&world.stages, CreateStage(world, idx, world.allocator))
    }
}

GetThreadCount :: proc(world: ^World) -> int {
    return len(world.stages)
}
