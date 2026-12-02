package Flecs

// ============================================================================
// Hierarchies (ChildOf, Parent, Children, OrderedChildren)
// ============================================================================

Parent :: #force_inline proc(world: ^World, entity: EntityId) -> EntityId {
    return Target(world, entity, IdChildOf)
}

SetParent :: #force_inline proc(world: ^World, entity: EntityId, parent: EntityId) {
    if parent == NullEntity {
        RemovePair(world, entity, IdChildOf, IdWildcard)
    } else {
        AddPair(world, entity, IdChildOf, parent)
    }
}

Children :: proc(world: ^World, parent: EntityId, allocator := context.temp_allocator) -> []EntityId {
    if arr, ok := world.orderedChildren[parent]; ok {
        res := make([]EntityId, len(arr), allocator)
        copy(res, arr[:])
        return res
    }

    pair := MakePair(IdChildOf, parent)
    cr := ComponentIndexGet(&world.componentIndex, pair)
    if cr == nil {
        return nil
    }

    total := 0
    for tr in cr.tables {
        total += tr.table.count
    }
    if total == 0 {
        return nil
    }

    res := make([dynamic]EntityId, 0, total, allocator)
    for tr in cr.tables {
        t := tr.table
        for i in 0 ..< t.count {
            append(&res, t.entities[i])
        }
    }
    return res[:]
}

RegisterOrderedChild :: proc(world: ^World, parent: EntityId, child: EntityId) {
    arr, ok := &world.orderedChildren[parent]
    if !ok {
        world.orderedChildren[parent] = make([dynamic]EntityId, world.allocator)
        arr = &world.orderedChildren[parent]
    }
    for existing in arr {
        if existing == child {
            return
        }
    }
    append(arr, child)
}

UnregisterOrderedChild :: proc(world: ^World, parent: EntityId, child: EntityId) {
    arr, ok := &world.orderedChildren[parent]
    if !ok {
        return
    }
    for existing, i in arr {
        if existing == child {
            ordered_remove(arr, i)
            return
        }
    }
}

SetChildOrder :: proc(world: ^World, parent: EntityId, children: []EntityId) {
    AddTrait(world, parent, IdOrderedChildren)
    arr, ok := &world.orderedChildren[parent]
    if !ok {
        world.orderedChildren[parent] = make([dynamic]EntityId, world.allocator)
        arr = &world.orderedChildren[parent]
    }
    clear(arr)
    for c in children {
        append(arr, c)
    }
}

// Computes the hierarchy depth of `entity` along `rel` (default ChildOf).
// Root entities (no parent) have depth 0.
HierarchyDepth :: proc(world: ^World, entity: EntityId, rel: EntityId = IdChildOf) -> int {
    depth := 0
    cur := Target(world, entity, rel)
    for cur != NullEntity && depth < 512 {
        depth += 1
        cur = Target(world, cur, rel)
    }
    return depth
}
