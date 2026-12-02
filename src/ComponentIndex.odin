package Flecs

import "core:mem"

ComponentRecord :: struct {
    id:            Id,
    flags:         ComponentFlags,
    typeInfo:      ^TypeInfo,
    tables:        [dynamic]^TableRecord,
    tableMap:      map[u32]int, // table.id -> index in tables
    nonEmptyCount: int,
    sparse:        ^SparseSet,
    pairChildren:  [dynamic]Id, // Concrete pair IDs registered under this wildcard (Rel, *) or (*, Tgt)
    allocator:     mem.Allocator,
}

ComponentIndex :: struct {
    records:   map[Id]^ComponentRecord,
    allocator: mem.Allocator,
}

InitComponentIndex :: proc(ci: ^ComponentIndex, allocator := context.allocator) {
    ci.allocator = allocator
    ci.records = make(map[Id]^ComponentRecord, 64, allocator)
}

DestroyComponentIndex :: proc(ci: ^ComponentIndex) {
    for _, cr in ci.records {
        DestroyComponentRecord(cr)
    }
    delete(ci.records)
}

DestroyComponentRecord :: proc(cr: ^ComponentRecord) {
    if cr.sparse != nil {
        DestroySparseSet(cr.sparse)
        free(cr.sparse, cr.allocator)
    }
    delete(cr.tables)
    delete(cr.tableMap)
    delete(cr.pairChildren)
    free(cr, cr.allocator)
}

ComponentIndexGet :: #force_inline proc(ci: ^ComponentIndex, id: Id) -> ^ComponentRecord {
    return ci.records[id] or_else nil
}

ComponentIndexEnsure :: proc(world: ^World, id: Id) -> ^ComponentRecord {
    ci := &world.componentIndex
    if cr, ok := ci.records[id]; ok {
        return cr
    }

    cr := new(ComponentRecord, ci.allocator)
    cr.id = id
    cr.allocator = ci.allocator
    cr.tables = make([dynamic]^TableRecord, ci.allocator)
    cr.tableMap = make(map[u32]int, 8, ci.allocator)
    cr.pairChildren = make([dynamic]Id, ci.allocator)
    ci.records[id] = cr

    // Inherit/compute flags & typeInfo
    if IsPair(id) {
        first := PairFirstRaw(id)
        second := PairSecondRaw(id)

        // Register under (first, *) and (*, second) wildcards if concrete pair
        if first != IdWildcard && second != IdWildcard && first != IdAny && second != IdAny {
            wcFirst := MakePair(first, IdWildcard)
            crWcFirst := ComponentIndexEnsure(world, wcFirst)
            append(&crWcFirst.pairChildren, id)

            wcSecond := MakePair(IdWildcard, second)
            crWcSecond := ComponentIndexEnsure(world, wcSecond)
            append(&crWcSecond.pairChildren, id)

            // Resolve typeInfo for pair: PairIsTag -> first -> second
            crFirst := ComponentIndexGet(ci, first)
            crSecond := ComponentIndexGet(ci, second)
            if crFirst != nil && .PairIsTag in crFirst.flags {
                cr.flags += {.IsTag}
            } else if crFirst != nil && crFirst.typeInfo != nil && crFirst.typeInfo.size > 0 {
                cr.typeInfo = crFirst.typeInfo
            } else if crSecond != nil && crSecond.typeInfo != nil && crSecond.typeInfo.size > 0 {
                cr.typeInfo = crSecond.typeInfo
            } else {
                cr.flags += {.IsTag}
            }

            if crFirst != nil {
                if .Sparse in crFirst.flags { cr.flags += {.Sparse} }
                if .DontFragment in crFirst.flags { cr.flags += {.DontFragment} }
                if .CanToggle in crFirst.flags { cr.flags += {.CanToggle} }
            }
        } else {
            cr.flags += {.IsTag}
        }
    } else {
        if ti, ok := world.typeInfos[id]; ok {
            cr.typeInfo = ti
            if ti.size == 0 {
                cr.flags += {.IsTag}
            }
        }
    }

    if (.Sparse in cr.flags || .DontFragment in cr.flags) && cr.sparse == nil {
        cr.sparse = new(SparseSet, ci.allocator)
        elemSize := cr.typeInfo != nil ? cr.typeInfo.size : 0
        elemAlign := cr.typeInfo != nil ? cr.typeInfo.alignment : 1
        InitSparseSet(cr.sparse, elemSize, elemAlign, cr.typeInfo, ci.allocator)
    }

    return cr
}

ComponentRecordAddTable :: proc(cr: ^ComponentRecord, tr: ^TableRecord) {
    if _, exists := cr.tableMap[tr.table.id]; exists {
        return
    }
    idx := len(cr.tables)
    append(&cr.tables, tr)
    cr.tableMap[tr.table.id] = idx
}

ComponentRecordRemoveTable :: proc(cr: ^ComponentRecord, tableId: u32) {
    idx, exists := cr.tableMap[tableId]
    if !exists {
        return
    }
    lastIdx := len(cr.tables) - 1
    if idx != lastIdx {
        lastTr := cr.tables[lastIdx]
        cr.tables[idx] = lastTr
        cr.tableMap[lastTr.table.id] = idx
    }
    pop(&cr.tables)
    delete_key(&cr.tableMap, tableId)
}
