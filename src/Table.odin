package Flecs

import "core:mem"

TableFlag :: enum u32 {
    HasPairs,
    HasIsA,
    HasChildOf,
    IsPrefab,
    IsDisabled,
    HasToggle,
    HasTraversable,
    HasOverrides,
}

TableFlags :: bit_set[TableFlag; u32]

Column :: struct {
    data:     rawptr,
    typeInfo: ^TypeInfo,
    size:     int,
    align:    int,
}

ToggleBitset :: struct {
    bits:  [dynamic]u64,
    count: int,
}

Table :: struct {
    id:           u32,
    hash:         u64,
    typeIds:      []Id,
    entities:     [^]EntityId,
    columns:      []Column,
    count:        int,
    capacity:     int,
    componentMap: [HiComponentId]i16, // >0: colIdx+1, <0: -(typeIdx+1), 0: absent
    typeToCol:    []i16,              // typeIdx -> colIdx (-1 if tag)
    colToType:    []i16,              // colIdx -> typeIdx
    dirtyState:   []i32,              // [0..<len(columns)] column versions, [len(columns)] table version
    bloomFilter:  u64,
    flags:        TableFlags,
    toggleSets:   map[Id]ToggleBitset,
    edges:        TableGraphNode,
    records:      []TableRecord,
    lock:         i32,
    allocator:    mem.Allocator,
}

TableRecord :: struct {
    componentRecord: ^ComponentRecord,
    table:           ^Table,
    index:           i16, // First index in table.typeIds
    count:           i16, // Number of matching IDs (e.g. for wildcard pairs)
    column:          i16, // Column index (-1 if tag)
}

HashTypeIds :: proc(typeIds: []Id) -> u64 {
    h := u64(14695981039346656037)
    for id in typeIds {
        h ~= u64(id)
        h *= 1099511628211
    }
    return h
}

BloomHash :: #force_inline proc(id: Id) -> u64 {
    x := u64(id)
    x = (x ~ (x >> 30)) * 0xbf58476d1ce4e5b9
    x = (x ~ (x >> 27)) * 0x94d049bb133111eb
    x = x ~ (x >> 31)
    b1 := u64(1) << (x & 63)
    b2 := u64(1) << ((x >> 6) & 63)
    return b1 | b2
}

TableHasBloom :: #force_inline proc(table: ^Table, bloom: u64) -> bool {
    return (table.bloomFilter & bloom) == bloom
}

TableFindTypeIndex :: #force_inline proc(table: ^Table, id: Id) -> int {
    if u64(id) < HiComponentId {
        m := table.componentMap[u64(id)]
        if m == 0 {
            return -1
        }
        if m < 0 {
            return int(-m - 1)
        }
        return int(table.colToType[m - 1])
    }

    // Binary search sorted typeIds
    lo := 0
    hi := len(table.typeIds) - 1
    for lo <= hi {
        mid := (lo + hi) >> 1
        midId := table.typeIds[mid]
        if midId == id {
            return mid
        } else if midId < id {
            lo = mid + 1
        } else {
            hi = mid - 1
        }
    }
    return -1
}

TableFindColumnIndex :: #force_inline proc(table: ^Table, id: Id) -> int {
    if u64(id) < HiComponentId {
        m := table.componentMap[u64(id)]
        if m <= 0 {
            return -1
        }
        return int(m - 1)
    }
    typeIdx := TableFindTypeIndex(table, id)
    if typeIdx < 0 {
        return -1
    }
    return int(table.typeToCol[typeIdx])
}

TableGetColumnPtr :: #force_inline proc(table: ^Table, colIdx: int, row: int) -> rawptr {
    col := &table.columns[colIdx]
    if col.data == nil || col.size == 0 {
        return nil
    }
    return rawptr(uintptr(col.data) + uintptr(row * col.size))
}

TableGetComponentPtr :: #force_inline proc(table: ^Table, id: Id, row: int) -> rawptr {
    colIdx := TableFindColumnIndex(table, id)
    if colIdx < 0 {
        return nil
    }
    return TableGetColumnPtr(table, colIdx, row)
}

