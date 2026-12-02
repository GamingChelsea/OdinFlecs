package Flecs

import "core:mem"

// ============================================================================
// 64-bit Entity & ID Encoding (Flecs-compatible bit layout)
// ============================================================================
// Bits 0..31:  32-bit raw entity index (or pair second/target)
// Bits 32..47: 16-bit generation counter (or bits 32..59 for pair first/rel)
// Bits 60..63: ID flags (Pair, AutoOverride, Toggle, ValuePair)

EntityId :: distinct u64
Id :: EntityId

NullEntity :: EntityId(0)

EntityMask     :: u64(0x0000_0000_FFFF_FFFF)
GenerationMask :: u64(0x0000_FFFF_0000_0000)
IdFlagsMask    :: u64(0xF000_0000_0000_0000)
ComponentMask  :: ~IdFlagsMask

PairFlag         :: u64(1) << 63
AutoOverrideFlag :: u64(1) << 62
ToggleFlag       :: u64(1) << 61
ValuePairFlag    :: (u64(1) << 60) | (u64(1) << 63)

RowMask      :: u32(0x07FF_FFFF)
RowFlagsMask :: u32(0xF800_0000)

// EntityRecord row flags (stored in top 5 bits of EntityRecord.row)
EntityFlagIsId            :: u32(1) << 27
EntityFlagIsTarget        :: u32(1) << 28
EntityFlagIsTraversable   :: u32(1) << 29
EntityFlagHasDontFragment :: u32(1) << 30
EntityFlagIsBase          :: u32(1) << 31

HiComponentId :: 256
MaxQueryVars  :: 64
MaxQueryTerms :: 32

// ============================================================================
// Built-in Entity IDs (Bootstrapped at World creation)
// ============================================================================
// Fixed low IDs 1..127 reserved for built-in components, traits, events, phases.

IdWildcard        :: EntityId(1)
IdAny             :: EntityId(2)
IdThis            :: EntityId(3)
IdVariable        :: EntityId(4)
IdTransitive      :: EntityId(5)
IdReflexive       :: EntityId(6)
IdFinal           :: EntityId(7)
IdInheritable     :: EntityId(8)
IdOnInstantiate   :: EntityId(9)
IdOverride        :: EntityId(10)
IdInherit         :: EntityId(11)
IdDontInherit     :: EntityId(12)
IdSymmetric       :: EntityId(13)
IdExclusive       :: EntityId(14)
IdAcyclic         :: EntityId(15)
IdTraversable     :: EntityId(16)
IdWith            :: EntityId(17)
IdOneOf           :: EntityId(18)
IdCanToggle       :: EntityId(19)
IdTrait           :: EntityId(20)
IdRelationship    :: EntityId(21)
IdTarget          :: EntityId(22)
IdPairIsTag       :: EntityId(23)
IdSparse          :: EntityId(24)
IdDontFragment    :: EntityId(25)
IdSingleton       :: EntityId(26)
IdOrderedChildren :: EntityId(27)

// Cleanup traits & policies
IdOnDelete       :: EntityId(28)
IdOnDeleteTarget :: EntityId(29)
IdRemove         :: EntityId(30)
IdDelete         :: EntityId(31)
IdPanic          :: EntityId(32)

// Built-in Relationships & Tags
IdChildOf        :: EntityId(33)
IdIsA            :: EntityId(34)
IdDependsOn      :: EntityId(35)
IdPrefab         :: EntityId(36)
IdDisabled       :: EntityId(37)
IdSlotOf         :: EntityId(38)
IdParent         :: EntityId(39)

// Built-in Events
IdOnAdd          :: EntityId(40)
IdOnRemove       :: EntityId(41)
IdOnSet          :: EntityId(42)
IdMonitor        :: EntityId(43)

// Built-in System / Pipeline Tags & Phases
IdSystem         :: EntityId(44)
IdPhase          :: EntityId(45)
IdPipeline       :: EntityId(46)
IdOnStart        :: EntityId(47)
IdOnLoad         :: EntityId(48)
IdPostLoad       :: EntityId(49)
IdPreUpdate      :: EntityId(50)
IdOnUpdate       :: EntityId(51)
IdOnValidate     :: EntityId(52)
IdPostUpdate     :: EntityId(53)
IdPreStore       :: EntityId(54)
IdOnStore        :: EntityId(55)

// Built-in Component IDs
IdComponent      :: EntityId(56)
IdIdentifier     :: EntityId(57)
IdName           :: EntityId(58)
IdTickSource     :: EntityId(59)
IdPipelineState  :: EntityId(60)
IdQuery          :: EntityId(61)
IdObserver       :: EntityId(62)
IdModule         :: EntityId(63)

FirstUserEntityId :: u32(128)

// ============================================================================
// ID / Pair Bit Manipulation Helpers
// ============================================================================

EntityLo :: #force_inline proc(e: EntityId) -> u32 {
    return u32(u64(e) & EntityMask)
}

EntityHi :: #force_inline proc(e: EntityId) -> u32 {
    return u32(u64(e) >> 32)
}

EntityComb :: #force_inline proc(lo, hi: u32) -> EntityId {
    return EntityId(u64(lo) | (u64(hi) << 32))
}

GetGeneration :: #force_inline proc(e: EntityId) -> u16 {
    return u16((u64(e) & GenerationMask) >> 32)
}

