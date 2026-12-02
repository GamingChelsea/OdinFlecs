package Flecs

import "core:mem"
import "core:strings"

// ============================================================================
// Entity Lifecycle
// ============================================================================

NewEntity :: proc(world: ^World, name: string = "") -> EntityId {
    if world.readonly {
        // In readonly mode, allocate an ID and enqueue creation
        id := EntityIndexNewId(&world.entityIndex)
        r := EntityIndexGetAny(&world.entityIndex, id)
        r.table = world.rootTable
        row := TableAppend(world.rootTable, id)
        EntityRecordSetRow(r, u32(row))
        if name != "" {
            SetName(world, id, name)
        }
        if world.scope != NullEntity {
            CmdAddId(GetMainStage(world), id, MakePair(IdChildOf, world.scope))
        }
        return id
    }

    id := EntityIndexNewId(&world.entityIndex)
    r := EntityIndexGetAny(&world.entityIndex, id)
    r.table = world.rootTable
    row := TableAppend(world.rootTable, id)
    EntityRecordSetRow(r, u32(row))

    if world.scope != NullEntity {
        AddPair(world, id, IdChildOf, world.scope)
    }
    if name != "" {
        SetName(world, id, name)
    }
    return id
}

// Bulk-creates `count` entities in a single table allocation for maximum throughput.
NewEntities :: proc(world: ^World, count: int, allocator := context.temp_allocator) -> []EntityId {
    result := make([]EntityId, count, allocator)
    for i in 0 ..< count {
        id := EntityIndexNewId(&world.entityIndex)
        r := EntityIndexGetAny(&world.entityIndex, id)
        r.table = world.rootTable
        row := TableAppend(world.rootTable, id)
        EntityRecordSetRow(r, u32(row))
        result[i] = id
    }
    return result
}

IsAlive :: #force_inline proc(world: ^World, entity: EntityId) -> bool {
    return EntityIndexIsAlive(&world.entityIndex, entity)
}

GetAlive :: #force_inline proc(world: ^World, entity: EntityId) -> EntityId {
    return EntityIndexGetAlive(&world.entityIndex, entity)
}

PairFirst :: #force_inline proc(world: ^World, pair: Id) -> EntityId {
    return GetAlive(world, PairFirstRaw(pair))
}

PairSecond :: #force_inline proc(world: ^World, pair: Id) -> EntityId {
    return GetAlive(world, PairSecondRaw(pair))
}

DeleteEntity :: proc(world: ^World, entity: EntityId) {
    if !IsAlive(world, entity) {
        return
    }
    if world.readonly {
        CmdDeleteEntity(GetMainStage(world), entity)
        return
    }
    CleanupOnDeleteEntity(world, entity)
}

ClearEntity :: proc(world: ^World, entity: EntityId) {
    if !IsAlive(world, entity) {
        return
    }
    if world.readonly {
        CmdClearEntity(GetMainStage(world), entity)
        return
    }
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil || r.table == world.rootTable {
        return
    }
    srcTable := r.table
    srcRow := int(EntityRecordGetRow(r))

    // Emit OnRemove for all IDs
    for id in srcTable.typeIds {
        EmitEvent(world, IdOnRemove, id, srcTable, entity)
    }

    _, swapped := TableMoveEntity(srcTable, srcRow, world.rootTable, entity)
    dstRow := world.rootTable.count - 1
    r.table = world.rootTable
    EntityRecordSetRow(r, u32(dstRow))
    if swapped != NullEntity {
        sr := EntityIndexGet(&world.entityIndex, swapped)
        if sr != nil {
            EntityRecordSetRow(sr, u32(srcRow))
        }
    }
}

EnableEntity :: proc(world: ^World, entity: EntityId) {
    RemoveId(world, entity, IdDisabled)
}

DisableEntity :: proc(world: ^World, entity: EntityId) {
    AddId(world, entity, IdDisabled)
}

IsEnabled :: proc(world: ^World, entity: EntityId) -> bool {
    return !HasId(world, entity, IdDisabled)
}

// ============================================================================
// Entity Naming & Hierarchical Path Lookup
// ============================================================================