TableGrow :: proc(table: ^Table, minCapacity: int) {
    if minCapacity <= table.capacity {
        return
    }
    newCap := max(table.capacity * 2, 8)
    for newCap < minCapacity {
        newCap *= 2
    }

    // Reallocate entities array
    newEntities, err := mem.alloc(newCap * size_of(EntityId), align_of(EntityId), table.allocator)
    assert(err == nil)
    if table.entities != nil {
        if table.count > 0 {
            mem.copy(newEntities, table.entities, table.count * size_of(EntityId))
        }
        mem.free(table.entities, table.allocator)
    }
    table.entities = cast([^]EntityId)newEntities

    // Reallocate each data column
    for &col in table.columns {
        if col.size == 0 {
            continue
        }
        newData, colErr := mem.alloc(newCap * col.size, max(col.align, 1), table.allocator)
        assert(colErr == nil)
        if col.data != nil {
            if table.count > 0 {
                if col.typeInfo != nil && col.typeInfo.hooks.move != nil {
                    col.typeInfo.hooks.move(newData, col.data, table.count, col.typeInfo)
                } else {
                    mem.copy(newData, col.data, table.count * col.size)
                }
            }
            mem.free(col.data, table.allocator)
        }
        col.data = newData
    }

    table.capacity = newCap
}

TableAppend :: proc(table: ^Table, entity: EntityId, construct := true) -> int {
    row := table.count
    if row >= table.capacity {
        TableGrow(table, row + 1)
    }
    table.entities[row] = entity
    table.count += 1

    for &col in table.columns {
        if col.size == 0 {
            continue
        }
        ptr := rawptr(uintptr(col.data) + uintptr(row * col.size))
        if construct {
            if col.typeInfo != nil && col.typeInfo.hooks.ctor != nil {
                col.typeInfo.hooks.ctor(ptr, 1, col.typeInfo)
            } else {
                mem.zero(ptr, col.size)
            }
        }
    }

    // Initialize toggle bits to enabled (true) for new row
    if .HasToggle in table.flags {
        for _, &bs in table.toggleSets {
            ToggleBitsetSet(&bs, row, true)
        }
    }

    TableMarkDirty(table, -1)
    return row
}

// Swap-remove an entity at `row` from `table`. Returns the entity that was moved into `row` (or NullEntity).
TableDeleteRow :: proc(table: ^Table, row: int, destruct := true) -> EntityId {
    assert(row >= 0 && row < table.count)
    lastRow := table.count - 1
    movedEntity := NullEntity

    for &col in table.columns {
        if col.size == 0 {
            continue
        }
        dstPtr := rawptr(uintptr(col.data) + uintptr(row * col.size))
        if destruct && col.typeInfo != nil && col.typeInfo.hooks.dtor != nil {
            col.typeInfo.hooks.dtor(dstPtr, 1, col.typeInfo)
        }
        if row != lastRow {
            srcPtr := rawptr(uintptr(col.data) + uintptr(lastRow * col.size))
            if col.typeInfo != nil && col.typeInfo.hooks.move != nil {
                col.typeInfo.hooks.move(dstPtr, srcPtr, 1, col.typeInfo)
            } else {
                mem.copy(dstPtr, srcPtr, col.size)
            }
        }
    }

    if .HasToggle in table.flags {
        for _, &bs in table.toggleSets {
            if row != lastRow {
                lastVal := ToggleBitsetGet(&bs, lastRow)
                ToggleBitsetSet(&bs, row, lastVal)
            }
            bs.count = lastRow
        }
    }

    if row != lastRow {
        movedEntity = table.entities[lastRow]
        table.entities[row] = movedEntity
    }

    table.count = lastRow
    TableMarkDirty(table, -1)
    return movedEntity
}

