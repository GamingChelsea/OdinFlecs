package Flecs

import "core:mem"

EntityPageBits :: 12
EntityPageSize :: 1 << EntityPageBits
EntityPageMask :: EntityPageSize - 1

EntityRecord :: struct {
    table: ^Table,
    row:   u32, // Low 27 bits = table row, high 5 bits = EntityFlag*
    dense: i32, // Index into EntityIndex.dense
}

EntityIndexPage :: struct {
    records: [EntityPageSize]EntityRecord,
}

EntityIndex :: struct {
    pages:      [dynamic]^EntityIndexPage,
    dense:      [dynamic]EntityId,
    aliveCount: i32,
    maxId:      u32,
    allocator:  mem.Allocator,
}

InitEntityIndex :: proc(ei: ^EntityIndex, allocator := context.allocator) {
    ei.allocator = allocator
    ei.pages = make([dynamic]^EntityIndexPage, allocator)
    ei.dense = make([dynamic]EntityId, allocator)
    append(&ei.dense, NullEntity) // Index 0 reserved
    ei.aliveCount = 1
    ei.maxId = FirstUserEntityId
}

DestroyEntityIndex :: proc(ei: ^EntityIndex) {
    for page in ei.pages {
        if page != nil {
            free(page, ei.allocator)
        }
    }
    delete(ei.pages)
    delete(ei.dense)
}

@(private)
EnsureEntityPage :: proc(ei: ^EntityIndex, id: u32) -> ^EntityIndexPage {
    pageIdx := int(id >> EntityPageBits)
    for len(ei.pages) <= pageIdx {
        append(&ei.pages, nil)
    }
    page := ei.pages[pageIdx]
    if page == nil {
        page = new(EntityIndexPage, ei.allocator)
        ei.pages[pageIdx] = page
    }
    return page
}

EntityIndexGetAny :: #force_inline proc(ei: ^EntityIndex, entity: EntityId) -> ^EntityRecord {
    id := EntityLo(entity)
    pageIdx := int(id >> EntityPageBits)
    if pageIdx >= len(ei.pages) {
        return nil
    }
    page := ei.pages[pageIdx]
    if page == nil {
        return nil
    }
    return &page.records[id & EntityPageMask]
}

EntityIndexGet :: #force_inline proc(ei: ^EntityIndex, entity: EntityId) -> ^EntityRecord {
    r := EntityIndexGetAny(ei, entity)
    if r == nil || r.dense == 0 || r.dense >= ei.aliveCount {
        return nil
    }
    if ei.dense[r.dense] != entity {
        return nil
    }
    return r
}

EntityIndexEnsure :: proc(ei: ^EntityIndex, entity: EntityId) -> ^EntityRecord {
    id := EntityLo(entity)
    page := EnsureEntityPage(ei, id)
    r := &page.records[id & EntityPageMask]

    denseIdx := r.dense
    if denseIdx != 0 {
        if denseIdx < ei.aliveCount {
            return r
        }
        // Revive recycled entity slot
        aliveIdx := ei.aliveCount
        swapEntity := ei.dense[aliveIdx]
        swapRecord := EntityIndexGetAny(ei, swapEntity)
        swapRecord.dense = denseIdx
        ei.dense[denseIdx] = swapEntity
        ei.dense[aliveIdx] = entity
        r.dense = aliveIdx
        ei.aliveCount += 1
        return r
    }

    // New entity slot
    denseIdx = i32(len(ei.dense))
    append(&ei.dense, entity)
    aliveIdx := ei.aliveCount
    if denseIdx != aliveIdx {
        swapEntity := ei.dense[aliveIdx]
        swapRecord := EntityIndexGetAny(ei, swapEntity)
        swapRecord.dense = denseIdx
        ei.dense[denseIdx] = swapEntity
        ei.dense[aliveIdx] = entity
    }
    r.dense = aliveIdx
    ei.aliveCount += 1

    if id >= ei.maxId {
        ei.maxId = id + 1
    }
    return r
}

EntityIndexNewId :: proc(ei: ^EntityIndex) -> EntityId {
    if int(ei.aliveCount) < len(ei.dense) {
        entity := ei.dense[ei.aliveCount]
        ei.aliveCount += 1
        return entity
    }

    id := ei.maxId
    ei.maxId += 1
    entity := EntityId(id)
    page := EnsureEntityPage(ei, id)
    r := &page.records[id & EntityPageMask]
    r.dense = ei.aliveCount
    append(&ei.dense, entity)
    ei.aliveCount += 1
    return entity
}

EntityIndexRemove :: proc(ei: ^EntityIndex, entity: EntityId) {
    r := EntityIndexGet(ei, entity)
    if r == nil {
        return
    }
    denseIdx := r.dense
    ei.aliveCount -= 1
    lastAliveIdx := ei.aliveCount

    if denseIdx != lastAliveIdx {
        lastEntity := ei.dense[lastAliveIdx]
        lastRecord := EntityIndexGetAny(ei, lastEntity)
        lastRecord.dense = denseIdx
        ei.dense[denseIdx] = lastEntity
    }

    ei.dense[lastAliveIdx] = IncGeneration(entity)
    r.dense = lastAliveIdx
    r.table = nil
    r.row = 0
}

EntityIndexIsAlive :: #force_inline proc(ei: ^EntityIndex, entity: EntityId) -> bool {
    if entity == NullEntity {
        return false
    }
    r := EntityIndexGetAny(ei, entity)
    if r == nil || r.dense == 0 || r.dense >= ei.aliveCount {
        return false
    }
    return ei.dense[r.dense] == entity
}

EntityIndexGetAlive :: #force_inline proc(ei: ^EntityIndex, entity: EntityId) -> EntityId {
    if entity == NullEntity {
        return NullEntity
    }
    r := EntityIndexGetAny(ei, entity)
    if r == nil || r.dense == 0 || r.dense >= ei.aliveCount {
        return NullEntity
    }
    return ei.dense[r.dense]
}

EntityRecordGetRow :: #force_inline proc(r: ^EntityRecord) -> u32 {
    return r.row & RowMask
}

EntityRecordSetRow :: #force_inline proc(r: ^EntityRecord, row: u32) {
    r.row = (r.row & RowFlagsMask) | (row & RowMask)
}

EntityRecordHasFlag :: #force_inline proc(r: ^EntityRecord, flag: u32) -> bool {
    return (r.row & flag) != 0
}

EntityRecordAddFlag :: #force_inline proc(r: ^EntityRecord, flag: u32) {
    r.row |= flag
}