SetName :: proc(world: ^World, entity: EntityId, name: string) {
    if !IsAlive(world, entity) {
        return
    }
    parent := Parent(world, entity)
    if oldName, ok := world.names[entity]; ok {
        if scopeMap, hasScope := &world.nameLookup[parent]; hasScope {
            delete_key(scopeMap, oldName)
        }
        delete(oldName, world.allocator)
    }
    if name == "" {
        delete_key(&world.names, entity)
        return
    }
    cloned := strings.clone(name, world.allocator)
    world.names[entity] = cloned
    scopeMap, hasScope := &world.nameLookup[parent]
    if !hasScope {
        world.nameLookup[parent] = make(map[string]EntityId, 16, world.allocator)
        scopeMap = &world.nameLookup[parent]
    }
    scopeMap[cloned] = entity
}

GetName :: proc(world: ^World, entity: EntityId) -> string {
    return world.names[entity] or_else ""
}

Lookup :: proc(world: ^World, path: string, parent: EntityId = NullEntity) -> EntityId {
    if path == "" {
        return NullEntity
    }
    curParent := parent
    remaining := path
    for {
        dotIdx := strings.index_byte(remaining, '.')
        segment := remaining
        if dotIdx >= 0 {
            segment = remaining[:dotIdx]
            remaining = remaining[dotIdx + 1:]
        }
        scopeMap, hasScope := world.nameLookup[curParent]
        if !hasScope {
            return NullEntity
        }
        found, ok := scopeMap[segment]
        if !ok || !IsAlive(world, found) {
            return NullEntity
        }
        if dotIdx < 0 {
            return found
        }
        curParent = found
    }
}

// ============================================================================
// Component / Tag / Pair Operations
// ============================================================================

Add :: proc(world: ^World, entity: EntityId, $T: typeid) {
    id := GetComponentId(world, T)
    AddId(world, entity, id)
}

AddId :: proc(world: ^World, entity: EntityId, id: Id) {
    if !IsAlive(world, entity) {
        return
    }
    if world.readonly {
        CmdAddId(GetMainStage(world), entity, id)
        return
    }

    r := EntityIndexGet(&world.entityIndex, entity)
    cr := ComponentIndexEnsure(world, id)

    // Handle Sparse / DontFragment storage
    if .Sparse in cr.flags || .DontFragment in cr.flags {
        _, isNew := SparseSetEnsure(cr.sparse, entity)
        if isNew {
            EmitEvent(world, IdOnAdd, id, r.table, entity)
        }
        return
    }

    // Handle Exclusive relationship replacement
    if IsPair(id) {
        first := PairFirstRaw(id)
        second := PairSecondRaw(id)
        crFirst := ComponentIndexGet(&world.componentIndex, first)
        if crFirst != nil {
            if .Exclusive in crFirst.flags {
                // Remove any existing pair with same relationship
                existingTarget := Target(world, entity, first)
                if existingTarget != NullEntity && existingTarget != second {
                    RemovePair(world, entity, first, existingTarget)
                }
            }
            if .Acyclic in crFirst.flags {
                if first == second || CheckCycle(world, entity, first, second) {
                    panic("Flecs: Acyclic relationship cycle detected")
                }
            }
            if .Symmetric in crFirst.flags && entity != second {
                revPair := MakePair(first, entity)
                if !HasId(world, second, revPair) {
                    // Add symmetric pair without infinite recursion
                    AddIdDirect(world, second, revPair)
                }
            }
        }
    }

    AddIdDirect(world, entity, id)

    // Handle With trait: auto-add companion IDs
    if !IsPair(id) {
        HandleWithTrait(world, entity, id)
    }

    // Handle IsA instantiation (copy/auto-override)
    if IsPair(id) && PairFirstRaw(id) == IdIsA {
        HandleIsAAdded(world, entity, PairSecondRaw(id))
    }

    // Handle OrderedChildren
    if IsPair(id) && PairFirstRaw(id) == IdChildOf {
        parent := PairSecondRaw(id)
        crParent := ComponentIndexGet(&world.componentIndex, parent)
        if crParent != nil && .OrderedChildren in crParent.flags {
            RegisterOrderedChild(world, parent, entity)
        }
        // Update nameLookup scope if entity already has a name
        if name, hasName := world.names[entity]; hasName {
            SetName(world, entity, name)
        }
    }
}

