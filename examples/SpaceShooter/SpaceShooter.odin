package SpaceShooter

import "core:fmt"
import Flecs "../../src"

Position  :: struct { x, y: f32 }
Velocity  :: struct { vx, vy: f32 }
Health    :: struct { current, max: i32 }
Damage    :: struct { amount: i32 }
Lifetime  :: struct { remaining: f32 }
Enemy     :: struct {}
Bullet    :: struct {}

main :: proc() {
    world := Flecs.CreateWorld()
    defer Flecs.DestroyWorld(world)

    posId := Flecs.RegisterComponent(world, Position, "Position")
    velId := Flecs.RegisterComponent(world, Velocity, "Velocity")
    hpId  := Flecs.RegisterComponent(world, Health, "Health")
    dmgId := Flecs.RegisterComponent(world, Damage, "Damage")
    lifeId := Flecs.RegisterComponent(world, Lifetime, "Lifetime")
    enemyId := Flecs.RegisterComponent(world, Enemy, "Enemy")
    bulletId := Flecs.RegisterComponent(world, Bullet, "Bullet")

    // 1. Define a Fighter Prefab with a child Turret slot
    fighterPrefab := Flecs.NewPrefab(world, "FighterPrefab")
    Flecs.Set(world, fighterPrefab, Health{100, 100})
    Flecs.Set(world, fighterPrefab, Position{0, 0})

    turretPrefab := Flecs.NewPrefab(world, "TurretPrefab")
    Flecs.SetParent(world, turretPrefab, fighterPrefab)
    Flecs.Set(world, turretPrefab, Damage{25})

    // 2. Instantiate Player and Enemies from the Prefab
    player := Flecs.Instantiate(world, fighterPrefab, "Player")
    Flecs.Set(world, player, Position{0, 0})
    Flecs.Set(world, player, Velocity{10, 0})

    enemy := Flecs.Instantiate(world, fighterPrefab, "Enemy1")
    Flecs.Add(world, enemy, Enemy)
    Flecs.Set(world, enemy, Position{50, 0})
    Flecs.Set(world, enemy, Velocity{-5, 0})

    playerTurret := Flecs.Slot(world, player, turretPrefab)
    fmt.printf("Player turret damage: %d\n", Flecs.Get(world, playerTurret, Damage).amount)

    // 3. Movement System (OnUpdate)
    Flecs.CreateSystem(world, Flecs.SystemDesc{
        name     = "MoveSystem",
        phase    = Flecs.IdOnUpdate,
        terms    = {Flecs.MakeTerm(posId), Flecs.MakeTerm(velId)},
        callback = proc(it: ^Flecs.Iter) {
            p := Flecs.Field(it, Position, 0)
            v := Flecs.Field(it, Velocity, 1)
            for i in 0 ..< it.count {
                p[i].x += v[i].vx * it.deltaTime
                p[i].y += v[i].vy * it.deltaTime
            }
        },
    })

    // 4. Weapon Fire Timer System (spawns bullets using deferred commands)
    fireTimer := Flecs.CreateTimer(world, 0.5, "FireTimer")
    Flecs.CreateSystem(world, Flecs.SystemDesc{
        name       = "FireWeaponSystem",
        phase      = Flecs.IdOnUpdate,
        tickSource = fireTimer,
        terms      = {Flecs.MakeTerm(posId), Flecs.MakeTerm(enemyId, .Not)},
        callback   = proc(it: ^Flecs.Iter) {
            p := Flecs.Field(it, Position, 0)
            for i in 0 ..< it.count {
                b := Flecs.NewEntity(it.world)
                Flecs.Add(it.world, b, Bullet)
                Flecs.Set(it.world, b, Position{p[i].x + 2, p[i].y})
                Flecs.Set(it.world, b, Velocity{40, 0})
                Flecs.Set(it.world, b, Lifetime{1.0})
                Flecs.Set(it.world, b, Damage{25})
            }
        },
    })

    // 5. Bullet Lifetime Cleanup (PostUpdate)
    Flecs.CreateSystem(world, Flecs.SystemDesc{
        name     = "LifetimeSystem",
        phase    = Flecs.IdPostUpdate,
        terms    = {Flecs.MakeTerm(lifeId), Flecs.MakeTerm(bulletId)},
        callback = proc(it: ^Flecs.Iter) {
            l := Flecs.Field(it, Lifetime, 0)
            for i in 0 ..< it.count {
                l[i].remaining -= it.deltaTime
                if l[i].remaining <= 0 {
                    Flecs.DeleteEntity(it.world, it.entities[i])
                }
            }
        },
    })

    // Run 5 simulation frames (0.25s each)
    bulletQuery := Flecs.CreateQuery(world, Flecs.QueryDesc{terms = {Flecs.MakeTerm(bulletId)}})
    defer Flecs.DestroyQuery(bulletQuery)

    for frame in 1 ..= 5 {
        Flecs.Progress(world, 0.25)
        p := Flecs.Get(world, player, Position)
        fmt.printf("Frame %d: Player=(%.1f, %.1f), ActiveBullets=%d\n",
            frame, p.x, p.y, Flecs.QueryCount(bulletQuery))
    }

    _ = hpId
    _ = dmgId
}
