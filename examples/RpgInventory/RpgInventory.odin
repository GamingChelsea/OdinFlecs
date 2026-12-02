package RpgInventory

import "core:fmt"
import Flecs "../../src"

Stats     :: struct { attack, defense: i32 }
ItemBonus :: struct { bonusAttack: i32 }
Poisoned  :: struct {}
Stunned   :: struct {}

main :: proc() {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    statsId := Flecs.RegisterComponent(world, Stats, "Stats")
    bonusId := Flecs.RegisterComponent(world, ItemBonus, "ItemBonus")
    poisonId := Flecs.RegisterComponent(world, Poisoned, "Poisoned")
    stunId := Flecs.RegisterComponent(world, Stunned, "Stunned")

    // Exclusive equipment slot relationship
    equippedWeapon := Flecs.NewEntity(world, "EquippedWeapon")
    Flecs.AddTrait(world, equippedWeapon, Flecs.IdExclusive)

    // Items
    ironSword := Flecs.NewEntity(world, "IronSword")
    dragonBlade := Flecs.NewEntity(world, "DragonBlade")

    hero := Flecs.NewEntity(world, "Hero")
    Flecs.Set(world, hero, Stats{attack = 10, defense = 5})

    // Observer: react whenever Hero's Stats are modified
    Flecs.CreateObserver(world, Flecs.ObserverDesc{
        events   = {Flecs.IdOnSet},
        terms    = {Flecs.MakeTerm(statsId)},
        callback = proc(it: ^Flecs.Iter) {
            s := Flecs.Field(it, Stats, 0)
            fmt.printf("[Observer] %s stats updated -> ATK:%d DEF:%d\n",
                Flecs.GetName(it.world, it.entities[0]), s[0].attack, s[0].defense)
        },
    })

    // Monitor: fires when an entity is BOTH Poisoned AND Stunned
    Flecs.CreateObserver(world, Flecs.ObserverDesc{
        terms     = {Flecs.MakeTerm(poisonId), Flecs.MakeTerm(stunId)},
        isMonitor = true,
        callback  = proc(it: ^Flecs.Iter) {
            name := Flecs.GetName(it.world, it.entities[0])
            if it.event == Flecs.IdOnAdd {
                fmt.printf("[Monitor] %s is now INCAPACITATED (Poisoned + Stunned)!\n", name)
            } else {
                fmt.printf("[Monitor] %s recovered from Incapacitated state.\n", name)
            }
        },
    })

    // Equip IronSword (Exclusive replaces previous weapon automatically)
    Flecs.AddPair(world, hero, equippedWeapon, ironSword)
    Flecs.SetPair(world, hero, bonusId, ironSword, ItemBonus{bonusAttack = 8})
    fmt.printf("Equipped weapon: %s\n", Flecs.GetName(world, Flecs.Target(world, hero, equippedWeapon)))

    Flecs.AddPair(world, hero, equippedWeapon, dragonBlade)
    fmt.printf("Swapped weapon to: %s\n", Flecs.GetName(world, Flecs.Target(world, hero, equippedWeapon)))

    // Apply status effects
    Flecs.Add(world, hero, Poisoned)
    Flecs.Add(world, hero, Stunned)
    Flecs.Remove(world, hero, Poisoned)

    // Update Hero stats
    Flecs.Set(world, hero, Stats{attack = 35, defense = 12})
}
