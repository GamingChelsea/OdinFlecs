package Flecs

import "core:mem"
import "core:slice"
import "core:strings"
import "core:time"

World :: struct {
    entityIndex:     EntityIndex,
    componentIndex:  ComponentIndex,
    tables:          [dynamic]^Table,
    rootTable:       ^Table,
    tablesByHash:    map[u64][dynamic]^Table,
    nextTableId:     u32,
    typeIds:         map[typeid]EntityId,
    typeInfos:       map[EntityId]^TypeInfo,
    names:           map[EntityId]string,
    nameLookup:      map[EntityId]map[string]EntityId,
    orderedChildren: map[EntityId][dynamic]EntityId,
    observable:      Observable,
    stages:          [dynamic]^Stage,
    systems:         map[EntityId]^System,
    systemList:      [dynamic]^System,
    readonly:        bool,
    deltaTime:       f32,
    worldTime:       f64,
    lastTickTime:    time.Tick,
    tickCount:       u64,
    eventId:         u64,
    scope:           EntityId,
    pipeline:        EntityId,
    isFini:          bool,
    allocator:       mem.Allocator,
}

CreateWorld :: proc(allocator := context.allocator) -> ^World {
    w := new(World, allocator)
    w.allocator = allocator
    InitEntityIndex(&w.entityIndex, allocator)
    InitComponentIndex(&w.componentIndex, allocator)
    w.tables = make([dynamic]^Table, allocator)
    w.tablesByHash = make(map[u64][dynamic]^Table, 64, allocator)
    w.typeIds = make(map[typeid]EntityId, 64, allocator)
    w.typeInfos = make(map[EntityId]^TypeInfo, 64, allocator)
    w.names = make(map[EntityId]string, 128, allocator)
    w.nameLookup = make(map[EntityId]map[string]EntityId, 32, allocator)
    w.orderedChildren = make(map[EntityId][dynamic]EntityId, 16, allocator)
    InitObservable(&w.observable, allocator)
    w.stages = make([dynamic]^Stage, allocator)
    w.systems = make(map[EntityId]^System, 32, allocator)
    w.systemList = make([dynamic]^System, allocator)

    // Create main stage (stage 0)
    mainStage := CreateStage(w, 0, allocator)
    append(&w.stages, mainStage)

    // Create root empty table
    w.rootTable = WorldCreateTable(w, nil)

    // Bootstrap built-in entities, traits, events, and phases
    BootstrapWorld(w)

    return w
}

DestroyWorld :: proc(w: ^World) {
    if w == nil {
        return
    }
    w.isFini = true

    for s in w.stages {
        DestroyStage(s)
    }
    delete(w.stages)

    for sys in w.systemList {
        if sys.query != nil {
            DestroyQuery(sys.query)
        }
        free(sys, w.allocator)
    }
    delete(w.systemList)
    delete(w.systems)

    DestroyObservable(&w.observable)

    for table in w.tables {
        DestroyTable(table)
    }
    delete(w.tables)

    for _, &bucket in w.tablesByHash {
        delete(bucket)
    }
    delete(w.tablesByHash)

    for _, ti in w.typeInfos {
        if ti.ownsName {
            delete(ti.name, w.allocator)
        }
        free(ti, w.allocator)
    }
    delete(w.typeInfos)
    delete(w.typeIds)

    for _, name in w.names {
        delete(name, w.allocator)
    }
    delete(w.names)

    for _, &m in w.nameLookup {
        delete(m)
    }
    delete(w.nameLookup)

    for _, &arr in w.orderedChildren {
        delete(arr)
    }
    delete(w.orderedChildren)

    DestroyComponentIndex(&w.componentIndex)
    DestroyEntityIndex(&w.entityIndex)
    free(w, w.allocator)
}