IncGeneration :: #force_inline proc(e: EntityId) -> EntityId {
    gen := (u64(e) & GenerationMask) + (u64(1) << 32)
    return EntityId((u64(e) & ~GenerationMask) | (gen & GenerationMask))
}

StripGeneration :: #force_inline proc(e: EntityId) -> EntityId {
    return EntityId(u64(e) & ~GenerationMask)
}

MakePair :: #force_inline proc(first, second: EntityId) -> EntityId {
    f := u32(u64(first) & EntityMask)
    s := u32(u64(second) & EntityMask)
    return EntityId(PairFlag | (u64(f) << 32) | u64(s))
}

MakeValuePair :: #force_inline proc(first: EntityId, value: u32) -> EntityId {
    f := u32(u64(first) & EntityMask)
    return EntityId(ValuePairFlag | (u64(f) << 32) | u64(value))
}

IsPair :: #force_inline proc(id: Id) -> bool {
    return (u64(id) & PairFlag) != 0
}

IsValuePair :: #force_inline proc(id: Id) -> bool {
    return (u64(id) & ValuePairFlag) == ValuePairFlag
}

HasIdFlag :: #force_inline proc(id: Id, flag: u64) -> bool {
    return (u64(id) & flag) != 0
}

AddIdFlag :: #force_inline proc(id: Id, flag: u64) -> Id {
    return Id(u64(id) | flag)
}

RemoveIdFlag :: #force_inline proc(id: Id, flag: u64) -> Id {
    return Id(u64(id) & ~flag)
}

PairFirstRaw :: #force_inline proc(pair: Id) -> EntityId {
    return EntityId((u64(pair) & ComponentMask) >> 32)
}

PairSecondRaw :: #force_inline proc(pair: Id) -> EntityId {
    return EntityId(u64(pair) & EntityMask)
}

IsWildcard :: #force_inline proc(id: Id) -> bool {
    if id == IdWildcard || id == IdAny {
        return true
    }
    if IsPair(id) {
        f := PairFirstRaw(id)
        s := PairSecondRaw(id)
        return f == IdWildcard || f == IdAny || s == IdWildcard || s == IdAny
    }
    return false
}

// ============================================================================
// Core Enums
// ============================================================================

OperKind :: enum u8 {
    And,
    Or,
    Not,
    Optional,
    AndFrom,
    OrFrom,
    NotFrom,
}

InOutKind :: enum u8 {
    Default,
    None,
    Filter,
    In,
    Out,
    InOut,
}

CacheKind :: enum u8 {
    Default,
    Auto,
    All,
    None,
}

TermRefFlag :: enum u8 {
    Self,
    Up,
    Cascade,
    Desc,
    IsVariable,
    IsEntity,
    IsName,
}

TermRefFlags :: bit_set[TermRefFlag; u16]

// ============================================================================
// Built-in Component Structs
// ============================================================================

ComponentInfo :: struct {
    size:      int,
    alignment: int,
}

Identifier :: struct {
    value: string,
}

TickSource :: struct {
    tick:        bool,
    timeElapsed: f32,
}

Timer :: struct {
    timeout:     f32,
    time:        f32,
    rate:        i32,
    tickCount:   i32,
    singleShot:  bool,
    active:      bool,
}

// ============================================================================
// Component & Type Hooks
// ============================================================================

TypeCtorProc :: #type proc(ptr: rawptr, count: int, typeInfo: ^TypeInfo)
TypeDtorProc :: #type proc(ptr: rawptr, count: int, typeInfo: ^TypeInfo)
TypeCopyProc :: #type proc(dst, src: rawptr, count: int, typeInfo: ^TypeInfo)
TypeMoveProc :: #type proc(dst, src: rawptr, count: int, typeInfo: ^TypeInfo)
TypeCmpProc  :: #type proc(a, b: rawptr, typeInfo: ^TypeInfo) -> int

HookCallback :: #type proc(it: ^Iter)

TypeHooks :: struct {
    ctor:      TypeCtorProc,
    dtor:      TypeDtorProc,
    copy:      TypeCopyProc,
    move:      TypeMoveProc,
    cmp:       TypeCmpProc,
    onAdd:     HookCallback,
    onSet:     HookCallback,
    onRemove:  HookCallback,
    onReplace: HookCallback,
}

TypeInfo :: struct {
    component: Id,
    size:      int,
    alignment: int,
    name:      string,
    ownsName:  bool,
    odinType:  typeid,
    hooks:     TypeHooks,
}

// ============================================================================
// Trait Flags (cached on ComponentRecord)
// ============================================================================

ComponentFlag :: enum u32 {
    IsTag,
    Sparse,
    DontFragment,
    CanToggle,
    Exclusive,
    Acyclic,
    Transitive,
    Reflexive,
    Symmetric,
    Traversable,
    PairIsTag,
    Singleton,
    Inheritable,
    Final,
    OrderedChildren,
    OnDeleteRemove,
    OnDeleteDelete,
    OnDeletePanic,
    OnDeleteTargetRemove,
    OnDeleteTargetDelete,
    OnDeleteTargetPanic,
    OnInstantiateCopy,
    OnInstantiateInherit,
    OnInstantiateDontInherit,
    HasOnAdd,
    HasOnRemove,
    HasOnSet,
    MarkedForDelete,
}

ComponentFlags :: bit_set[ComponentFlag; u32]
