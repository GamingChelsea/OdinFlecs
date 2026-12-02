package Flecs

// ============================================================================
// Traits & Cleanup Policies (OnDelete, OnDeleteTarget, Acyclic, With)
// ============================================================================

AddTrait :: proc(world: ^World, componentId: Id, traitId: Id) {
    AddId(world, componentId, traitId)
    cr := ComponentIndexEnsure(world, componentId)
    switch traitId {
    case IdSparse:          cr.flags += {.Sparse}
    case IdDontFragment:    cr.flags += {.DontFragment}
    case IdCanToggle:
        cr.flags += {.CanToggle}
        for tr in cr.tables {
            t := tr.table
            t.flags += {.HasToggle}
            if !(componentId in t.toggleSets) {
                t.toggleSets[componentId] = ToggleBitset{
                    bits  = make([dynamic]u64, t.allocator),
                    count = t.count,
                }
            }
        }
    case IdExclusive:       cr.flags += {.Exclusive}
    case IdAcyclic:         cr.flags += {.Acyclic}
    case IdTransitive:      cr.flags += {.Transitive}
    case IdReflexive:       cr.flags += {.Reflexive}
    case IdSymmetric:       cr.flags += {.Symmetric}
    case IdTraversable:     cr.flags += {.Traversable}
    case IdPairIsTag:       cr.flags += {.PairIsTag}
    case IdSingleton:       cr.flags += {.Singleton}
    case IdInheritable:     cr.flags += {.Inheritable}
    case IdFinal:           cr.flags += {.Final}
    case IdOrderedChildren: cr.flags += {.OrderedChildren}
    }
    if (.Sparse in cr.flags || .DontFragment in cr.flags) && cr.sparse == nil {
        cr.sparse = new(SparseSet, world.allocator)
        elemSize := cr.typeInfo != nil ? cr.typeInfo.size : 0
        elemAlign := cr.typeInfo != nil ? cr.typeInfo.alignment : 1
        InitSparseSet(cr.sparse, elemSize, elemAlign, cr.typeInfo, world.allocator)
    }
}

SetOnDelete :: proc(world: ^World, id: Id, policy: EntityId) {
    AddPair(world, id, IdOnDelete, policy)
    cr := ComponentIndexEnsure(world, id)
    cr.flags -= {.OnDeleteRemove, .OnDeleteDelete, .OnDeletePanic}
    switch policy {
    case IdRemove: cr.flags += {.OnDeleteRemove}
    case IdDelete: cr.flags += {.OnDeleteDelete}
    case IdPanic:  cr.flags += {.OnDeletePanic}
    }
}

SetOnDeleteTarget :: proc(world: ^World, rel: Id, policy: EntityId) {
    AddPair(world, rel, IdOnDeleteTarget, policy)
    cr := ComponentIndexEnsure(world, rel)
    cr.flags -= {.OnDeleteTargetRemove, .OnDeleteTargetDelete, .OnDeleteTargetPanic}
    switch policy {
    case IdRemove: cr.flags += {.OnDeleteTargetRemove}
    case IdDelete: cr.flags += {.OnDeleteTargetDelete}
    case IdPanic:  cr.flags += {.OnDeleteTargetPanic}
    }
}

SetOnInstantiate :: proc(world: ^World, id: Id, policy: EntityId) {
    AddPair(world, id, IdOnInstantiate, policy)
    cr := ComponentIndexEnsure(world, id)
    cr.flags -= {.OnInstantiateCopy, .OnInstantiateInherit, .OnInstantiateDontInherit}
    switch policy {
    case IdOverride:    cr.flags += {.OnInstantiateCopy}
    case IdInherit:     cr.flags += {.OnInstantiateInherit}
    case IdDontInherit: cr.flags += {.OnInstantiateDontInherit}
    }
}

CheckCycle :: proc(world: ^World, entity: EntityId, rel: EntityId, target: EntityId) -> bool {
    cur := target
    visited := 0
    for cur != NullEntity && visited < 1024 {
        if cur == entity {
            return true
        }
        cur = Target(world, cur, rel)
        visited += 1
    }
    return false
}

HandleWithTrait :: proc(world: ^World, entity: EntityId, id: Id) {
    r := EntityIndexGet(&world.entityIndex, id)
    if r == nil || r.table == nil {
        return
    }
    for tid in r.table.typeIds {
        if IsPair(tid) && PairFirstRaw(tid) == IdWith {
            companion := PairSecondRaw(tid)
            if companion != NullEntity && !HasId(world, entity, companion) {
                AddId(world, entity, companion)
            }
        }
    }
}