@(private)
AddIdDirect :: proc(world: ^World, entity: EntityId, id: Id) {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil {
        return
    }
    srcTable := r.table
    if TableFindTypeIndex(srcTable, id) >= 0 {
        return
    }

    dstTable := TableTraverseAdd(world, srcTable, id)
    if dstTable == srcTable {
        return
    }

    srcRow := int(EntityRecordGetRow(r))
    dstRow, swapped := TableMoveEntity(srcTable, srcRow, dstTable, entity)
    r.table = dstTable
    EntityRecordSetRow(r, u32(dstRow))
    if swapped != NullEntity {
        sr := EntityIndexGet(&world.entityIndex, swapped)
        if sr != nil {
            EntityRecordSetRow(sr, u32(srcRow))
        }
    }

    // Invoke component onAdd hook if registered
    cr := ComponentIndexGet(&world.componentIndex, id)
    if cr != nil && cr.typeInfo != nil && cr.typeInfo.hooks.onAdd != nil {
        InvokeHook(world, dstTable, dstRow, id, cr.typeInfo.hooks.onAdd)
    }

    EmitEvent(world, IdOnAdd, id, dstTable, entity)
}

Remove :: proc(world: ^World, entity: EntityId, $T: typeid) {
    id := GetComponentId(world, T)
    RemoveId(world, entity, id)
}

RemoveId :: proc(world: ^World, entity: EntityId, id: Id) {
    if !IsAlive(world, entity) {
        return
    }
    if world.readonly {
        CmdRemoveId(GetMainStage(world), entity, id)
        return
    }

    // Handle wildcard pair removal e.g. RemovePair(e, Rel, Wildcard)
    if IsPair(id) && (PairSecondRaw(id) == IdWildcard || PairFirstRaw(id) == IdWildcard) {
        r := EntityIndexGet(&world.entityIndex, entity)
        if r == nil || r.table == nil {
            return
        }
        toRemove := make([dynamic]Id, context.temp_allocator)
        f := PairFirstRaw(id)
        s := PairSecondRaw(id)
        for tid in r.table.typeIds {
            if !IsPair(tid) { continue }
            tf := PairFirstRaw(tid)
            ts := PairSecondRaw(tid)
            if (f == IdWildcard || f == tf) && (s == IdWildcard || s == ts) {
                append(&toRemove, tid)
            }
        }
        for rid in toRemove {
            RemoveId(world, entity, rid)
        }
        return
    }

    r := EntityIndexGet(&world.entityIndex, entity)
    cr := ComponentIndexGet(&world.componentIndex, id)
    if cr != nil && (.Sparse in cr.flags || .DontFragment in cr.flags) {
        if SparseSetHas(cr.sparse, entity) {
            EmitEvent(world, IdOnRemove, id, r.table, entity)
            SparseSetRemove(cr.sparse, entity)
        }
        return
    }

    if r == nil || r.table == nil {
        return
    }
    srcTable := r.table
    if TableFindTypeIndex(srcTable, id) < 0 {
        return
    }

    // Emit OnRemove before removing data so observers/hooks can still read it!
    srcRow := int(EntityRecordGetRow(r))
    if cr != nil && cr.typeInfo != nil && cr.typeInfo.hooks.onRemove != nil {
        InvokeHook(world, srcTable, srcRow, id, cr.typeInfo.hooks.onRemove)
    }
    EmitEvent(world, IdOnRemove, id, srcTable, entity)

    // Symmetric cleanup
    if IsPair(id) {
        first := PairFirstRaw(id)
        second := PairSecondRaw(id)
        crFirst := ComponentIndexGet(&world.componentIndex, first)
        if crFirst != nil && .Symmetric in crFirst.flags && entity != second {
            revPair := MakePair(first, entity)
            if HasId(world, second, revPair) {
                RemoveIdDirect(world, second, revPair)
            }
        }
        if first == IdChildOf {
            UnregisterOrderedChild(world, second, entity)
        }
    }

    RemoveIdDirect(world, entity, id)
}

@(private)
RemoveIdDirect :: proc(world: ^World, entity: EntityId, id: Id) {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil {
        return
    }
    srcTable := r.table
    if TableFindTypeIndex(srcTable, id) < 0 {
        return
    }
    dstTable := TableTraverseRemove(world, srcTable, id)
    srcRow := int(EntityRecordGetRow(r))
    dstRow, swapped := TableMoveEntity(srcTable, srcRow, dstTable, entity)
    r.table = dstTable
    EntityRecordSetRow(r, u32(dstRow))
    if swapped != NullEntity {
        sr := EntityIndexGet(&world.entityIndex, swapped)
        if sr != nil {
            EntityRecordSetRow(sr, u32(srcRow))
        }
    }
}