@(private)
BootstrapWorld :: proc(w: ^World) {
    // Ensure built-in IDs 1..63 are alive in EntityIndex
    for id := u32(1); id < FirstUserEntityId; id += 1 {
        if id <= u32(IdModule) {
            r := EntityIndexEnsure(&w.entityIndex, EntityId(id))
            r.table = w.rootTable
            row := TableAppend(w.rootTable, EntityId(id))
            EntityRecordSetRow(r, u32(row))
        }
    }

    // Register built-in component types
    RegisterBuiltinType(w, IdComponent, ComponentInfo, "Component")
    RegisterBuiltinType(w, IdIdentifier, Identifier, "Identifier")
    RegisterBuiltinType(w, IdTickSource, TickSource, "TickSource")

    // Bootstrap trait flags on built-in trait entities
    SetTraitFlag(w, IdWildcard, .IsTag)
    SetTraitFlag(w, IdAny, .IsTag)
    SetTraitFlag(w, IdPrefab, .IsTag)
    SetTraitFlag(w, IdDisabled, .IsTag)
    SetTraitFlag(w, IdTrait, .IsTag)
    SetTraitFlag(w, IdRelationship, .IsTag)
    SetTraitFlag(w, IdTarget, .IsTag)

    // ChildOf: Exclusive, Acyclic, Traversable, PairIsTag, OnDeleteTarget=Delete
    AddTrait(w, IdChildOf, IdExclusive)
    AddTrait(w, IdChildOf, IdAcyclic)
    AddTrait(w, IdChildOf, IdTraversable)
    AddTrait(w, IdChildOf, IdPairIsTag)
    SetOnDeleteTarget(w, IdChildOf, IdDelete)

    // IsA: Acyclic, Transitive, Traversable, PairIsTag, OnDeleteTarget=Remove
    AddTrait(w, IdIsA, IdAcyclic)
    AddTrait(w, IdIsA, IdTransitive)
    AddTrait(w, IdIsA, IdTraversable)
    AddTrait(w, IdIsA, IdPairIsTag)

    // DependsOn: Acyclic, Traversable, PairIsTag
    AddTrait(w, IdDependsOn, IdAcyclic)
    AddTrait(w, IdDependsOn, IdTraversable)
    AddTrait(w, IdDependsOn, IdPairIsTag)

    // Built-in names
    SetName(w, IdWildcard, "*")
    SetName(w, IdAny, "_")
    SetName(w, IdChildOf, "ChildOf")
    SetName(w, IdIsA, "IsA")
    SetName(w, IdDependsOn, "DependsOn")
    SetName(w, IdPrefab, "Prefab")
    SetName(w, IdDisabled, "Disabled")
    SetName(w, IdOnStart, "OnStart")
    SetName(w, IdOnLoad, "OnLoad")
    SetName(w, IdPostLoad, "PostLoad")
    SetName(w, IdPreUpdate, "PreUpdate")
    SetName(w, IdOnUpdate, "OnUpdate")
    SetName(w, IdOnValidate, "OnValidate")
    SetName(w, IdPostUpdate, "PostUpdate")
    SetName(w, IdPreStore, "PreStore")
    SetName(w, IdOnStore, "OnStore")

    // Bootstrap built-in Pipeline & Phases
    InitBuiltinPipeline(w)
}

@(private)
RegisterBuiltinType :: proc(w: ^World, entity: EntityId, $T: typeid, name: string) {
    info := new(TypeInfo, w.allocator)
    info.component = entity
    info.size = size_of(T)
    info.alignment = align_of(T)
    info.name = name
    info.odinType = T
    w.typeIds[T] = entity
    w.typeInfos[entity] = info
    cr := ComponentIndexEnsure(w, entity)
    cr.typeInfo = info
    SetName(w, entity, name)
}

@(private)
SetTraitFlag :: proc(w: ^World, id: Id, flag: ComponentFlag) {
    cr := ComponentIndexEnsure(w, id)
    cr.flags += {flag}
}

