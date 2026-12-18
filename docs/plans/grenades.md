# Grenades: plan

Branch: `feat/grenades` (from `main` at `ce9748f`).

Goal: a frag grenade that lives in the hotbar. You pull the pin, throw it, and when it
explodes it destroys every body part inside a 1 m blast radius and throws out shrapnel
fragments that behave like bullets.

Everything that changes the game runs on the server, like shooting does today. Clients
only send requests and draw what the server reports.

## How it plays

1. Slot 2 holds frag grenades, shown as `FRAG x2`. Pressing 2 holsters the rifle and
   shows a grenade in the hand.
2. **Hold left click** to pull the pin. The fuse starts now (default 3.5 s), so holding
   on "cooks" it. Releasing left click throws it.
3. Right click while the pin is out puts the pin back and cancels the throw.
4. If you hold it past the fuse, it goes off in your hand.
5. The grenade flies in an arc, bounces and rolls, then goes off when the fuse ends.
6. The explosion destroys every body part within 1 m that it can see (a wall in the way
   blocks it), then sends out about 40 fragments in all directions. Fragments use the
   same flight, hit and kill rules as rifle bullets.
7. The thrower gets the kill, including when it's their own grenade (self-kills count
   as a death only).
8. Once a slot runs out of grenades it's empty, and you can't throw from it.

## Building blocks

| Piece | What it is |
| --- | --- |
| `scripts/inventory/item_catalog.gd` | Add `GRENADE_FRAG` with the display name "Frag". |
| `HotbarComponent` | Add a count per slot (`slot_counts`) and `consume_selected()`. The UI shows `x2` under the name. |
| `resources/weapons/frag_grenade.tres` (`GrenadeDefinition`) | Fuse time, throw speed, blast radius (1.0 m), fragment count, and a shrapnel `BulletDefinition`. |
| `resources/weapons/shrapnel.tres` | `BulletDefinition`: about 20 damage, high speed, short range (about 15 m), no ricochet. |
| `scripts/weapons/grenade_thrower.gd` (on the player) | Pin state and fuse timer. Client: `request_pull_pin`, `request_throw(yaw, pitch)` and `request_cancel` RPCs to the server, with the same sender check as `request_fire`. Server: checks the slot and count, owns the fuse, and spawns the thrown grenade. |
| `scenes/weapons/frag_grenade.tscn` | A `RigidBody3D` with a green sphere mesh, simulated only on the server. Spawned under `World/Grenades` by a `MultiplayerSpawner`; the grenade sends its position and rotation to clients by RPC at 20 Hz, like players do. |
| `scripts/combat/explosion_service.gd` (new node under GameRoot) | Server: `explode(position, definition, attacker_peer_id)` finds hitboxes in range, destroys the parts it can see, and fires the fragments. Clients: an `explosion_happened` RPC plays the flash, particles and sound. |
| `CombatService.destroy_hitbox_body_part(hitbox)` | No new health logic: applies the part's remaining health as normal body-part damage, so it drops to 0 and the existing down and elimination rules apply. |
| `CombatService` | Split out `apply_hitbox_damage(hitbox, amount, attacker)` from `apply_projectile_hit`, so bullets and the blast share one kill path and still count one kill per death. |
| `ProjectileService.spawn_fragment_burst(...)` | Creates every fragment on the server, but sends clients **one** RPC (centre, seed, count) instead of 40 `projectile_fired` calls. Clients rebuild the same directions from the seed to draw them. Hits stay on the server. |

## Blast check (server)

1. Run a sphere `ShapeCast3D` or `intersect_shape` with radius 1.0 at the blast centre,
   with `collide_with_areas` on, over the `player_hitboxes` areas, plus bots.
2. For each hitbox, cast a ray from the centre (raised 0.1 m) to the hitbox. If the
   world blocks it first, skip that hitbox.
3. For each body part hit, call `CombatService.destroy_hitbox_body_part`. Bots take damage equal to their
   maximum health.
4. Group the parts by player first, so one player who loses several parts still counts
   as a single kill.

## Networking and safety

- The server decides when a throw is allowed: the right slot is selected, the player is
  alive, they have a grenade left, and a short cooldown has passed. A client can't make
  the fuse longer, choose where the blast happens, or throw more grenades than it has.
- Clients only send their aim. The server uses its own position for the hand and checks
  the aim angles are real numbers.
- `World/Grenades` follows the same despawn rule as bodies: the server frees the
  grenade when it explodes, and the spawner removes it on clients.
- Limit live grenades and fragments: `MAX_ACTIVE_PROJECTILES` (512) already caps
  fragments, so fragments are left out rather than over-filling it.

## Tests (`tests/gameplay/grenade_test.gd`)

- Hotbar counts: adding, using and running out of grenades. The UI shows the count.
- Pull the pin, then throw: the server spawns one grenade and the count drops by 1. A
  throw from the wrong peer is ignored, and so is a throw from an empty slot.
- Cancel: putting the pin back doesn't use a grenade.
- Cooking past the fuse: it goes off at the thrower's position.
- Blast: a part 0.8 m away is destroyed, a part 1.2 m away isn't, and a wall blocks it.
- One kill per death when the blast and several fragments hit the same player.
- A fragment burst makes N projectiles on the server and sends one RPC.
- Self-kill: counts a death and no kill.

## Order of work

1. Data: `ItemCatalog`, hotbar counts, `GrenadeDefinition`, `shrapnel.tres`, plus tests.
2. `CombatService.apply_hitbox_damage` refactor and `destroy_hitbox_body_part`, plus tests.
   Existing tests must still pass.
3. `ExplosionService`: blast check and fragment burst, plus tests.
4. `GrenadeThrower` and the thrown grenade scene with its spawner and synchronizer.
5. Local feel: grenade in hand, throw animation (a simple keyframe tween), explosion
   effect and sound (placeholder until there's a real asset).
6. Live check with two clients: throw, kill, self-kill and cancel.

## Choices made

- Fuse: starts when you pull the pin (cooking), 3.5 s. The other option is that the fuse
  only starts when you throw.
- A destroyed head or torso puts the player down through the normal health rules, rather
  than eliminating them outright.
- 2 grenades at spawn, in slot 2.
- About 40 fragments at about 20 damage each, out to about 15 m.
