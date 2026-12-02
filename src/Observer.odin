package Flecs

// ============================================================================
// Observers, Events, and Monitors
// ============================================================================

ObserverCallback :: #type proc(it: ^Iter)

ObserverDesc :: struct {
    name:          string,
    events:        []EntityId,
    terms:         []Term,
    expr:          string,
    callback:      ObserverCallback,
    yieldExisting: bool,
    isMonitor:     bool,
    userData:      rawptr,
}

Observer :: struct {
    entity:      EntityId,
    events:      []EntityId,
    terms:       []Term,
    callback:    ObserverCallback,
    isMonitor:   bool,
    userData:    rawptr,
    lastEventId: u64,
    disabled:    bool,
}

EventKey :: struct {
    event: EntityId,
    id:    Id,
}

Observable :: struct {
    observers:    map[EventKey][dynamic]^Observer,
    allObservers: [dynamic]^Observer,
    allocator:    ^World,
}

InitObservable :: proc(obs: ^Observable, allocator := context.allocator) {
    obs.observers = make(map[EventKey][dynamic]^Observer, 32, allocator)
    obs.allObservers = make([dynamic]^Observer, allocator)
}

DestroyObservable :: proc(obs: ^Observable) {
    for _, &list in obs.observers {
        delete(list)
    }
    delete(obs.observers)
    for o in obs.allObservers {
        delete(o.events)
        delete(o.terms)
        free(o)
    }
    delete(obs.allObservers)
}

CreateObserver :: proc(world: ^World, desc: ObserverDesc) -> ^Observer {
    o := new(Observer, world.allocator)
    o.entity = NewEntity(world, desc.name)
    AddId(world, o.entity, IdObserver)
    o.callback = desc.callback
    o.isMonitor = desc.isMonitor
    o.userData = desc.userData

    if desc.isMonitor {
        o.events = make([]EntityId, 2, world.allocator)
        o.events[0] = IdOnAdd
        o.events[1] = IdOnRemove
    } else if len(desc.events) > 0 {
        o.events = make([]EntityId, len(desc.events), world.allocator)
        copy(o.events, desc.events)
    }

    if len(desc.terms) > 0 {
        o.terms = make([]Term, len(desc.terms), world.allocator)
        copy(o.terms, desc.terms)
    } else if desc.expr != "" {
        parsed := ParseQueryExpr(world, desc.expr, world.allocator)
        o.terms = parsed
    }

    // Resolve term IDs
    for &t in o.terms {
        ResolveTermIds(world, &t)
    }

    append(&world.observable.allObservers, o)

    // Register observer on each term's (event, id)
    for ev in o.events {
        for &t in o.terms {
            actualEvent := ev
            if o.isMonitor && t.oper == .Not {
                // Invert event for Not terms in monitors
                if ev == IdOnAdd {
                    actualEvent = IdOnRemove
                } else if ev == IdOnRemove {
                    actualEvent = IdOnAdd
                }
            }
            RegisterObserverForKey(&world.observable, EventKey{actualEvent, t.id}, o, world.allocator)
        }
    }

    if desc.yieldExisting && o.callback != nil {
        YieldExistingObserver(world, o)
    }

    return o
}

@(private)
RegisterObserverForKey :: proc(obs: ^Observable, key: EventKey, o: ^Observer, allocator := context.allocator) {
    list, ok := &obs.observers[key]
    if !ok {
        obs.observers[key] = make([dynamic]^Observer, allocator)
        list = &obs.observers[key]
    }
    for existing in list {
        if existing == o {
            return
        }
    }
    append(list, o)
}

@(private)
YieldExistingObserver :: proc(world: ^World, o: ^Observer) {
    if len(o.terms) == 0 {
        return
    }
    q := CreateQuery(world, QueryDesc{terms = o.terms, cacheKind = .None})
    defer DestroyQuery(q)
    it := QueryIter(q)
    for QueryNext(&it) {
        it.event = IdOnAdd
        it.eventId = o.terms[0].id
        it.param = o.userData
        o.callback(&it)
    }
}

