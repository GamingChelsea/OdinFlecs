package Flecs

import "core:mem"
import "core:slice"

GroupByProc    :: #type proc(world: ^World, table: ^Table, id: Id, ctx: rawptr) -> u64
OrderByCmpProc :: #type proc(e1: EntityId, p1: rawptr, e2: EntityId, p2: rawptr) -> int

QueryCacheMatch :: struct {
    table:        ^Table,
    groupId:      u64,
    ptrs:         [MaxQueryTerms]rawptr,
    sizes:        [MaxQueryTerms]int,
    sources:      [MaxQueryTerms]EntityId,
    setFields:    u32,
    upFields:     u32,
    monitor:      []i32, // Snapshot of table.dirtyState for change detection
}

QueryCache :: struct {
    query:          ^Query,
    matches:        [dynamic]QueryCacheMatch,
    lastTableCount: int,
    detectChanges:  bool,
    groupBy:        EntityId,
    groupByProc:    GroupByProc,
    groupByCtx:     rawptr,
    orderBy:        EntityId,
    orderByCmp:     OrderByCmpProc,
    cascadeTermIdx: int,
    allocator:      mem.Allocator,
}

CreateQueryCache :: proc(q: ^Query, desc: QueryDesc) -> ^QueryCache {
    c := new(QueryCache, q.allocator)
    c.query = q
    c.allocator = q.allocator
    c.matches = make([dynamic]QueryCacheMatch, q.allocator)
    c.detectChanges = desc.detectChanges
    c.groupBy = desc.groupBy
    c.groupByProc = desc.groupByProc
    c.groupByCtx = desc.groupByCtx
    c.orderBy = desc.orderBy
    c.orderByCmp = desc.orderByCmp
    c.cascadeTermIdx = -1

    for &t, i in q.terms {
        if .Cascade in t.src.flags {
            c.cascadeTermIdx = i
            break
        }
    }

    QueryCacheSync(c)
    return c
}

DestroyQueryCache :: proc(c: ^QueryCache) {
    if c == nil {
        return
    }
    for &m in c.matches {
        delete(m.monitor, c.allocator)
    }
    delete(c.matches)
    free(c, c.allocator)
}

QueryCacheSync :: proc(c: ^QueryCache) {
    world := c.query.world
    if c.lastTableCount == len(world.tables) {
        return
    }

    added := false
    tmpIt := Iter{world = world, query = c.query}
    for i := c.lastTableCount; i < len(world.tables); i += 1 {
        table := world.tables[i]
        if MatchTableAndPopulateIter(c.query, table, &tmpIt) {
            gid := u64(0)
            if c.groupByProc != nil {
                gid = c.groupByProc(world, table, c.groupBy, c.groupByCtx)
            } else if c.groupBy != NullEntity {
                gid = u64(DefaultGroupByRelation(world, table, c.groupBy))
            } else if c.cascadeTermIdx >= 0 {
                // Depth-based grouping for Cascade queries!
                if table.count > 0 {
                    travRel := c.query.terms[c.cascadeTermIdx].src.trav
                    if travRel == NullEntity { travRel = IdChildOf }
                    gid = u64(HierarchyDepth(world, table.entities[0], travRel))
                }
            }

            monitor: []i32 = nil
            if c.detectChanges && len(table.dirtyState) > 0 {
                monitor = make([]i32, len(table.dirtyState), c.allocator)
                // Initialize to -1 so first QueryChanged returns true
                for &v in monitor {
                    v = -1
                }
            }

            append(&c.matches, QueryCacheMatch{
                table     = table,
                groupId   = gid,
                ptrs      = tmpIt.ptrs,
                sizes     = tmpIt.sizes,
                sources   = tmpIt.sources,
                setFields = tmpIt.setFields,
                upFields  = tmpIt.upFields,
                monitor   = monitor,
            })
            added = true
        }
    }
    c.lastTableCount = len(world.tables)

    if added && (c.groupBy != NullEntity || c.groupByProc != nil || c.cascadeTermIdx >= 0) {
        slice.sort_by(c.matches[:], proc(a, b: QueryCacheMatch) -> bool {
            return a.groupId < b.groupId
        })
    }
}

