# Inventory implementation brief

Branch: `main` (Abyss works straight on main).

## Feature difficulty

**Easy:** preserve current hotbar; ground-item hover name and failed-pickup jump; grey/red/green status indicator; placeholder dimensions.

**Medium:** hotbar-only pickup without merging; ground loot replication; rectangular backpack/loot UI; transform tracking; 90% overlap preview; one editor per loot container; server-state reconciliation.

**Hard:** stable instance IDs and revisions; splitting `ItemContainer` into hotbar + spatial backpack without breaking reload/grenades; non-overlapping spatial layouts; atomic server validation of client-submitted positions/rotations (including two-container moves); multiplayer stale-request handling; spatial auto-sort pickup.

## Terms

- **Definition id** (`item_id` in code today, e.g. `"rifle_ar15"`): which kind of item. Unchanged.
- **Instance id** (`instance_id`, new): one specific item in the world. Server-assigned int from a single counter, never reused. Survives pickup, drop and every move.
- **Count:** how many units one item instance carries (a 60-round ammo box, two frag grenades). An item with a count is still *one* item.
- **Stacking / merging (not in scope):** combining two instances into one, or splitting one into two.

## Fixed design rules

- **Keep the five-slot hotbar; replace the backpack.** Slots 0–4 of today's `ItemContainer` stay a slot-based hotbar. Slots 5+ become a separate spatial backpack. Existing combat/equipment behavior (equip, fire, reload, grenade throw, respawn loadout) must keep working.
- **No merging.** Pickup and moves never combine instances. Existing counts stay: grenades stay `FRAG x2` in one hotbar slot; ammo becomes one backpack item per box with its count. Using ammo or grenades lowers the count; an item whose count reaches 0 is removed.
- **Reload reads both containers.** Ammo is counted and taken across hotbar + backpack (backpack first, as `take_item` does today). A server-side count change in the backpack bumps its revision and syncs to the owner like any accepted layout.
- **Units:** centimetres. Positions are stored as integer millimetres and rotations as integer tenths of a degree, so client and server compare exact values. Initial backpack: 100 cm × 50 cm.
- **Sizes:** `ItemDefinition` gets `@export var size_cm: Vector2 = Vector2(10.0, 10.0)`. Placeholders: rifle 90 × 25, ammo box 10 × 5, grenade 6 × 10.
- **Layout is a side view with gravity.** Only the container's bottom edge bounds the client preview physics; the sides and top don't constrain dragging.
- **Containment:** at least 90% of each item's rotated-rectangle area must lie inside its container; up to 10% may stick out. Area inside = convex polygon clip (Sutherland–Hodgman) of the item rectangle against the container rectangle.
- **Non-overlap:** settled items may not overlap. Check the whole rotated rectangle (including the part outside the container) pairwise with the separating axis test. Tolerance: a penetration depth of up to 1 mm counts as touching, not overlapping.
- **Free rotation.** Collision and containment always use the rotated rectangle.
- **Client pushes, server decides.** The client runs the push preview; once it settles it sends the complete proposed layout. The server validates it against server-owned data.
- **Server keeps the last accepted state** until it accepts a complete new layout. Closing, cancelling, losing access, disconnecting, or any failed/rejected request restores that state on the client. Closing never drops items.
- **Status indicator:**
  - grey: client view equals the last confirmed state.
  - red: a request is pending. On rejection it stays red for 1 s while the layout snaps back, then goes grey.
  - green: last request accepted. Goes grey after 1.5 s or on the next edit.
- **One editor per loot container** (lease, see Stage 3).
- **Failed quick pickup** leaves the loot in the world and makes it jump. No text.
- **Death/respawn:** unchanged from today. Respawn rebuilds the starting loadout (hotbar items in their slots, ammo boxes at fixed backpack positions). Dropping inventory on death is deferred.

## Existing code to change

- `scripts/inventory/item_container.gd`: today one container, slots 0–4 hotbar, 5–16 backpack, with stacking in `add_item`. Split it.
- `scripts/inventory/item_stack.gd`: add `instance_id`.
- `scripts/inventory/loot_service.gd`: today server-only records, nothing replicated or rendered, nothing calls `request_pickup`.
- `scripts/items/item_definition.gd`: `size_cm`; `starting_slot` 5+ means "backpack" today.
- `scripts/player/equipment_controller.gd`: `give_starting_loadout`, slot consumption.
- `scripts/weapons/firearm.gd`: `get_reserve` / `take_reserve` use `count_item` / `take_item`.
- `scripts/weapons/grenade_thrower.gd`: reads hotbar slot counts.
- `scripts/player/player_controller.gd`, `scripts/ui/hotbar.gd`, `scripts/game/game_root.gd`: hotbar binding and input.
- `scenes/player/player.tscn`, `scenes/bot/bot_body.tscn`: both have an `Inventory` node.
- `resources/items/ammo_545.tres`, `ammo_556.tres`: `starting_slot` 5/6.
- Tests: `item_container_test`, `loot_service_test`, `firearm_test` (reload, loot, drop), `grenade_test`, `equipment_test`, `hotbar_test`, `tests/world_fixture.gd`.

