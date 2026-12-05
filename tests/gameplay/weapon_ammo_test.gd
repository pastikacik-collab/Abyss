extends SceneTree

const BULLET_DEFINITION_SCRIPT := preload("res://scripts/weapons/bullet_definition.gd")
const WEAPON_DEFINITION_SCRIPT := preload("res://scripts/weapons/weapon_definition.gd")
const WEAPON_CONTROLLER_SCRIPT := preload("res://scripts/weapons/weapon_controller.gd")


func _initialize() -> void:
	root.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	var bullet_definition := BULLET_DEFINITION_SCRIPT.new() as BulletDefinition
	var weapon_definition := WEAPON_DEFINITION_SCRIPT.new() as WeaponDefinition
	weapon_definition.fire_rate_rpm = 600.0
	weapon_definition.magazine_capacity = 2
	weapon_definition.starting_reserve_magazines = 1
	weapon_definition.bullet = bullet_definition
	var weapon := WEAPON_CONTROLLER_SCRIPT.new() as WeaponController
	weapon.definition = weapon_definition
	root.add_child(weapon)

	assert(weapon.initialize_starter_loadout())
	assert(weapon.chambered_round != null)
	assert(weapon.loaded_magazine.get_round_count() == 1)
	assert(weapon.fire(1000) != null)
	assert(weapon.chambered_round != null)
	assert(weapon.fire(1050) == null)
	assert(weapon.fire(1100) != null)
	assert(weapon.chambered_round == null)
	assert(weapon.reload())
	assert(weapon.chambered_round != null)
	assert(weapon.loaded_magazine.get_round_count() == 1)
	print("Weapon ammo rules passed.")
	quit()
