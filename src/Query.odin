package Flecs

import "core:mem"
import "core:strings"
import "core:slice"

// ============================================================================
// Terms, Iterators, Query DSL, and Query Execution
// ============================================================================

TermRef :: struct {
    id:    EntityId,
    name:  string,
    flags: TermRefFlags,
    trav:  EntityId,
}

Term :: struct {
    id:         Id,
    first:      TermRef,
    second:     TermRef,
    src:        TermRef,
    oper:       OperKind,
    inout:      InOutKind,
    fieldIndex: i8,
}

QueryDesc :: struct {
    terms:         []Term,
    expr:          string,
    cacheKind:     CacheKind,
    detectChanges: bool,
    groupBy:       EntityId,
    groupByProc:   GroupByProc,
    groupByCtx:    rawptr,
    orderBy:       EntityId,
    orderByCmp:    OrderByCmpProc,
}

Query :: struct {
    world:         ^World,
    terms:         []Term,
    fieldCount:    int,
    bloomFilter:   u64,
    cacheKind:     CacheKind,
    cache:         ^QueryCache,
    matchDisabled: bool,
    matchPrefab:   bool,
    hasToggle:     bool,
    hasSparse:     bool,
    driverTermIdx: int,
    allocator:     mem.Allocator,
}

Iter :: struct {
    world:      ^World,
    query:      ^Query,
    table:      ^Table,
    count:      int,
    offset:     int,
    entities:   []EntityId,
    ptrs:       [MaxQueryTerms]rawptr,
    sizes:      [MaxQueryTerms]int,
    sources:    [MaxQueryTerms]EntityId,
    setFields:  u32,
    upFields:   u32,
    fieldCount: int,
    deltaTime:  f32,
    event:      EntityId,
    eventId:    Id,
    param:      rawptr,
    groupId:    u64,
    // Internal iteration state
    tableCursor: int,
    groupCursor: int,
    sparseMode:  bool,
    sparseList:  []EntityId,
    sparseIdx:   int,
}

// ============================================================================
// Iterator Field Accessors (Type-safe, zero-overhead slices)
// ============================================================================

Field :: #force_inline proc(it: ^Iter, $T: typeid, index: int) -> []T {
    ptr := it.ptrs[index]
    if ptr == nil {
        return nil
    }
    if IsSelf(it, index) {
        return (cast([^]T)ptr)[:it.count]
    }
    return (cast([^]T)ptr)[:1]
}

FieldAt :: #force_inline proc(it: ^Iter, $T: typeid, fieldIdx: int, row: int) -> ^T {
    ptr := it.ptrs[fieldIdx]
    if ptr == nil {
        return nil
    }
    if IsSelf(it, fieldIdx) {
        return &(cast([^]T)ptr)[row]
    }
    return cast(^T)ptr
}

IsSet :: #force_inline proc(it: ^Iter, index: int) -> bool {
    return (it.setFields & (u32(1) << u32(index))) != 0
}

IsSelf :: #force_inline proc(it: ^Iter, index: int) -> bool {
    return (it.upFields & (u32(1) << u32(index))) == 0
}

// ============================================================================
// Term Constructors & Query Creation
// ============================================================================

MakeTerm :: proc(id: Id, oper: OperKind = .And, inout: InOutKind = .InOut) -> Term {
    return Term{
        id    = id,
        oper  = oper,
        inout = inout,
        src   = TermRef{id = IdThis, flags = {.Self}},
    }
}

MakePairTerm :: proc(first, second: EntityId, oper: OperKind = .And, inout: InOutKind = .InOut) -> Term {
    return Term{
        id     = MakePair(first, second),
        first  = TermRef{id = first, flags = {.IsEntity}},
        second = TermRef{id = second, flags = {.IsEntity}},
        oper   = oper,
        inout  = inout,
        src    = TermRef{id = IdThis, flags = {.Self}},
    }
}

ResolveTermIds :: proc(world: ^World, t: ^Term) {
    if t.id == NullEntity {
        if t.first.id == NullEntity && t.first.name != "" {
            t.first.id = Lookup(world, t.first.name)
        }
        if t.second.id == NullEntity && t.second.name != "" {
            t.second.id = Lookup(world, t.second.name)
        }
        if t.first.id != NullEntity && t.second.id != NullEntity {
            t.id = MakePair(t.first.id, t.second.id)
        } else if t.first.id != NullEntity {
            t.id = t.first.id
        }
    } else if IsPair(t.id) {
        t.first.id = PairFirstRaw(t.id)
        t.second.id = PairSecondRaw(t.id)
    } else {
        t.first.id = t.id
    }

    if t.src.flags == {} {
        t.src.id = IdThis
        t.src.flags = {.Self}
    }
    if t.src.id == NullEntity && t.src.name != "" {
        t.src.id = Lookup(world, t.src.name)
    }
}