Emit :: proc(world: ^World, event: EntityId, id: Id, entity: EntityId, param: rawptr = nil) {
    r := EntityIndexGet(&world.entityIndex, entity)
    table := r != nil ? r.table : nil
    EmitEvent(world, event, id, table, entity, param)
}

EmitEvent :: proc(world: ^World, event: EntityId, id: Id, table: ^Table, entity: EntityId, param: rawptr = nil) {
    if world.isFini || len(world.observable.allObservers) == 0 {
        return
    }
    world.eventId += 1
    evtx := world.eventId

    DispatchObserversForKey(world, EventKey{event, id}, event, id, table, entity, param, evtx)
    if IsPair(id) {
        first := PairFirstRaw(id)
        second := PairSecondRaw(id)
        DispatchObserversForKey(world, EventKey{event, MakePair(first, IdWildcard)}, event, id, table, entity, param, evtx)
        DispatchObserversForKey(world, EventKey{event, MakePair(IdWildcard, second)}, event, id, table, entity, param, evtx)
    }
    DispatchObserversForKey(world, EventKey{event, IdWildcard}, event, id, table, entity, param, evtx)
}

@(private)
DispatchObserversForKey :: proc(
    world: ^World,
    key: EventKey,
    event: EntityId,
    id: Id,
    table: ^Table,
    entity: EntityId,
    param: rawptr,
    evtx: u64,
) {
    list, ok := world.observable.observers[key]
    if !ok || len(list) == 0 {
        return
    }

    r := EntityIndexGet(&world.entityIndex, entity)
    if r == nil {
        return
    }
    row := int(EntityRecordGetRow(r))

    for o in list {
        if o.disabled || o.callback == nil {
            continue
        }
        if o.lastEventId == evtx {
            continue
        }

        // Check if all terms match the entity
        if !ObserverMatchEntity(world, o, entity, table, row, event, id) {
            continue
        }
        o.lastEventId = evtx

        it := Iter{
            world    = world,
            table    = table,
            count    = 1,
            offset   = row,
            event    = event,
            eventId  = id,
            param    = param != nil ? param : o.userData,
            entities = table != nil ? table.entities[row : row + 1] : nil,
        }

        // Populate fields
        for &t, fIdx in o.terms {
            if fIdx >= MaxQueryTerms { break }
            if t.oper == .Not { continue }
            ptr := GetIdRaw(world, entity, t.id)
            if ptr != nil {
                it.ptrs[fIdx] = ptr
                it.setFields |= (u32(1) << u32(fIdx))
                cr := ComponentIndexGet(&world.componentIndex, t.id)
                if cr != nil && cr.typeInfo != nil {
                    it.sizes[fIdx] = cr.typeInfo.size
                }
            }
            it.fieldCount = fIdx + 1
        }

        o.callback(&it)
    }
}

@(private)
ObserverMatchEntity :: proc(
    world: ^World,
    o: ^Observer,
    entity: EntityId,
    table: ^Table,
    row: int,
    event: EntityId,
    triggerId: Id,
) -> bool {
    for &t in o.terms {
        has := HasId(world, entity, t.id)
        if o.isMonitor {
            // For monitor OnAdd: entity must now match all terms (including the newly added one)
            // For monitor OnRemove: entity must match all OTHER terms, and just lost `triggerId`
            if event == IdOnRemove {
                if t.id == triggerId {
                    if t.oper == .Not { return false }
                    continue
                }
            }
        }
        switch t.oper {
        case .And:
            if !has { return false }
        case .Not:
            if has { return false }
        case .Optional:
            // Always matches
        case .Or, .AndFrom, .OrFrom, .NotFrom:
            if !has { return false }
        }
    }
    return true
}