Use typed GDScript.

## Three-stage implementation

### Stage 1 — Ground loot and non-merging hotbar pickup

**Implement:**
- Loot records get an `instance_id`. `spawn_loot` assigns one; `drop_slot` keeps the dropped item's id.
- Replicate loot to clients (spawn/remove RPCs plus a full list for late joiners). Render each as a simple cube with the item's `display_name` shown on hover. Don't use physics on clients; `scenes/items/dropped_box.tscn` may be used as the mesh only, with its `RigidBody3D` replaced or frozen.
- Pickup input: aim at loot and press the interact key → `request_pickup(loot_id)`.
- New `ItemContainer.add_to_free_hotbar_slot(stack) -> int` returns the slot or -1. Leave `add_item` as it is (still used by tests and loadout).
- `try_pickup` validates: living player, range, loot exists. Puts the whole item (count, state, instance id) in the first empty hotbar slot, or nothing. No partial pickup; duplicate requests fail because the loot is gone.
- On failure the server sends `loot_jump(loot_id)` to the requester only.

**Check:** equip/fire/reload/grenades unchanged; pickup is server-authoritative; full hotbar and bad requests leave loot intact and make it jump; nothing is lost or duplicated; instance id and state survive pickup and drop. Update `loot_service_test` (partial pickup → all or nothing) and the `firearm_test` loot case.

### Stage 2 — Spatial model and local UI

**Implement:**
- Split storage: `Hotbar` (slot-based, the current `ItemContainer` cut to 5 slots) and `SpatialContainer` (records: `instance_id`, `item_id`, count, state, position mm, rotation ‰°; plus `size_cm` and `revision`). The player gets both; the bot body too.
- Move starting ammo into the backpack at fixed positions; move `count_item` / `take_item` for reload to a helper that covers hotbar + backpack.
- Geometry module (pure functions, unit-tested): rotated rectangle corners, polygon-clip area, SAT overlap with 1 mm tolerance, whole-layout validation.
- Backpack/loot UI: side view, client push preview with settle detection (all bodies below a speed threshold for 0.3 s), only the bottom edge bounded. Preview is kept apart from confirmed state; cancel/close restores confirmed state.
- Backpack syncs to its owner only (full layout + revision on change), like backpack slots today.

**Check:** reload and grenades still work with ammo in the spatial backpack; valid layouts pass and invalid ones fail the geometry tests; cancel/revert matches the last confirmed state.

### Stage 3 — Server-authoritative moves and loot containers

**Implement:**
- `LootContainer`: server-owned `SpatialContainer` at a world position (crate), opened with the interact key within 3.5 m. Spawn a test crate in sandbox mode.
- Edit lease: one editor per loot container. Released on close, disconnect, death, moving beyond 3.5 m, or 60 s without a request.
- Move request (reliable): request id, and for **every** touched container its id, expected revision and full proposed layout. Touched containers can be: own backpack, leased loot container, own hotbar (slot index instead of a position). This covers backpack ↔ loot, backpack ↔ hotbar and loot ↔ hotbar.
- Server validates: ownership/lease, every moved instance is in a touched container, item data taken from server records (never from the client), revisions match, 90% containment, pairwise non-overlap, hotbar slot free. All touched containers commit together or none does; each bumps its revision.
- Idempotency: server remembers the last 32 request ids and results per peer; a retry gets the same answer without re-applying.
- Reply accepted/rejected with the confirmed layouts; client reconciles and drives the status indicator.
- Explicit drop from the backpack or hotbar → `LootService` ground loot (keeps the instance id). No drops on close.

**Check:** stale, retried and unauthorized requests can't duplicate, erase or move items; accepted and rejected results reconcile; instance id and state survive every transfer; the lease blocks a second editor and is released in every listed case.

**As built:**
- The hotbar has no revision: a move that touches it must place every item the hotbar holds right now, so a hotbar that changed since (a grenade thrown) makes the move fail instead.
- Starting hotbar items get server instance ids; the owner fetches them (and the backpack) once their player exists on their side.
- Drops: let go of an item outside the inventory window.
- On a refused move the server resends the player's hotbar, backpack and open crate.

## Deferred

Stacking/merging and splitting, spatial auto-sort pickup, concurrent container editing, real definition-driven sizes, equipment-slot redesign, persistence, irregular shapes, dropping inventory on death.

## Equipment slots (as built, after stage 3)

- The five hotbar slots became typed equipment slots: main gun 1, main gun 2, pistol, body armor, helmet (`ItemContainer.SLOT_KINDS`). An item's `equip_slot` says where it fits; the server refuses anything else. No item uses armor or helmet yet.
- The hotbar is the first three slots and shows only the filled ones (keys 1-3).
- Grenades stay in the backpack. Keys 4 and 5 draw a frag or a smoke (`ItemContainer.QUICK_ITEMS`); after the last one the previous gun comes back out.
- Pickups and purchases go to the first free slot they fit, else the backpack.
- Letting go of an item over an equipment slot puts anything it pushed on the way back in place.