CreateQuery :: proc(world: ^World, desc: QueryDesc) -> ^Query {
    q := new(Query, world.allocator)
    q.world = world
    q.allocator = world.allocator
    q.cacheKind = desc.cacheKind
    q.driverTermIdx = -1

    if len(desc.terms) > 0 {
        q.terms = slice.clone(desc.terms, world.allocator)
    } else if desc.expr != "" {
        q.terms = ParseQueryExpr(world, desc.expr, world.allocator)
    }

    for &t, i in q.terms {
        ResolveTermIds(world, &t)
        t.fieldIndex = i8(i)
        if t.id == IdDisabled {
            q.matchDisabled = true
        }
        if t.id == IdPrefab {
            q.matchPrefab = true
        }
        if t.oper == .And && .Self in t.src.flags && !(.Up in t.src.flags) && !(.Cascade in t.src.flags) {
            cr := ComponentIndexGet(&world.componentIndex, t.id)
            if cr != nil && (.Sparse in cr.flags || .DontFragment in cr.flags) {
                q.hasSparse = true
            } else {
                if !IsWildcard(t.id) {
                    q.bloomFilter |= BloomHash(t.id)
                }
                if q.driverTermIdx < 0 {
                    q.driverTermIdx = i
                }
            }
            if cr != nil && .CanToggle in cr.flags {
                q.hasToggle = true
            }
        }
    }
    q.fieldCount = len(q.terms)

    // Pick driver term with fewest tables for fastest uncached iteration
    if q.driverTermIdx >= 0 {
        bestCount := max(int)
        for &t, i in q.terms {
            if t.oper == .And && .Self in t.src.flags && !(.Up in t.src.flags) && !(.Cascade in t.src.flags) {
                cr := ComponentIndexGet(&world.componentIndex, t.id)
                if cr == nil {
                    bestCount = 0
                    q.driverTermIdx = i
                    break
                }
                if !(.Sparse in cr.flags || .DontFragment in cr.flags) {
                    if len(cr.tables) < bestCount {
                        bestCount = len(cr.tables)
                        q.driverTermIdx = i
                    }
                }
            }
        }
    }

    if desc.cacheKind == .All || desc.cacheKind == .Auto || desc.detectChanges || desc.groupBy != NullEntity || desc.orderBy != NullEntity || desc.groupByProc != nil || desc.orderByCmp != nil {
        q.cache = CreateQueryCache(q, desc)
    }

    return q
}

// Convenience helper: CreateQuery from Odin types directly: CreateQueryTypes(world, Position, Velocity)
CreateQueryTypes :: proc(world: ^World, types: ..typeid) -> ^Query {
    terms := make([]Term, len(types), context.temp_allocator)
    for ty, i in types {
        id := world.typeIds[ty] or_else NullEntity
        if id == NullEntity {
            // Register lazily? Better to have RegisterComponent called or look up
            terms[i] = MakeTerm(NullEntity)
        } else {
            terms[i] = MakeTerm(id)
        }
    }
    return CreateQuery(world, QueryDesc{terms = terms})
}

DestroyQuery :: proc(q: ^Query) {
    if q == nil {
        return
    }
    if q.cache != nil {
        DestroyQueryCache(q.cache)
    }
    delete(q.terms, q.allocator)
    free(q, q.allocator)
}

// ============================================================================
// Query DSL Parser
// ============================================================================

