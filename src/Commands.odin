package Flecs

import "core:mem"

CommandKind :: enum u8 {
    Add,
    Remove,
    Set,
    Delete,
    Clear,
}

Command :: struct {
    kind:          CommandKind,
    entity:        EntityId,
    id:            Id,
    payloadOffset: int,
    payloadSize:   int,
}

CmdAddId :: proc(stage: ^Stage, entity: EntityId, id: Id) {
    append(&stage.commands, Command{
        kind   = .Add,
        entity = entity,
        id     = id,
    })
}

CmdRemoveId :: proc(stage: ^Stage, entity: EntityId, id: Id) {
    append(&stage.commands, Command{
        kind   = .Remove,
        entity = entity,
        id     = id,
    })
}

CmdSetRaw :: proc(stage: ^Stage, entity: EntityId, id: Id, data: rawptr, size: int) {
    offset := len(stage.payloads)
    if data != nil && size > 0 {
        oldLen := len(stage.payloads)
        resize(&stage.payloads, oldLen + size)
        mem.copy(&stage.payloads[oldLen], data, size)
    }
    append(&stage.commands, Command{
        kind          = .Set,
        entity        = entity,
        id            = id,
        payloadOffset = offset,
        payloadSize   = size,
    })
}

CmdDeleteEntity :: proc(stage: ^Stage, entity: EntityId) {
    append(&stage.commands, Command{
        kind   = .Delete,
        entity = entity,
    })
}

CmdClearEntity :: proc(stage: ^Stage, entity: EntityId) {
    append(&stage.commands, Command{
        kind   = .Clear,
        entity = entity,
    })
}

FlushStageCommands :: proc(stage: ^Stage) {
    if len(stage.commands) == 0 {
        return
    }
    world := stage.world
    prevReadonly := world.readonly
    world.readonly = false

    // Snapshot and clear so nested flushes (from observers) don't collide
    cmds := make([]Command, len(stage.commands), context.temp_allocator)
    copy(cmds, stage.commands[:])
    payloads := make([]byte, len(stage.payloads), context.temp_allocator)
    copy(payloads, stage.payloads[:])

    clear(&stage.commands)
    clear(&stage.payloads)

    for &cmd in cmds {
        if !IsAlive(world, cmd.entity) {
            continue
        }
        switch cmd.kind {
        case .Add:
            AddId(world, cmd.entity, cmd.id)
        case .Remove:
            RemoveId(world, cmd.entity, cmd.id)
        case .Set:
            dataPtr: rawptr = nil
            if cmd.payloadSize > 0 {
                dataPtr = &payloads[cmd.payloadOffset]
            }
            SetComponentRaw(world, cmd.entity, cmd.id, dataPtr, cmd.payloadSize)
        case .Delete:
            DeleteEntity(world, cmd.entity)
        case .Clear:
            ClearEntity(world, cmd.entity)
        }
    }

    world.readonly = prevReadonly
}