// Move an entity from `srcTable` at `srcRow` to `dstTable`, copying shared columns and constructing added ones.
// Returns (dstRow, entityMovedIntoSrcRow).
TableMoveEntity :: proc(
    srcTable: ^Table,
    srcRow: int,
    dstTable: ^Table,
    entity: EntityId,
) -> (dstRow: int, swappedEntity: EntityId) {
    dstRow = TableAppend(dstTable, entity, construct = false)

    srcIdx := 0
    dstIdx := 0
    srcLen := len(srcTable.typeIds)
    dstLen := len(dstTable.typeIds)

    for srcIdx < srcLen && dstIdx < dstLen {
        sId := srcTable.typeIds[srcIdx]
        dId := dstTable.typeIds[dstIdx]

        if sId == dId {
            dstColIdx := int(dstTable.typeToCol[dstIdx])
            if dstColIdx >= 0 {
                srcColIdx := int(srcTable.typeToCol[srcIdx])
                col := &dstTable.columns[dstColIdx]
                dstPtr := rawptr(uintptr(col.data) + uintptr(dstRow * col.size))
                srcPtr := rawptr(uintptr(srcTable.columns[srcColIdx].data) + uintptr(srcRow * col.size))
                if col.typeInfo != nil && col.typeInfo.hooks.move != nil {
                    col.typeInfo.hooks.move(dstPtr, srcPtr, 1, col.typeInfo)
                } else {
                    mem.copy(dstPtr, srcPtr, col.size)
                }
            }
            srcIdx += 1
            dstIdx += 1
        } else if sId < dId {
            // Removed from src
            srcColIdx := int(srcTable.typeToCol[srcIdx])
            if srcColIdx >= 0 {
                col := &srcTable.columns[srcColIdx]
                srcPtr := rawptr(uintptr(col.data) + uintptr(srcRow * col.size))
                if col.typeInfo != nil && col.typeInfo.hooks.dtor != nil {
                    col.typeInfo.hooks.dtor(srcPtr, 1, col.typeInfo)
                }
            }
            srcIdx += 1
        } else {
            // Added in dst
            dstColIdx := int(dstTable.typeToCol[dstIdx])
            if dstColIdx >= 0 {
                col := &dstTable.columns[dstColIdx]
                dstPtr := rawptr(uintptr(col.data) + uintptr(dstRow * col.size))
                if col.typeInfo != nil && col.typeInfo.hooks.ctor != nil {
                    col.typeInfo.hooks.ctor(dstPtr, 1, col.typeInfo)
                } else {
                    mem.zero(dstPtr, col.size)
                }
            }
            dstIdx += 1
        }
    }

    for srcIdx < srcLen {
        srcColIdx := int(srcTable.typeToCol[srcIdx])
        if srcColIdx >= 0 {
            col := &srcTable.columns[srcColIdx]
            srcPtr := rawptr(uintptr(col.data) + uintptr(srcRow * col.size))
            if col.typeInfo != nil && col.typeInfo.hooks.dtor != nil {
                col.typeInfo.hooks.dtor(srcPtr, 1, col.typeInfo)
            }
        }
        srcIdx += 1
    }

    for dstIdx < dstLen {
        dstColIdx := int(dstTable.typeToCol[dstIdx])
        if dstColIdx >= 0 {
            col := &dstTable.columns[dstColIdx]
            dstPtr := rawptr(uintptr(col.data) + uintptr(dstRow * col.size))
            if col.typeInfo != nil && col.typeInfo.hooks.ctor != nil {
                col.typeInfo.hooks.ctor(dstPtr, 1, col.typeInfo)
            } else {
                mem.zero(dstPtr, col.size)
            }
        }
        dstIdx += 1
    }

    // Remove from srcTable without calling dtor on moved columns (already moved/dtor'd above)
    swappedEntity = TableDeleteRow(srcTable, srcRow, destruct = false)
    return dstRow, swappedEntity
}

TableMarkDirty :: #force_inline proc(table: ^Table, colIdx: int) {
    if len(table.dirtyState) == 0 {
        return
    }
    if colIdx >= 0 && colIdx < len(table.columns) {
        table.dirtyState[colIdx] += 1
    }
    table.dirtyState[len(table.columns)] += 1
}

ToggleBitsetSet :: proc(bs: ^ToggleBitset, row: int, enabled: bool) {
    wordIdx := row >> 6
    bitIdx := u64(row & 63)
    for len(bs.bits) <= wordIdx {
        append(&bs.bits, ~u64(0)) // Default all bits to 1 (enabled)
    }
    if row >= bs.count {
        bs.count = row + 1
    }
    if enabled {
        bs.bits[wordIdx] |= (u64(1) << bitIdx)
    } else {
        bs.bits[wordIdx] &= ~(u64(1) << bitIdx)
    }
}

ToggleBitsetGet :: #force_inline proc(bs: ^ToggleBitset, row: int) -> bool {
    wordIdx := row >> 6
    if wordIdx >= len(bs.bits) {
        return true
    }
    return (bs.bits[wordIdx] & (u64(1) << u64(row & 63))) != 0
}

DestroyTable :: proc(table: ^Table) {
    if table.count > 0 {
        for &col in table.columns {
            if col.size > 0 && col.data != nil && col.typeInfo != nil && col.typeInfo.hooks.dtor != nil {
                col.typeInfo.hooks.dtor(col.data, table.count, col.typeInfo)
            }
        }
    }
    for &col in table.columns {
        if col.data != nil {
            mem.free(col.data, table.allocator)
        }
    }
    if table.entities != nil {
        mem.free(table.entities, table.allocator)
    }
    for _, &bs in table.toggleSets {
        delete(bs.bits)
    }
    delete(table.toggleSets)
    delete(table.edges.addEdges)
    delete(table.edges.removeEdges)
    delete(table.typeIds, table.allocator)
    delete(table.columns, table.allocator)
    delete(table.typeToCol, table.allocator)
    delete(table.colToType, table.allocator)
    delete(table.dirtyState, table.allocator)
    delete(table.records, table.allocator)
    free(table, table.allocator)
}