Set :: proc(world: ^World, entity: EntityId, value: $T) {
    id := GetComponentId(world, T)
    val := value
    SetComponentRaw(world, entity, id, &val, size_of(T))
}

SetPair :: proc(world: ^World, entity: EntityId, first: EntityId, second: EntityId, value: $T) {
    pair := MakePair(first, second)
    val := value
    SetComponentRaw(world, entity, pair, &val, size_of(T))
}

SetComponentRaw :: proc(world: ^World, entity: EntityId, id: Id, data: rawptr, size: int) {
    if !IsAlive(world, entity) {
        return
    }
    if world.readonly {
        CmdSetRaw(GetMainStage(world), entity, id, data, size)
        return
    }

    ptr, _ := EnsureIdRaw(world, entity, id)
    if ptr != nil && data != nil && size > 0 {
        cr := ComponentIndexGet(&world.componentIndex, id)
        if cr != nil && cr.typeInfo != nil && cr.typeInfo.hooks.copy != nil {
            cr.typeInfo.hooks.copy(ptr, data, 1, cr.typeInfo)
        } else {
            mem.copy(ptr, data, size)
        }
    }
    ModifiedId(world, entity, id)
}

Ensure :: proc(world: ^World, entity: EntityId, $T: typeid) -> ^T {
    id := GetComponentId(world, T)
    ptr, _ := EnsureIdRaw(world, entity, id)
    return cast(^T)ptr
}

@(private)
EnsureIdRaw :: proc(world: ^World, entity: EntityId, id: Id) -> (ptr: rawptr, isNew: bool) {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil {
        return nil, false
    }
    cr := ComponentIndexEnsure(world, id)

    if .Sparse in cr.flags || .DontFragment in cr.flags {
        p, added := SparseSetEnsure(cr.sparse, entity)
        if added {
            EmitEvent(world, IdOnAdd, id, r.table, entity)
        }
        return p, added
    }

    if r.table != nil {
        colIdx := TableFindColumnIndex(r.table, id)
        if colIdx >= 0 {
            return TableGetColumnPtr(r.table, colIdx, int(EntityRecordGetRow(r))), false
        }
    }

    AddId(world, entity, id)
    r = EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil {
        return nil, true
    }
    colIdx := TableFindColumnIndex(r.table, id)
    if colIdx < 0 {
        return nil, true
    }
    return TableGetColumnPtr(r.table, colIdx, int(EntityRecordGetRow(r))), true
}

Get :: #force_inline proc(world: ^World, entity: EntityId, $T: typeid) -> ^T {
    id := GetComponentId(world, T)
    return cast(^T)GetIdRaw(world, entity, id)
}

GetMut :: #force_inline proc(world: ^World, entity: EntityId, $T: typeid) -> ^T {
    id := GetComponentId(world, T)
    return cast(^T)GetMutIdRaw(world, entity, id)
}

GetIdRaw :: proc(world: ^World, entity: EntityId, id: Id) -> rawptr {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil {
        return nil
    }
    cr := ComponentIndexGet(&world.componentIndex, id)
    if cr != nil && (.Sparse in cr.flags || .DontFragment in cr.flags) {
        return SparseSetGet(cr.sparse, entity)
    }
    if r.table != nil {
        ptr := TableGetComponentPtr(r.table, id, int(EntityRecordGetRow(r)))
        if ptr != nil {
            return ptr
        }
        // Check IsA inheritance if not found directly on entity
        if .HasIsA in r.table.flags {
            return GetInheritedRaw(world, r.table, id)
        }
    }
    return nil
}

GetMutIdRaw :: proc(world: ^World, entity: EntityId, id: Id) -> rawptr {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil {
        return nil
    }
    cr := ComponentIndexGet(&world.componentIndex, id)
    if cr != nil && (.Sparse in cr.flags || .DontFragment in cr.flags) {
        return SparseSetGet(cr.sparse, entity)
    }
    if r.table == nil {
        return nil
    }
    return TableGetComponentPtr(r.table, id, int(EntityRecordGetRow(r)))
}