@(private)
WorldCreateTable :: proc(w: ^World, typeIds: []Id) -> ^Table {
    t := new(Table, w.allocator)
    t.allocator = w.allocator
    t.id = w.nextTableId
    w.nextTableId += 1
    t.hash = HashTypeIds(typeIds)

    if len(typeIds) > 0 {
        t.typeIds = slice.clone(typeIds, w.allocator)
        t.typeToCol = make([]i16, len(typeIds), w.allocator)
    }

    t.edges.addEdges = make(map[Id]TableEdge, 8, w.allocator)
    t.edges.removeEdges = make(map[Id]TableEdge, 8, w.allocator)
    t.toggleSets = make(map[Id]ToggleBitset, 4, w.allocator)

    // Count data columns vs tags
    colCount := 0
    for id, typeIdx in t.typeIds {
        t.bloomFilter |= BloomHash(id)
        if IsPair(id) {
            t.flags += {.HasPairs}
            first := PairFirstRaw(id)
            if first == IdIsA { t.flags += {.HasIsA} }
            if first == IdChildOf { t.flags += {.HasChildOf} }
            crFirst := ComponentIndexGet(&w.componentIndex, first)
            if crFirst != nil && .Traversable in crFirst.flags {
                t.flags += {.HasTraversable}
            }
        } else {
            if id == IdPrefab { t.flags += {.IsPrefab} }
            if id == IdDisabled { t.flags += {.IsDisabled} }
        }

        if HasIdFlag(id, AutoOverrideFlag) {
            t.flags += {.HasOverrides}
        }

        cr := ComponentIndexEnsure(w, id)
        if .CanToggle in cr.flags {
            t.flags += {.HasToggle}
            t.toggleSets[id] = ToggleBitset{bits = make([dynamic]u64, w.allocator)}
        }

        if cr.typeInfo != nil && cr.typeInfo.size > 0 && !(.IsTag in cr.flags) {
            t.typeToCol[typeIdx] = i16(colCount)
            colCount += 1
        } else {
            t.typeToCol[typeIdx] = -1
        }
    }

    if colCount > 0 {
        t.columns = make([]Column, colCount, w.allocator)
        t.colToType = make([]i16, colCount, w.allocator)
        for id, typeIdx in t.typeIds {
            colIdx := int(t.typeToCol[typeIdx])
            if colIdx >= 0 {
                cr := ComponentIndexGet(&w.componentIndex, id)
                t.columns[colIdx] = Column{
                    typeInfo = cr.typeInfo,
                    size     = cr.typeInfo.size,
                    align    = cr.typeInfo.alignment,
                }
                t.colToType[colIdx] = i16(typeIdx)
                if u64(id) < HiComponentId {
                    t.componentMap[u64(id)] = i16(colIdx + 1)
                }
            } else {
                if u64(id) < HiComponentId {
                    t.componentMap[u64(id)] = i16(-(typeIdx + 1))
                }
            }
        }
    } else {
        for id, typeIdx in t.typeIds {
            if u64(id) < HiComponentId {
                t.componentMap[u64(id)] = i16(-(typeIdx + 1))
            }
        }
    }

    t.dirtyState = make([]i32, colCount + 1, w.allocator)

    // Register TableRecords in ComponentIndex
    if len(t.typeIds) > 0 {
        // Also register wildcard pair records so queries with (Rel, *) or (*, Tgt) find this table in O(1)
        recordList := make([dynamic]TableRecord, 0, len(t.typeIds) * 3, context.temp_allocator)
        for id, typeIdx in t.typeIds {
            cr := ComponentIndexEnsure(w, id)
            append(&recordList, TableRecord{
                componentRecord = cr,
                table           = t,
                index           = i16(typeIdx),
                count           = 1,
                column          = t.typeToCol[typeIdx],
            })
            if IsPair(id) {
                first := PairFirstRaw(id)
                second := PairSecondRaw(id)
                if first != IdWildcard && second != IdWildcard {
                    wc1 := MakePair(first, IdWildcard)
                    cr1 := ComponentIndexEnsure(w, wc1)
                    append(&recordList, TableRecord{
                        componentRecord = cr1,
                        table           = t,
                        index           = i16(typeIdx),
                        count           = 1,
                        column          = t.typeToCol[typeIdx],
                    })
                    wc2 := MakePair(IdWildcard, second)
                    cr2 := ComponentIndexEnsure(w, wc2)
                    append(&recordList, TableRecord{
                        componentRecord = cr2,
                        table           = t,
                        index           = i16(typeIdx),
                        count           = 1,
                        column          = t.typeToCol[typeIdx],
                    })
                }
            }
        }
        t.records = slice.clone(recordList[:], w.allocator)
        for &tr in t.records {
            ComponentRecordAddTable(tr.componentRecord, &tr)
        }
    }

    append(&w.tables, t)
    bucket, ok := &w.tablesByHash[t.hash]
    if !ok {
        w.tablesByHash[t.hash] = make([dynamic]^Table, w.allocator)
        bucket = &w.tablesByHash[t.hash]
    }
    append(bucket, t)
    return t
}

WorldFindOrCreateTable :: proc(w: ^World, typeIds: []Id) -> ^Table {
    if len(typeIds) == 0 {
        return w.rootTable
    }
    h := HashTypeIds(typeIds)
    if bucket, ok := w.tablesByHash[h]; ok {
        for t in bucket {
            if len(t.typeIds) == len(typeIds) && slice.equal(t.typeIds, typeIds) {
                return t
            }
        }
    }
    return WorldCreateTable(w, typeIds)
}

// ============================================================================
// Singletons
// ============================================================================

SetSingleton :: proc(world: ^World, value: $T) {
    id := GetComponentId(world, T)
    Set(world, id, value)
}

GetSingleton :: proc(world: ^World, $T: typeid) -> ^T {
    id := GetComponentId(world, T)
    return Get(world, id, T)
}

GetMutSingleton :: proc(world: ^World, $T: typeid) -> ^T {
    id := GetComponentId(world, T)
    return GetMut(world, id, T)
}

HasSingleton :: proc(world: ^World, $T: typeid) -> bool {
    id := GetComponentId(world, T)
    return Has(world, id, T)
}

RemoveSingleton :: proc(world: ^World, $T: typeid) {
    id := GetComponentId(world, T)
    Remove(world, id, T)
}

// ============================================================================
// Modules & Scopes
// ============================================================================

SetScope :: proc(world: ^World, scope: EntityId) -> EntityId {
    prev := world.scope
    world.scope = scope
    return prev
}

GetScope :: proc(world: ^World) -> EntityId {
    return world.scope
}

ImportModule :: proc(world: ^World, name: string, initProc: proc(world: ^World, moduleEntity: EntityId)) -> EntityId {
    existing := Lookup(world, name)
    if existing != NullEntity && HasId(world, existing, IdModule) {
        return existing
    }
    modEntity := NewEntity(world, name)
    AddId(world, modEntity, IdModule)
    prevScope := SetScope(world, modEntity)
    initProc(world, modEntity)
    SetScope(world, prevScope)
    return modEntity
}
