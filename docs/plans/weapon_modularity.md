# Weapon, equip and inventory modularity: evaluation and plan

Goal: adding a pistol, shotgun, bolt-action or SMG should mean **new resources, a model scene
and maybe animations**. It should not mean edits to `player_controller.gd`, `player.tscn` or
hard-coded item ids.

Status: phases 1-4 built. Phases 1 and 2 merged in PR #3; phases 3 and 4 are on
`feat/firearm-mechanics`. Phases 5 and 6 are not started. Differences from the plan are noted
under each phase as "Built:".

---

## 1. How it works today

| Piece | File | Role |
|---|---|---|
| `WeaponDefinition` | `scripts/weapons/weapon_definition.gd` | Fire rate, fire mode (SEMI/AUTO), magazine size, reserve mags, recoil, bullet |
| `BulletDefinition` / `BulletInstance` | `scripts/weapons/bullet_*.gd` | Ballistics per cartridge; each fired round is its own instance |
| `WeaponMagazine` | `scripts/weapons/weapon_magazine.gd` | Real magazine holding individual rounds |
| `Weapon` | `scripts/weapons/weapon.gd` (410 lines) | Held gun node: ammo, chamber, fire (server + client prediction), reload, audio, brass, recoil request |
| `ProjectileService` | `scripts/weapons/projectile_service.gd` | Server-simulated bullets, ricochets, predicted visuals, fragment bursts |
| `HotbarComponent` | `scripts/inventory/hotbar_component.gd` | 5 slots of `item_id` + count, selected slot |
| `ItemCatalog` | `scripts/inventory/item_catalog.gd` | Hard-coded consts: item id → display name, stackable list |
| `InventoryComponent` | `scripts/inventory/inventory_component.gd` | Server dictionary `item_id → count`, written by `LootService` |
| `PlayerController` | `scripts/player/player_controller.gd` | Owns the one held weapon, decides equip, routes fire/reload/ADS input, plays reload/recoil anims |
| `GrenadeThrower` | `scripts/weapons/grenade_thrower.gd` | Own input and state for grenades, chosen by `item_id` on its definitions |

## 2. Evaluation

### What is already solid (keep it)
- **Data and behaviour are split.** Tuning lives in resources (`WeaponDefinition`, `BulletDefinition`), not in code. Rounds are real objects, which gives mixed ammo and tracers later almost for free.
- **The server decides every shot.** It checks the shooter, aim, muzzle distance, cadence and ammo. The client predicts and the server can reject. This is the hard part, and it holds up.
- **`ProjectileService` is generic.** It handles any bullet definition, including gravity, ricochets and range. Its seeded, deterministic `spawn_fragment_burst` already does what shotgun pellets need.
- **Grenades already show the target pattern.** A definition carries its `item_id`, scene, hand mesh and starting slot, and the thrower picks the definition for the selected hotbar item. Guns should follow the same pattern.
- **Weapon logic has decent test coverage** (`weapon_ammo_test`, `combat_service_test`, `projectile_physics_test`).

### What blocks adding guns (ranked by how much it hurts)

1. **The player has exactly one gun, wired in by hand.**
   - `player.tscn` instances `rifle_ar15.tscn` under `left_hand_bone/Weapon`.
   - `_ready` takes the first `Weapon` child as `held_weapon` and puts `RIFLE_AR15` in slot 1 (`player_controller.gd:82-89`).
   - Equipping is `selected item == ItemCatalog.RIFLE_AR15` (`player_controller.gd:269`).
   - A pistol today means editing the player scene and the controller, and both guns would sit in the hand at once.
2. **Item ids are code constants with no data behind them.** `ItemCatalog` only knows names and stackability. Nothing maps an id to its definition, scene, icon, slot rules or max stack. Each new item means editing code in several places.
3. **There is no common "equippable" interface, so input routing grows with each item type.**
   - The controller hard-codes the gun's fire, reload and ADS handling.
   - Grenades read the mouse themselves through `handle_local_input()`.
   - Right click means ADS or wind-up depending on ad-hoc `weapon_equipped` checks.
   - Each new kind (melee, deployables, a bolt cycle) would add another branch to the controller.
4. **Ammo state lives on the scene node, not on the item.**
   - Magazines and the chamber are fields of the `Weapon` node, and reserves are generated from the definition (`starting_reserve_magazines`).
   - Dropping, picking up or swapping a gun can't carry its loaded magazine.
   - Ammo isn't an item at all, so you can't loot 9 mm.
   - Two guns means two permanently alive nodes just to keep their ammo.
5. **The firing model covers only a semi-auto or automatic magazine rifle.**
   - One projectile per trigger pull.
   - No spread or accuracy model: the direction is the muzzle's forward axis, so animation decides accuracy.
   - No burst mode.
   - No manual action: a bolt or pump with a cycle time, which can't fire while cycling.
   - Reload is an instant magazine swap with an animation on top. There's no reload time, no single-shell loading (shotgun, bolt-action), and no interrupting a reload.
   - Shotguns, bolt-actions and pistols all need at least one of these.
