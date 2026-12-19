class_name WeaponDefinition
extends Resource
## How a gun fires, cycles and reloads. Ballistics live on the bullet; ammo is an inventory item.
## A new gun archetype (pump shotgun, bolt-action, burst rifle) is a new .tres of this, no code.

enum FireMode {
	## One shot per click.
	SEMI_AUTO,
	## Fires while the trigger is held.
	AUTOMATIC,
	## One click fires `burst_count` shots at fire_rate_rpm.
	BURST,
}
enum Action {
	## Each shot chambers the next round by itself (rifles, pistols, SMGs).
	AUTOLOADING,
	## After each shot the action is worked for `cycle_time` before the next round is chambered
	## (pump shotguns, bolt-actions).
	MANUAL,
}
enum Feed {
	## A detachable magazine: one timed reload (`reload_time`) tops it up from the inventory.
	MAGAZINE,
	## Loaded one round at a time (`per_round_reload_time` each); firing interrupts the reload.
	INTERNAL,
}

@export_group("Firing")
@export_range(1.0, 1200.0, 1.0) var fire_rate_rpm: float = 600.0
@export var fire_mode: FireMode = FireMode.SEMI_AUTO
@export_range(2, 10) var burst_count: int = 3
@export var action: Action = Action.AUTOLOADING
## Seconds to work the action after a shot (MANUAL only).
@export_range(0.0, 5.0, 0.01, "suffix:s") var cycle_time: float = 0.0
## Projectiles per round: 1 for bullets, 8-12 for buckshot. One round is used per shot.
@export_range(1, 32) var projectiles_per_shot: int = 1
## Cone half-angle each projectile can stray from the aim, from the hip and aiming down sights.
@export_range(0.0, 30.0, 0.05, "degrees") var spread_degrees: float = 0.0
@export_range(0.0, 30.0, 0.05, "degrees") var ads_spread_degrees: float = 0.0

@export_group("Ammo")
## The ammo item (an ItemDefinition of kind AMMO) this gun loads from the inventory.
@export var ammo_item_id: String = ""
## Fallback ballistics when the ammo item has none (and for tests without ammo items).
@export var bullet: BulletDefinition
@export var feed: Feed = Feed.MAGAZINE
@export_range(1, 200) var magazine_capacity: int = 30
## Seconds for a full MAGAZINE reload.
@export_range(0.0, 10.0, 0.05, "suffix:s") var reload_time: float = 2.0
## Seconds per round for an INTERNAL feed.
@export_range(0.0, 5.0, 0.05, "suffix:s") var per_round_reload_time: float = 0.5

@export_group("Handling")
@export_range(0.0, 20.0, 0.05, "degrees") var vertical_recoil_degrees: float = 1.2
@export_range(0.0, 20.0, 0.05, "degrees") var horizontal_recoil_degrees: float = 0.4
## Camera field of view while aiming down sights; 0 keeps the player's default.
@export_range(0.0, 100.0, 1.0) var ads_fov: float = 0.0
## Aiming down sights, the bullet meets the line from the eye over the front sight at this
## distance (bullet drop included). Closer or farther it lands a few centimetres low.
@export_range(5.0, 500.0, 1.0, "suffix:m") var sight_zero_distance: float = 25.0


func get_shot_interval_msec() -> float:
	return 60000.0 / maxf(fire_rate_rpm, 1.0)


## The bullet a round of `ammo_id` fires: the ammo item's BulletDefinition, else `bullet`.
func get_bullet_for(ammo_id: String) -> BulletDefinition:
	var ammo := ItemRegistry.get_item(ammo_id) if not ammo_id.is_empty() else null
	if ammo != null and ammo.data is BulletDefinition:
		return ammo.data as BulletDefinition
	return bullet