ParseQueryExpr :: proc(world: ^World, expr: string, allocator := context.allocator) -> []Term {
    trimmed := strings.trim_space(expr)
    if trimmed == "" {
        return nil
    }

    parts := strings.split(trimmed, ",", context.temp_allocator)
    terms := make([dynamic]Term, 0, len(parts), allocator)

    for rawPart in parts {
        p := strings.trim_space(rawPart)
        if p == "" { continue }

        t := Term{
            oper  = .And,
            inout = .InOut,
            src   = TermRef{id = IdThis, flags = {.Self}},
        }

        // Parse [in] / [out] / [inout] / [none] / [filter]
        if strings.has_prefix(p, "[") {
            endBracket := strings.index_byte(p, ']')
            if endBracket > 0 {
                mod := strings.trim_space(p[1:endBracket])
                switch mod {
                case "in":     t.inout = .In
                case "out":    t.inout = .Out
                case "inout":  t.inout = .InOut
                case "none":   t.inout = .None
                case "filter": t.inout = .Filter
                }
                p = strings.trim_space(p[endBracket + 1:])
            }
        }

        // Parse operator prefix ! (Not), ? (Optional)
        if strings.has_prefix(p, "!") {
            t.oper = .Not
            p = strings.trim_space(p[1:])
        } else if strings.has_prefix(p, "?") {
            t.oper = .Optional
            p = strings.trim_space(p[1:])
        }

        // Parse pair (First, Second) or Name
        if strings.has_prefix(p, "(") && strings.has_suffix(p, ")") {
            inner := p[1 : len(p) - 1]
            commaIdx := strings.index_byte(inner, ',')
            if commaIdx >= 0 {
                fStr := strings.trim_space(inner[:commaIdx])
                sStr := strings.trim_space(inner[commaIdx + 1:])
                t.first.name = fStr
                t.second.name = sStr
                t.first.id = ResolveNameOrWildcard(world, fStr)
                t.second.id = ResolveNameOrWildcard(world, sStr)
                t.id = MakePair(t.first.id, t.second.id)
            }
        } else {
            t.first.name = p
            t.id = ResolveNameOrWildcard(world, p)
        }

        append(&terms, t)
    }

    return terms[:]
}

@(private)
ResolveNameOrWildcard :: proc(world: ^World, name: string) -> EntityId {
    if name == "*" { return IdWildcard }
    if name == "_" { return IdAny }
    return Lookup(world, name)
}

// ============================================================================
// Query Iteration
// ============================================================================

QueryIter :: proc(q: ^Query) -> Iter {
    it := Iter{
        world       = q.world,
        query       = q,
        fieldCount  = q.fieldCount,
        tableCursor = 0,
        groupCursor = 0,
        deltaTime   = q.world.deltaTime,
    }
    if q.cache != nil {
        QueryCacheSync(q.cache)
    }
    return it
}

QueryNext :: proc(it: ^Iter) -> bool {
    q := it.query
    if q.cache != nil {
        return QueryCacheNext(it)
    }

    // Uncached iteration
    if q.driverTermIdx >= 0 {
        driverId := q.terms[q.driverTermIdx].id
        cr := ComponentIndexGet(&q.world.componentIndex, driverId)
        if cr == nil {
            return false
        }
        for it.tableCursor < len(cr.tables) {
            tr := cr.tables[it.tableCursor]
            it.tableCursor += 1
            table := tr.table
            if table.count == 0 {
                continue
            }
            if MatchTableAndPopulateIter(q, table, it) {
                return true
            }
        }
        return false
    }

    // Fallback: iterate all world tables (e.g., Not-only or Sparse-only query)
    for it.tableCursor < len(q.world.tables) {
        table := q.world.tables[it.tableCursor]
        it.tableCursor += 1
        if table.count == 0 {
            continue
        }
        if MatchTableAndPopulateIter(q, table, it) {
            return true
        }
    }
    return false
}

