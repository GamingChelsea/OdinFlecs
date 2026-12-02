package Flecs

import "core:slice"

TableEdge :: struct {
    to:   ^Table,
    id:   Id,
}

TableGraphNode :: struct {
    addEdges:    map[Id]TableEdge,
    removeEdges: map[Id]TableEdge,
}

// Resolves or creates the destination table when adding `id` to `table` in O(1) via cached edges.
TableTraverseAdd :: proc(world: ^World, table: ^Table, id: Id) -> ^Table {
    if edge, ok := table.edges.addEdges[id]; ok {
        return edge.to
    }

    // Check if id is already present
    if TableFindTypeIndex(table, id) >= 0 {
        table.edges.addEdges[id] = TableEdge{to = table, id = id}
        return table
    }

    // Build sorted typeIds with `id` inserted
    newLen := len(table.typeIds) + 1
    newIds := make([]Id, newLen, context.temp_allocator)
    inserted := false
    j := 0
    for existing in table.typeIds {
        if !inserted && id < existing {
            newIds[j] = id
            j += 1
            inserted = true
        }
        newIds[j] = existing
        j += 1
    }
    if !inserted {
        newIds[j] = id
    }

    dstTable := WorldFindOrCreateTable(world, newIds)
    table.edges.addEdges[id] = TableEdge{to = dstTable, id = id}
    if _, hasRev := dstTable.edges.removeEdges[id]; !hasRev {
        dstTable.edges.removeEdges[id] = TableEdge{to = table, id = id}
    }
    return dstTable
}

// Resolves or creates the destination table when removing `id` from `table` in O(1) via cached edges.
TableTraverseRemove :: proc(world: ^World, table: ^Table, id: Id) -> ^Table {
    if edge, ok := table.edges.removeEdges[id]; ok {
        return edge.to
    }

    idx := TableFindTypeIndex(table, id)
    if idx < 0 {
        table.edges.removeEdges[id] = TableEdge{to = table, id = id}
        return table
    }

    newLen := len(table.typeIds) - 1
    newIds := make([]Id, newLen, context.temp_allocator)
    j := 0
    for existing, i in table.typeIds {
        if i == idx {
            continue
        }
        newIds[j] = existing
        j += 1
    }

    dstTable := WorldFindOrCreateTable(world, newIds)
    table.edges.removeEdges[id] = TableEdge{to = dstTable, id = id}
    if _, hasFwd := dstTable.edges.addEdges[id]; !hasFwd {
        dstTable.edges.addEdges[id] = TableEdge{to = table, id = id}
    }
    return dstTable
}

// Finds or creates a table matching a sorted slice of IDs.
TableTraverseBatch :: proc(world: ^World, table: ^Table, addIds: []Id, removeIds: []Id) -> ^Table {
    if len(addIds) == 0 && len(removeIds) == 0 {
        return table
    }
    if len(addIds) == 1 && len(removeIds) == 0 {
        return TableTraverseAdd(world, table, addIds[0])
    }
    if len(addIds) == 0 && len(removeIds) == 1 {
        return TableTraverseRemove(world, table, removeIds[0])
    }

    buf := make([dynamic]Id, 0, len(table.typeIds) + len(addIds), context.temp_allocator)
    for id in table.typeIds {
        if !slice.contains(removeIds, id) {
            append(&buf, id)
        }
    }
    for id in addIds {
        if !slice.contains(buf[:], id) {
            append(&buf, id)
        }
    }
    slice.sort(buf[:])
    return WorldFindOrCreateTable(world, buf[:])
}
