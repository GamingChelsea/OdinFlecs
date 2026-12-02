package Flecs

import "core:fmt"
import "core:reflect"

// Registers an Odin type as an ECS component (or tag if size == 0) in the World.
// Idempotent: calling multiple times for the same type returns the same EntityId.
RegisterComponent :: proc(world: ^World, $T: typeid, name: string = "") -> EntityId {
    if id, ok := world.typeIds[T]; ok {
        return id
    }

    ti := type_info_of(T)
    compName := name
    ownsName := false
    if compName == "" {
        compName = fmt.aprintf("%v", typeid_of(T), allocator = world.allocator)
        ownsName = true
    }

    // Check if an entity with this name already exists
    entity := Lookup(world, compName)
    if entity == NullEntity {
        entity = NewEntity(world, compName)
    }

    size := size_of(T)
    align := align_of(T)

    info := new(TypeInfo, world.allocator)
    info.component = entity
    info.size = size
    info.alignment = align
    info.name = compName
    info.ownsName = ownsName
    info.odinType = T

    world.typeIds[T] = entity
    world.typeInfos[entity] = info

    cr := ComponentIndexEnsure(world, entity)
    cr.typeInfo = info
    if size == 0 {
        cr.flags += {.IsTag}
    } else {
        cr.flags -= {.IsTag}
    }

    // Attach ComponentInfo component to the component's own entity
    SetComponentRaw(world, entity, IdComponent, &ComponentInfo{size = size, alignment = align}, size_of(ComponentInfo))

    // Default OnInstantiate policy is Override/Copy (matches Flecs)
    if !HasPair(world, entity, IdOnInstantiate, IdWildcard) {
        AddPair(world, entity, IdOnInstantiate, IdOverride)
    }

    return entity
}

// Sets type/component lifecycle hooks for a registered component type.
SetHooks :: proc(world: ^World, $T: typeid, hooks: TypeHooks) {
    id := RegisterComponent(world, T)
    info := world.typeInfos[id]
    info.hooks = hooks
}

GetComponentId :: #force_inline proc(world: ^World, $T: typeid) -> EntityId {
    if id, ok := world.typeIds[T]; ok {
        return id
    }
    return RegisterComponent(world, T)
}