CleanupOnDeleteEntity :: proc(world: ^World, entity: EntityId) {
    if !IsAlive(world, entity) {
        return
    }
    crSelf := ComponentIndexGet(&world.componentIndex, entity)
    if crSelf != nil && .MarkedForDelete in crSelf.flags {
        return
    }
    if crSelf != nil {
        crSelf.flags += {.MarkedForDelete}
    }

    // 1. Handle (*, entity) pairs where `entity` is the target (e.g., ChildOf)
    wcTarget := MakePair(IdWildcard, entity)
    if crTarget := ComponentIndexGet(&world.componentIndex, wcTarget); crTarget != nil {
        // Snapshot matching pairs & entities to avoid mutation during iteration
        toDelete := make([dynamic]EntityId, context.temp_allocator)
        toRemove := make([dynamic]struct{e: EntityId, pair: Id}, context.temp_allocator)

        for tr in crTarget.tables {
            if tr.table.count == 0 { continue }
            pairId := tr.table.typeIds[tr.index]
            rel := PairFirstRaw(pairId)
            crRel := ComponentIndexGet(&world.componentIndex, rel)
            policy := IdRemove
            if crRel != nil {
                if .OnDeleteTargetDelete in crRel.flags {
                    policy = IdDelete
                } else if .OnDeleteTargetPanic in crRel.flags {
                    policy = IdPanic
                }
            }
            if policy == IdPanic {
                panic("Flecs: OnDeleteTarget(Panic) triggered on entity deletion")
            } else if policy == IdDelete {
                for i in 0 ..< tr.table.count {
                    append(&toDelete, tr.table.entities[i])
                }
            } else {
                for i in 0 ..< tr.table.count {
                    append(&toRemove, struct{e: EntityId, pair: Id}{tr.table.entities[i], pairId})
                }
            }
        }

        // Depth-last deletion of children/dependents
        for child in toDelete {
            CleanupOnDeleteEntity(world, child)
        }
        for item in toRemove {
            if IsAlive(world, item.e) {
                RemoveId(world, item.e, item.pair)
            }
        }
    }

    // 2. Handle (entity, *) pairs where `entity` is the relationship
    wcRel := MakePair(entity, IdWildcard)
    if crRel := ComponentIndexGet(&world.componentIndex, wcRel); crRel != nil {
        toRemove := make([dynamic]struct{e: EntityId, pair: Id}, context.temp_allocator)
        for tr in crRel.tables {
            if tr.table.count == 0 { continue }
            pairId := tr.table.typeIds[tr.index]
            for i in 0 ..< tr.table.count {
                append(&toRemove, struct{e: EntityId, pair: Id}{tr.table.entities[i], pairId})
            }
        }
        for item in toRemove {
            if IsAlive(world, item.e) {
                RemoveId(world, item.e, item.pair)
            }
        }
    }

    // 3. Handle entities that have `entity` as a component/tag
    if crSelf != nil && len(crSelf.tables) > 0 {
        policy := IdRemove
        if .OnDeleteDelete in crSelf.flags {
            policy = IdDelete
        } else if .OnDeletePanic in crSelf.flags {
            policy = IdPanic
        }
        if policy == IdPanic {
            panic("Flecs: OnDelete(Panic) triggered on entity deletion")
        }
        entities := make([dynamic]EntityId, context.temp_allocator)
        for tr in crSelf.tables {
            for i in 0 ..< tr.table.count {
                append(&entities, tr.table.entities[i])
            }
        }
        for e in entities {
            if !IsAlive(world, e) { continue }
            if policy == IdDelete {
                CleanupOnDeleteEntity(world, e)
            } else {
                RemoveId(world, e, entity)
            }
        }
    }

    // 4. Clean up name, ordered children, sparse sets, and remove entity from its table
    SetName(world, entity, "")
    delete_key(&world.orderedChildren, entity)

    r := EntityIndexGet(&world.entityIndex, entity)
    if r != nil && r.table != nil {
        srcTable := r.table
        srcRow := int(EntityRecordGetRow(r))

        for id in srcTable.typeIds {
            EmitEvent(world, IdOnRemove, id, srcTable, entity)
            if IsPair(id) && PairFirstRaw(id) == IdChildOf {
                UnregisterOrderedChild(world, PairSecondRaw(id), entity)
            }
        }

        swapped := TableDeleteRow(srcTable, srcRow, destruct = true)
        if swapped != NullEntity {
            sr := EntityIndexGet(&world.entityIndex, swapped)
            if sr != nil {
                EntityRecordSetRow(sr, u32(srcRow))
            }
        }
    }

    EntityIndexRemove(&world.entityIndex, entity)
}