Modified :: proc(world: ^World, entity: EntityId, $T: typeid) {
    id := GetComponentId(world, T)
    ModifiedId(world, entity, id)
}

ModifiedId :: proc(world: ^World, entity: EntityId, id: Id) {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil {
        return
    }
    colIdx := TableFindColumnIndex(r.table, id)
    if colIdx >= 0 {
        TableMarkDirty(r.table, colIdx)
    }
    row := int(EntityRecordGetRow(r))
    cr := ComponentIndexGet(&world.componentIndex, id)
    if cr != nil && cr.typeInfo != nil && cr.typeInfo.hooks.onSet != nil {
        InvokeHook(world, r.table, row, id, cr.typeInfo.hooks.onSet)
    }
    EmitEvent(world, IdOnSet, id, r.table, entity)
}

Has :: #force_inline proc(world: ^World, entity: EntityId, $T: typeid) -> bool {
    id := GetComponentId(world, T)
    return HasId(world, entity, id)
}

HasId :: proc(world: ^World, entity: EntityId, id: Id) -> bool {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil {
        return false
    }
    cr := ComponentIndexGet(&world.componentIndex, id)
    if cr != nil && (.Sparse in cr.flags || .DontFragment in cr.flags) {
        return SparseSetHas(cr.sparse, entity)
    }
    if r.table == nil {
        return false
    }
    if IsWildcard(id) {
        f := PairFirstRaw(id)
        s := PairSecondRaw(id)
        for tid in r.table.typeIds {
            if !IsPair(tid) { continue }
            tf := PairFirstRaw(tid)
            ts := PairSecondRaw(tid)
            if (f == IdWildcard || f == IdAny || f == tf) && (s == IdWildcard || s == IdAny || s == ts) {
                return true
            }
        }
        return false
    }
    if TableFindTypeIndex(r.table, id) >= 0 {
        return true
    }
    if .HasIsA in r.table.flags && id != IdPrefab {
        return GetInheritedRaw(world, r.table, id) != nil || HasInheritedId(world, r.table, id)
    }
    return false
}

// ============================================================================
// Pair Helpers
// ============================================================================

AddPair :: #force_inline proc(world: ^World, entity: EntityId, first, second: EntityId) {
    AddId(world, entity, MakePair(first, second))
}

RemovePair :: #force_inline proc(world: ^World, entity: EntityId, first, second: EntityId) {
    RemoveId(world, entity, MakePair(first, second))
}

HasPair :: #force_inline proc(world: ^World, entity: EntityId, first, second: EntityId) -> bool {
    return HasId(world, entity, MakePair(first, second))
}

Target :: proc(world: ^World, entity: EntityId, rel: EntityId, index: int = 0) -> EntityId {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil {
        return NullEntity
    }
    cur := 0
    for tid in r.table.typeIds {
        if IsPair(tid) && PairFirstRaw(tid) == rel {
            if cur == index {
                return GetAlive(world, PairSecondRaw(tid))
            }
            cur += 1
        }
    }
    return NullEntity
}

// Toggle support (CanToggle trait)
EnableComponent :: proc(world: ^World, entity: EntityId, id: Id, enabled := true) {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil || !(.HasToggle in r.table.flags) {
        return
    }
    if bs, ok := &r.table.toggleSets[id]; ok {
        ToggleBitsetSet(bs, int(EntityRecordGetRow(r)), enabled)
    }
}

IsComponentEnabled :: proc(world: ^World, entity: EntityId, id: Id) -> bool {
    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil || r.table == nil {
        return false
    }
    if TableFindTypeIndex(r.table, id) < 0 {
        return false
    }
    if !(.HasToggle in r.table.flags) {
        return true
    }
    if bs, ok := &r.table.toggleSets[id]; ok {
        return ToggleBitsetGet(bs, int(EntityRecordGetRow(r)))
    }
    return true
}

@(private)
InvokeHook :: proc(world: ^World, table: ^Table, row: int, id: Id, cb: HookCallback) {
    it := Iter{
        world    = world,
        table    = table,
        count    = 1,
        offset   = row,
        entities = table.entities[row : row + 1],
    }
    colIdx := TableFindColumnIndex(table, id)
    if colIdx >= 0 {
        it.fieldCount = 1
        it.ptrs[0] = TableGetColumnPtr(table, colIdx, row)
        it.sizes[0] = table.columns[colIdx].size
    }
    cb(&it)
}
