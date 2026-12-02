package Flecs

import "core:mem"

SparsePageBits :: 10
SparsePageSize :: 1 << SparsePageBits
SparsePageMask :: SparsePageSize - 1

SparsePage :: struct {
    indices: [SparsePageSize]i32, // -1 means empty
}

// High-speed SparseSet storing heterogeneous or typed component payloads out-of-table.
// Used for Sparse / DontFragment components where pointer stability or zero table fragmentation is desired.
SparseSet :: struct {
    pages:     [dynamic]^SparsePage,
    dense:     [dynamic]EntityId,
    data:      rawptr,
    elemSize:  int,
    elemAlign: int,
    count:     int,
    capacity:  int,
    typeInfo:  ^TypeInfo,
    allocator: mem.Allocator,
}

InitSparseSet :: proc(ss: ^SparseSet, elemSize, elemAlign: int, typeInfo: ^TypeInfo = nil, allocator := context.allocator) {
    ss.allocator = allocator
    ss.pages = make([dynamic]^SparsePage, allocator)
    ss.dense = make([dynamic]EntityId, allocator)
    ss.elemSize = elemSize
    ss.elemAlign = max(elemAlign, 1)
    ss.typeInfo = typeInfo
    ss.count = 0
    ss.capacity = 0
    ss.data = nil
}

DestroySparseSet :: proc(ss: ^SparseSet) {
    if ss.typeInfo != nil && ss.typeInfo.hooks.dtor != nil && ss.count > 0 && ss.elemSize > 0 {
        ss.typeInfo.hooks.dtor(ss.data, ss.count, ss.typeInfo)
    }
    for page in ss.pages {
        if page != nil {
            free(page, ss.allocator)
        }
    }
    delete(ss.pages)
    delete(ss.dense)
    if ss.data != nil {
        mem.free(ss.data, ss.allocator)
    }
}

@(private)
EnsureSparsePage :: proc(ss: ^SparseSet, id: u32) -> ^SparsePage {
    pageIdx := int(id >> SparsePageBits)
    for len(ss.pages) <= pageIdx {
        append(&ss.pages, nil)
    }
    page := ss.pages[pageIdx]
    if page == nil {
        page = new(SparsePage, ss.allocator)
        for &idx in page.indices {
            idx = -1
        }
        ss.pages[pageIdx] = page
    }
    return page
}

@(private)
GrowSparseData :: proc(ss: ^SparseSet, minCap: int) {
    if ss.elemSize == 0 || minCap <= ss.capacity {
        return
    }
    newCap := max(ss.capacity * 2, 16)
    for newCap < minCap {
        newCap *= 2
    }
    newData, err := mem.alloc(newCap * ss.elemSize, ss.elemAlign, ss.allocator)
    assert(err == nil)
    if ss.data != nil {
        if ss.count > 0 {
            mem.copy(newData, ss.data, ss.count * ss.elemSize)
        }
        mem.free(ss.data, ss.allocator)
    }
    ss.data = newData
    ss.capacity = newCap
}

SparseSetHas :: #force_inline proc(ss: ^SparseSet, entity: EntityId) -> bool {
    id := EntityLo(entity)
    pageIdx := int(id >> SparsePageBits)
    if pageIdx >= len(ss.pages) {
        return false
    }
    page := ss.pages[pageIdx]
    if page == nil {
        return false
    }
    denseIdx := page.indices[id & SparsePageMask]
    if denseIdx < 0 || int(denseIdx) >= ss.count {
        return false
    }
    return ss.dense[denseIdx] == entity
}

SparseSetGet :: #force_inline proc(ss: ^SparseSet, entity: EntityId) -> rawptr {
    id := EntityLo(entity)
    pageIdx := int(id >> SparsePageBits)
    if pageIdx >= len(ss.pages) {
        return nil
    }
    page := ss.pages[pageIdx]
    if page == nil {
        return nil
    }
    denseIdx := page.indices[id & SparsePageMask]
    if denseIdx < 0 || int(denseIdx) >= ss.count {
        return nil
    }
    if ss.dense[denseIdx] != entity {
        return nil
    }
    if ss.elemSize == 0 {
        return nil
    }
    return rawptr(uintptr(ss.data) + uintptr(int(denseIdx) * ss.elemSize))
}

SparseSetEnsure :: proc(ss: ^SparseSet, entity: EntityId) -> (ptr: rawptr, isNew: bool) {
    id := EntityLo(entity)
    page := EnsureSparsePage(ss, id)
    slot := &page.indices[id & SparsePageMask]
    if slot^ >= 0 && int(slot^) < ss.count && ss.dense[slot^] == entity {
        if ss.elemSize == 0 {
            return nil, false
        }
        return rawptr(uintptr(ss.data) + uintptr(int(slot^) * ss.elemSize)), false
    }

    denseIdx := ss.count
    slot^ = i32(denseIdx)
    append(&ss.dense, entity)
    ss.count += 1

    if ss.elemSize > 0 {
        GrowSparseData(ss, ss.count)
        ptr = rawptr(uintptr(ss.data) + uintptr(denseIdx * ss.elemSize))
        if ss.typeInfo != nil && ss.typeInfo.hooks.ctor != nil {
            ss.typeInfo.hooks.ctor(ptr, 1, ss.typeInfo)
        } else {
            mem.zero(ptr, ss.elemSize)
        }
        return ptr, true
    }
    return nil, true
}

SparseSetRemove :: proc(ss: ^SparseSet, entity: EntityId) -> bool {
    id := EntityLo(entity)
    pageIdx := int(id >> SparsePageBits)
    if pageIdx >= len(ss.pages) {
        return false
    }
    page := ss.pages[pageIdx]
    if page == nil {
        return false
    }
    slot := &page.indices[id & SparsePageMask]
    denseIdx := int(slot^)
    if denseIdx < 0 || denseIdx >= ss.count || ss.dense[denseIdx] != entity {
        return false
    }

    lastIdx := ss.count - 1
    if ss.elemSize > 0 {
        dstPtr := rawptr(uintptr(ss.data) + uintptr(denseIdx * ss.elemSize))
        if ss.typeInfo != nil && ss.typeInfo.hooks.dtor != nil {
            ss.typeInfo.hooks.dtor(dstPtr, 1, ss.typeInfo)
        }
        if denseIdx != lastIdx {
            srcPtr := rawptr(uintptr(ss.data) + uintptr(lastIdx * ss.elemSize))
            mem.copy(dstPtr, srcPtr, ss.elemSize)
        }
    }

    if denseIdx != lastIdx {
        lastEntity := ss.dense[lastIdx]
        ss.dense[denseIdx] = lastEntity
        lastId := EntityLo(lastEntity)
        lastPage := ss.pages[int(lastId >> SparsePageBits)]
        lastPage.indices[lastId & SparsePageMask] = i32(denseIdx)
    }

    pop(&ss.dense)
    ss.count -= 1
    slot^ = -1
    return true
}
