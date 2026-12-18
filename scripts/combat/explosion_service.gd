class_name ExplosionService
extends Node3D
## Server: resolves grenade blasts (body parts in range drop to 0, then a shrapnel burst).
## Clients: draw the flash.

const FLASH_LIFETIME := 0.35
const FLASH_COLOR := Color(1.0, 0.6, 0.15, 0.85)
const FRAGMENT_ORIGIN_LIFT := 0.1

@onready var combat_service: CombatService = get_node("/root/GameRoot/CombatService")
@onready var projectile_service: ProjectileService = get_node("/root/GameRoot/World/ProjectileService")
@onready var players: PlayerRegistry = get_node("/root/GameRoot/World/Players")
@onready var bots: Node = get_node_or_null("/root/GameRoot/World/Bots")

var random := RandomNumberGenerator.new()


func _ready() -> void:
	random.randomize()


## Server: the whole explosion. Returns the number of body parts and bots it destroyed.
func explode(center: Vector3, definition: GrenadeDefinition, attacker_peer_id: int) -> int:
	if not multiplayer.is_server() or definition == null or not center.is_finite():
		return 0
	var destroyed := apply_blast(center, definition.blast_radius, attacker_peer_id)
	if definition.fragment_bullet != null and definition.fragment_count > 0:
		projectile_service.spawn_fragment_burst(
			attacker_peer_id,
			definition.fragment_bullet,
			center + Vector3.UP * FRAGMENT_ORIGIN_LIFT,
			definition.fragment_count,
			random.randi()
		)
	explosion_happened.rpc(center, definition.blast_radius)
	if DisplayServer.get_name() != "headless":
		show_explosion(center, definition.blast_radius)
	return destroyed


## Server: drops every player body part in range and line of sight to 0, and kills bots in range.
func apply_blast(center: Vector3, radius: float, attacker_peer_id: int) -> int:
	var blocking_exclusions := collect_actor_rids()
	var hitboxes_in_range: Array[Area3D] = []
	for player in players.get_players():
		for node in player.find_children("*", "Area3D", true, false):
			var hitbox := node as Area3D
			if hitbox == null or not hitbox.is_in_group("player_hitboxes"):
				continue
			var hitbox_center := get_hitbox_center(hitbox)
			if distance_to_hitbox(center, hitbox) > radius:
				continue
			if is_blast_blocked(center, hitbox_center, blocking_exclusions):
				continue
			hitboxes_in_range.append(hitbox)
	var bots_in_range: Array[Node3D] = []
	if bots != null:
		for child in bots.get_children():
			var bot := child as Node3D
			if bot == null or not bot.is_in_group("bots"):
				continue
			var bot_center := bot.global_position + Vector3.UP * 0.9
			if center.distance_to(bot_center) > radius + 0.4:
				continue
			if is_blast_blocked(center, bot_center, blocking_exclusions):
				continue
			bots_in_range.append(bot)
	# Collected first, applied after, so a kill freeing nodes can't disturb the scan.
	var destroyed := 0
	for hitbox in hitboxes_in_range:
		if is_instance_valid(hitbox) and combat_service.destroy_hitbox_body_part(hitbox, attacker_peer_id):
			destroyed += 1
	for bot in bots_in_range:
		if is_instance_valid(bot) and combat_service.kill_actor(bot, attacker_peer_id):
			destroyed += 1
	return destroyed


## Distance from a point to the surface of a hitbox's collision shape (0 when inside).
static func distance_to_hitbox(point: Vector3, hitbox: Area3D) -> float:
	var shape_node := find_collision_shape(hitbox)
	if shape_node == null or shape_node.shape == null:
		return point.distance_to(hitbox.global_position)
	var extent := get_shape_extent(shape_node.shape) * shape_node.global_basis.get_scale().x
	return maxf(point.distance_to(shape_node.global_position) - extent, 0.0)


static func get_hitbox_center(hitbox: Area3D) -> Vector3:
	var shape_node := find_collision_shape(hitbox)
	return shape_node.global_position if shape_node != null else hitbox.global_position


static func find_collision_shape(hitbox: Area3D) -> CollisionShape3D:
	for child in hitbox.get_children():
		if child is CollisionShape3D:
			return child as CollisionShape3D
	return null


## A conservative "radius" for a shape: the blast must reach its inner core, not a far corner.
static func get_shape_extent(shape: Shape3D) -> float:
	if shape is SphereShape3D:
		return (shape as SphereShape3D).radius
	if shape is CapsuleShape3D:
		return (shape as CapsuleShape3D).radius
	if shape is CylinderShape3D:
		return (shape as CylinderShape3D).radius
	if shape is BoxShape3D:
		var size := (shape as BoxShape3D).size
		return minf(size.x, minf(size.y, size.z)) * 0.5
	return 0.0


## True if level geometry sits between the blast and the target. Players and bots never block.
func is_blast_blocked(from: Vector3, to: Vector3, exclusions: Array[RID]) -> bool:
	if from.distance_squared_to(to) < 0.0001:
		return false
	var query := PhysicsRayQueryParameters3D.create(from + Vector3.UP * 0.05, to)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = exclusions
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty()


func collect_actor_rids() -> Array[RID]:
	var rids: Array[RID] = []
	for player in players.get_players():
		var body := player as CollisionObject3D
		if body != null:
			rids.append(body.get_rid())
	if bots != null:
		for child in bots.get_children():
			var bot_bodies: Array[Node] = child.find_children("*", "CollisionObject3D", true, false)
			bot_bodies.append(child)
			for body_node in bot_bodies:
				var body := body_node as CollisionObject3D
				if body != null:
					rids.append(body.get_rid())
	for grenade in get_tree().get_nodes_in_group("grenades"):
		var grenade_body := grenade as CollisionObject3D
		if grenade_body != null:
			rids.append(grenade_body.get_rid())
	return rids


@rpc("authority", "call_remote", "reliable")
func explosion_happened(center: Vector3, radius: float) -> void:
	if not multiplayer.is_server():
		show_explosion(center, radius)


## A short flash: an unshaded orange ball the size of the blast that fades out, plus a light.
func show_explosion(center: Vector3, radius: float) -> void:
	var flash := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	var material := StandardMaterial3D.new()
	material.albedo_color = FLASH_COLOR
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flash.mesh = sphere
	flash.material_override = material
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash.top_level = true
	add_child(flash)
	flash.global_position = center
	var light := OmniLight3D.new()
	light.light_color = FLASH_COLOR
	light.light_energy = 6.0
	light.omni_range = radius * 6.0
	flash.add_child(light)
	var tween := flash.create_tween()
	tween.set_parallel(true)
	tween.tween_property(flash, "scale", Vector3.ONE * 1.6, FLASH_LIFETIME)
	tween.tween_property(material, "albedo_color:a", 0.0, FLASH_LIFETIME)
	tween.tween_property(light, "light_energy", 0.0, FLASH_LIFETIME)
	tween.chain().tween_callback(flash.queue_free)
