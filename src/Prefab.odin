package Flecs

import "core:mem"

// ============================================================================
// Prefabs, IsA Inheritance, AutoOverride, and Slots
// ============================================================================

NewPrefab :: proc(world: ^World, name: string = "") -> EntityId {
    e := NewEntity(world, name)
    AddId(world, e, IdPrefab)
    return e
}

IsPrefab :: #force_inline proc(world: ^World, entity: EntityId) -> bool {
    return HasId(world, entity, IdPrefab)
}

Instantiate :: proc(world: ^World, prefab: EntityId, name: string = "") -> EntityId {
    inst := NewEntity(world, name)
    AddPair(world, inst, IdIsA, prefab)
    return inst
}

AutoOverride :: proc(world: ^World, entity: EntityId, $T: typeid) {
    id := GetComponentId(world, T)
    AddId(world, entity, AddIdFlag(id, AutoOverrideFlag))
}

Slot :: proc(world: ^World, instance: EntityId, prefabChild: EntityId) -> EntityId {
    // Look for child of `instance` with (SlotOf, prefabChild)
    children := Children(world, instance, context.temp_allocator)
    slotPair := MakePair(IdSlotOf, prefabChild)
    for c in children {
        if HasId(world, c, slotPair) {
            return c
        }
    }
    return NullEntity
}

@(private)
HandleIsAAdded :: proc(world: ^World, instance: EntityId, prefab: EntityId) {
    if !IsAlive(world, prefab) {
        return
    }
    rPrefab := EntityIndexGet(&world.entityIndex, prefab)
    if rPrefab == nil || rPrefab.table == nil {
        return
    }
    pTable := rPrefab.table
    pRow := int(EntityRecordGetRow(rPrefab))

    // Copy components that have OnInstantiate == Override (Copy) or AutoOverrideFlag
    for tid, idx in pTable.typeIds {
        if tid == IdPrefab || (IsPair(tid) && PairFirstRaw(tid) == IdChildOf) {
            continue
        }
        baseId := RemoveIdFlag(tid, AutoOverrideFlag)
        isAutoOverride := HasIdFlag(tid, AutoOverrideFlag)

        cr := ComponentIndexGet(&world.componentIndex, baseId)
        shouldCopy := isAutoOverride
        if !shouldCopy && cr != nil {
            if .OnInstantiateDontInherit in cr.flags {
                continue
            }
            if !(.OnInstantiateInherit in cr.flags) {
                // Default policy is Copy (Override)
                shouldCopy = true
            }
        } else if !shouldCopy {
            shouldCopy = true
        }

        if shouldCopy {
            colIdx := int(pTable.typeToCol[idx])
            if colIdx >= 0 {
                srcPtr := TableGetColumnPtr(pTable, colIdx, pRow)
                SetComponentRaw(world, instance, baseId, srcPtr, pTable.columns[colIdx].size)
            } else {
                AddId(world, instance, baseId)
            }
        }
    }

    // Instantiate prefab children recursively
    prefabChildren := Children(world, prefab, context.temp_allocator)
    for pc in prefabChildren {
        childName := GetName(world, pc)
        childInst := Instantiate(world, pc, childName)
        AddPair(world, childInst, IdChildOf, instance)
        AddPair(world, childInst, IdSlotOf, pc)
    }
}

GetInheritedRaw :: proc(world: ^World, table: ^Table, id: Id) -> rawptr {
    if table == nil || !(.HasIsA in table.flags) {
        return nil
    }
    for tid in table.typeIds {
        if IsPair(tid) && PairFirstRaw(tid) == IdIsA {
            base := GetAlive(world, PairSecondRaw(tid))
            if base == NullEntity { continue }
            ptr := GetIdRaw(world, base, id)
            if ptr != nil {
                return ptr
            }
        }
    }
    return nil
}

HasInheritedId :: proc(world: ^World, table: ^Table, id: Id) -> bool {
    if table == nil || !(.HasIsA in table.flags) {
        return false
    }
    for tid in table.typeIds {
        if IsPair(tid) && PairFirstRaw(tid) == IdIsA {
            base := GetAlive(world, PairSecondRaw(tid))
            if base == NullEntity { continue }
            if HasId(world, base, id) {
                return true
            }
        }
    }
    return false
}