@(private)
DefaultGroupByRelation :: proc(world: ^World, table: ^Table, rel: EntityId) -> EntityId {
    for tid in table.typeIds {
        if IsPair(tid) && PairFirstRaw(tid) == rel {
            return GetAlive(world, PairSecondRaw(tid))
        }
    }
    return NullEntity
}

QueryCacheNext :: proc(it: ^Iter) -> bool {
    c := it.query.cache
    for it.tableCursor < len(c.matches) {
        m := &c.matches[it.tableCursor]
        it.tableCursor += 1
        table := m.table
        if table.count == 0 {
            if c.detectChanges && len(m.monitor) == len(table.dirtyState) {
                copy(m.monitor, table.dirtyState)
            }
            continue
        }

        // Refresh column pointers in case table grew and reallocated
        for &t, fIdx in it.query.terms {
            if fIdx >= MaxQueryTerms { break }
            if IsSelf(it, fIdx) || (m.upFields & (u32(1) << u32(fIdx))) == 0 {
                colIdx := TableFindColumnIndex(table, t.id)
                if colIdx >= 0 {
                    m.ptrs[fIdx] = table.columns[colIdx].data
                }
            }
        }

        // Sort table in-place if orderByCmp is set
        if c.orderByCmp != nil && table.count > 1 {
            SortTableByComponent(table, c.orderBy, c.orderByCmp)
        }

        // Update change-detection monitor snapshot
        if c.detectChanges && len(m.monitor) == len(table.dirtyState) {
            copy(m.monitor, table.dirtyState)
        }

        it.table = table
        it.count = table.count
        it.offset = 0
        it.entities = table.entities[:table.count]
        it.ptrs = m.ptrs
        it.sizes = m.sizes
        it.sources = m.sources
        it.setFields = m.setFields
        it.upFields = m.upFields
        it.groupId = m.groupId
        return true
    }
    return false
}

QueryChanged :: proc(q: ^Query) -> bool {
    if q.cache == nil {
        return true
    }
    c := q.cache
    QueryCacheSync(c)
    for &m in c.matches {
        t := m.table
        if len(m.monitor) != len(t.dirtyState) {
            return true
        }
        for v, i in t.dirtyState {
            if m.monitor[i] != v {
                return true
            }
        }
    }
    return false
}

@(private)
SortTableByComponent :: proc(table: ^Table, compId: Id, cmp: OrderByCmpProc) {
    colIdx := TableFindColumnIndex(table, compId)
    if colIdx < 0 {
        return
    }
    col := &table.columns[colIdx]
    n := table.count
    // Insertion/selection sort for table rows (swaps entity + all columns)
    for i := 1; i < n; i += 1 {
        j := i
        for j > 0 {
            e1 := table.entities[j - 1]
            e2 := table.entities[j]
            p1 := TableGetColumnPtr(table, colIdx, j - 1)
            p2 := TableGetColumnPtr(table, colIdx, j)
            if cmp(e1, p1, e2, p2) <= 0 {
                break
            }
            SwapTableRows(table, j - 1, j)
            j -= 1
        }
    }
}

@(private)
SwapTableRows :: proc(table: ^Table, r1, r2: int) {
    e1 := table.entities[r1]
    e2 := table.entities[r2]
    table.entities[r1] = e2
    table.entities[r2] = e1

    for &c in table.columns {
        if c.size == 0 || c.data == nil { continue }
        p1 := rawptr(uintptr(c.data) + uintptr(r1 * c.size))
        p2 := rawptr(uintptr(c.data) + uintptr(r2 * c.size))
        tmp := make([]byte, c.size, context.temp_allocator)
        mem.copy(raw_data(tmp), p1, c.size)
        mem.copy(p1, p2, c.size)
        mem.copy(p2, raw_data(tmp), c.size)
    }
}