@(private)
MatchTableAndPopulateIter :: proc(q: ^Query, table: ^Table, it: ^Iter) -> bool {
    if !q.matchDisabled && .IsDisabled in table.flags {
        return false
    }
    if !q.matchPrefab && .IsPrefab in table.flags {
        return false
    }
    if !TableHasBloom(table, q.bloomFilter) {
        return false
    }

    it.table = table
    it.count = table.count
    it.offset = 0
    it.entities = table.entities[:table.count]
    it.setFields = 0
    it.upFields = 0

    for &t, fIdx in q.terms {
        if fIdx >= MaxQueryTerms { break }
        it.ptrs[fIdx] = nil
        it.sizes[fIdx] = 0
        it.sources[fIdx] = NullEntity

        // Singleton or fixed source
        if !(.Self in t.src.flags) && !(.Up in t.src.flags) && !(.Cascade in t.src.flags) && t.src.id != NullEntity && t.src.id != IdThis {
            ptr := GetIdRaw(q.world, t.src.id, t.id)
            has := HasId(q.world, t.src.id, t.id)
            if t.oper == .And && !has { return false }
            if t.oper == .Not && has { return false }
            if has {
                it.setFields |= (u32(1) << u32(fIdx))
                it.upFields |= (u32(1) << u32(fIdx))
                it.sources[fIdx] = t.src.id
                it.ptrs[fIdx] = ptr
            }
            continue
        }

        // Up / Cascade traversal (e.g. parent's Transform)
        if .Up in t.src.flags || .Cascade in t.src.flags {
            travRel := t.src.trav != NullEntity ? t.src.trav : IdChildOf
            foundPtr, foundSrc := FindUpComponent(q.world, table, t.id, travRel, .Self in t.src.flags)
            if t.oper == .And && foundSrc == NullEntity {
                return false
            }
            if t.oper == .Not && foundSrc != NullEntity {
                return false
            }
            if foundSrc != NullEntity {
                it.setFields |= (u32(1) << u32(fIdx))
                it.sources[fIdx] = foundSrc
                it.ptrs[fIdx] = foundPtr
                if foundSrc != IdThis {
                    it.upFields |= (u32(1) << u32(fIdx))
                } else {
                    colIdx := TableFindColumnIndex(table, t.id)
                    if colIdx >= 0 {
                        it.ptrs[fIdx] = table.columns[colIdx].data
                        it.sizes[fIdx] = table.columns[colIdx].size
                    }
                }
            }
            continue
        }

        // Normal $this term
        colIdx := -1
        has := false
        if IsWildcard(t.id) {
            f := PairFirstRaw(t.id)
            s := PairSecondRaw(t.id)
            for tid, tidx in table.typeIds {
                if !IsPair(tid) { continue }
                tf := PairFirstRaw(tid)
                ts := PairSecondRaw(tid)
                if (f == IdWildcard || f == IdAny || f == tf) && (s == IdWildcard || s == IdAny || s == ts) {
                    has = true
                    colIdx = int(table.typeToCol[tidx])
                    break
                }
            }
        } else {
            typeIdx := TableFindTypeIndex(table, t.id)
            if typeIdx >= 0 {
                has = true
                colIdx = int(table.typeToCol[typeIdx])
            } else if .HasIsA in table.flags {
                // Check IsA inheritance!
                inhPtr := GetInheritedRaw(q.world, table, t.id)
                if inhPtr != nil || HasInheritedId(q.world, table, t.id) {
                    has = true
                    it.ptrs[fIdx] = inhPtr
                    it.upFields |= (u32(1) << u32(fIdx))
                }
            }
        }

        if t.oper == .And && !has {
            return false
        }
        if t.oper == .Not && has {
            return false
        }
        if has {
            it.setFields |= (u32(1) << u32(fIdx))
            if colIdx >= 0 {
                it.ptrs[fIdx] = table.columns[colIdx].data
                it.sizes[fIdx] = table.columns[colIdx].size
            }
        }
    }

    return true
}

@(private)
FindUpComponent :: proc(world: ^World, table: ^Table, id: Id, travRel: EntityId, includeSelf: bool) -> (ptr: rawptr, src: EntityId) {
    if includeSelf {
        typeIdx := TableFindTypeIndex(table, id)
        if typeIdx >= 0 {
            colIdx := int(table.typeToCol[typeIdx])
            if colIdx >= 0 {
                return table.columns[colIdx].data, IdThis
            }
            return nil, IdThis
        }
    }

    // Find (travRel, Parent) on table
    cur := NullEntity
    for tid in table.typeIds {
        if IsPair(tid) && PairFirstRaw(tid) == travRel {
            cur = GetAlive(world, PairSecondRaw(tid))
            break
        }
    }

    visited := 0
    for cur != NullEntity && visited < 512 {
        if HasId(world, cur, id) {
            return GetIdRaw(world, cur, id), cur
        }
        cur = Target(world, cur, travRel)
        visited += 1
    }
    return nil, NullEntity
}

QueryCount :: proc(q: ^Query) -> int {
    total := 0
    it := QueryIter(q)
    for QueryNext(&it) {
        total += it.count
    }
    return total
}

QueryFirst :: proc(q: ^Query) -> EntityId {
    it := QueryIter(q)
    if QueryNext(&it) && it.count > 0 {
        return it.entities[0]
    }
    return NullEntity
}

// High-level Each helper for iterating matching tables
QueryEach :: proc(q: ^Query, callback: proc(it: ^Iter)) {
    it := QueryIter(q)
    for QueryNext(&it) {
        callback(&it)
    }
}