6. **Presentation is hard-coded for the rifle.**
   - AnimationTree nodes are named `rifle_reload` and `rifle_recoil`, and `ads` is one pose.
   - ADS FOV is a player export, not per weapon.
   - The grip and hold offset are baked into the model scene.
   - There's no ammo counter on the HUD.
7. **Two inventories that don't talk to each other.**
   - `LootService` writes into `InventoryComponent`.
   - The hotbar is a separate array, and nothing moves items between them.
   - Expansion needs one item container model.
8. **Smaller items:**
   - `Weapon` is 410 lines mixing ammo, networking, audio and brass, so it will grow with every archetype.
   - Its RPCs rely on the node path, so dynamically spawned guns need names that match on every peer.

**Verdict:** the core is robust: server-authoritative fire, prediction, ballistics and data-driven tuning. It isn't modular yet. The equip and inventory layer assumes one gun, and the fire and reload logic assumes one gun type. Fix both before adding guns. Otherwise each new gun adds special cases to the player controller.

## 3. Target structure

```
ItemDefinition (Resource, one .tres per item)        resources/items/*.tres
  id, display_name, icon, max_stack, kind (WEAPON / THROWABLE / AMMO / ...)
  equip_scene: PackedScene      # what is held when selected (null = not equippable)
  data: Resource                # WeaponDefinition / GrenadeDefinition / AmmoDefinition

ItemRegistry (autoload)                              scripts/items/item_registry.gd
  loads resources/items/, get(id) -> ItemDefinition; replaces ItemCatalog consts

ItemStack (RefCounted)                               scripts/items/item_stack.gd
  item_id, count, state: Dictionary   # e.g. {"chambered": true, "magazine": [...]} for guns

Container (one model for hotbar and backpack)        scripts/inventory/item_container.gd
  slots: Array[ItemStack]; add/remove/move/split; server-owned; snapshot sync to owner

EquipmentController (player child)                   scripts/player/equipment_controller.gd
  watches the selected hotbar slot; instances that item's equip_scene into the hand holder
  (named by slot, identical on every peer); frees the old one; routes input to it

Equippable (base class for held things)              scripts/items/equippable.gd
  equip(stack) / unequip() -> writes its state back to the stack
  primary_pressed/released, secondary_pressed/released, reload_pressed (owner client)
  get_hud_state() -> Dictionary  (ammo text, charge bar, ...)
  ads_fov, hold_animation_set

Firearm extends Equippable (today's Weapon, split)   scripts/weapons/firearm.gd
  uses FireModule + FeedModule chosen by WeaponDefinition:
  FireMode: SEMI / AUTO / BURST(n)      Action: SELF_LOADING / MANUAL(cycle_time)
  Feed: MAGAZINE(reload_time) / INTERNAL_SINGLE(per_round_time, interruptible)
  projectiles_per_shot, spread_deg, ads_spread_deg -> seeded directions (like fragments)

GrenadeEquippable extends Equippable (today's GrenadeThrower logic)
```

What each archetype becomes, as data only:

| Gun | Fire | Action | Feed | Pellets | Notes |
|---|---|---|---|---|---|
| AR-15 | AUTO/SEMI | self-loading | magazine 30, 2.2 s | 1 | today's rifle |
| Pistol | SEMI | self-loading | magazine 15, 1.6 s | 1 | `Pistol_01` asset exists |
| SMG | AUTO | self-loading | magazine 30, 2.0 s | 1 | `SMG_01` asset exists |
| Pump shotgun | SEMI | manual 0.6 s | internal 6, 0.5 s/shell | 8 | spread 4 degrees |
| Bolt-action | SEMI | manual 1.1 s | internal 5, 0.6 s/round | 1 | high damage bullet, ADS FOV 30 |

## 4. Plan (phased; each phase ships with tests and leaves the game playable)

### Phase 1: item data (small, no behaviour change)
- Add `ItemDefinition` and the `ItemRegistry` autoload. Create `.tres` files for `rifle_ar15`, `grenade_frag` and `grenade_smoke`.
- Make `ItemCatalog` a thin wrapper over the registry, so existing calls keep working, then remove the hard-coded consts.
- Grenade definitions are reached through their item and drop their own `item_id`.
- **Done when:** a new item shows in the hotbar from a `.tres` file alone, and every test passes.

### Phase 2: equip pipeline (the key unlock)
- Add the `Equippable` base and the `EquipmentController`.
- The hand holder in `player.tscn` becomes empty. The controller instances the selected item's `equip_scene` with a slot-based name, so weapon RPC paths match on every peer.
- Move fire, reload and ADS input out of `player_controller.gd` into the controller, and through it to the equippable:
  - primary = left click
  - secondary = right click (ADS on guns, wind-up on grenades)
  - reload = R
- The player controller keeps only movement, aim, recoil offsets and animation playback.
- Turn `GrenadeThrower` into a `GrenadeEquippable`.
- Replace `weapon_equipped` with `equipment.get_current() is Firearm`.
- **Done when:** the AR-15 and grenades behave exactly as now, and the controller has no `RIFLE_AR15`, `held_weapon` or `grenade_thrower` references.

### Phase 3: firearm mechanics (what the new guns need)
- Split `weapon.gd` into a `Firearm` plus small modules:
  - fire-mode / cadence
  - action (manual cycle)
  - feed (magazine / internal)
  - presentation (audio, brass, muzzle flash)
- Add the new `WeaponDefinition` fields: `projectiles_per_shot`, `spread_degrees`, `ads_spread_degrees`, `burst_count`, `action`, `cycle_time`, `feed`, `reload_time`, `per_round_reload_time`, `ads_fov`.
- **Spread and pellets:**
  - Directions are seeded from `(peer_id, shot_id, pellet_index)` and generated the same way on client and server, like `generate_fragment_directions`.
  - The prediction keeps one `shot_id` with a pellet index, and `reject_client_shot` drops all of that shot's pellets.
- **Reload becomes a timed, server-run state** (`IDLE`, `RELOADING`, `CYCLING`):
  - Firing interrupts a single-round reload.
  - Switching weapons cancels a reload.
  - The HUD and animations follow the state.
- **Done when:** a test pump shotgun and bolt-action, built as resources only, pass tests covering pellet count, deterministic spread, cycle blocking and per-shell reload, plus the existing rifle tests.

- **Built:** `Weapon` is renamed `Firearm`. One `FirearmMechanism` holds the chamber, magazine,
  cadence, cycling and reload timers, and runs on both the server and the owner's prediction
  instead of separate modules. Fire modes are semi, auto and burst. `starting_reserve_magazines`
  is gone (ammo is an item now). Reload sounds play once at the start, even for shell-by-shell
  reloads. Tests: `firearm_test.gd`.

### Phase 4: item state and ammo as items
- Each hotbar or backpack entry becomes an `ItemStack`. The `Firearm` reads its magazine and chamber from `stack.state` on equip and writes them back on unequip, so a gun keeps its ammo when swapped, dropped or picked up.
- Add `AmmoDefinition` items, one per `BulletDefinition`, as stackable items. Reloading pulls rounds from the container instead of generated magazines. Starting loadouts become data: a list of `ItemStack`s per spawn.
- Merge `InventoryComponent` and `HotbarComponent` into one `ItemContainer` model: a backpack container plus the hotbar as its first N slots. Point `LootService` at it.
- **Done when:**
  - Picking up and dropping a gun keeps its rounds.
  - Looted ammo can be reloaded.
  - Inventory changes sync to the owner.

- **Built:** `ItemContainer` (the player's `Inventory` node) replaces both `HotbarComponent` and
  `InventoryComponent`: 17 slots, of which slots 0-4 are the hotbar. A slot keeps the item id, a
  count and a state Dictionary; `ItemStack` is that triple as a value. Ammo items are
  `ItemDefinition`s of kind AMMO with a `BulletDefinition` as data (`ammo_556`, with 60 rounds in
  backpack slot 5 at spawn). There is no separate `AmmoDefinition` class. A magazine reload tops up
  from loose rounds; there are no separate magazine items. `LootService` has `drop_slot` /
  `request_drop`, but there is no drop key or loot model in the world yet. Tests:
  `item_container_test.gd`, `firearm_test.gd`, `loot_service_test.gd`.

### Phase 5: presentation
- **Per-weapon animation set:** an `AnimationLibrary` per hold type (rifle, pistol, shotgun), selected by the item. Rename the AnimationTree nodes to `reload` and `recoil`, fed by the current library.
- **Grip:** a per-weapon hold offset (`hand_offset: Transform3D`) and, optionally, two-hand IK.
- **HUD:** an ammo counter from `Equippable.get_hud_state()`. The charge bar moves to the same channel.

### Phase 6: content
- Add the pistol, SMG and shotgun from `assets/RetroWeaponsPack`, plus a bolt-action. Each one is an item `.tres`, a weapon `.tres`, a bullet `.tres`, a model scene with `muzzle` and `ejection_port`, and audio.
- Add one gameplay test per archetype.

## 5. Order, size and risk

| Phase | Size | Risk | Can a new gun be added after it? |
|---|---|---|---|
| 1 Item data | S | low | no |
| 2 Equip pipeline | M-L | **medium**: touches input and networking | yes, a second rifle-like gun |
| 3 Firearm mechanics | M | medium: prediction for pellets | yes, shotgun and bolt-action |
| 4 Item state and ammo | M-L | medium: container sync | gun swapping and looting work properly |
| 5 Presentation | M | low (code), the art takes the time | guns look and animate correctly |
| 6 Content | S per gun | low | — |

**Recommendation:** do phases 1 and 2 first, together, before any new gun. Phase 2 removes the
hard-coded paths that every later gun would otherwise add to. Phase 3 comes next, because it's what
makes shotguns and bolt-actions possible at all. Phases 4 and 5 can come once the loot loop needs
them.

Risks to watch:
- **RPC paths:** dynamically spawned equippables must have the same node path on every peer. Name
  them by slot, never by instance id.
- **Late joiners and respawns:** the `EquipmentController` must rebuild the held item from the
  replicated selected slot (`replicate_state` already sends it).
- **Prediction:** keep the server cadence and the client cadence in one shared function per
  module, so they can't drift.
