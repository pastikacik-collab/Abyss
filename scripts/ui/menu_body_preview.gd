class_name MenuBodyPreview
extends TextureRect
## The player's body holding a rifle, drawn in its own little 3D world for the start screen.
## Takes the body straight out of the player scene, so it always looks like the one in the game.

const PLAYER_SCENE_PATH := "res://scenes/player/player.tscn"
const RIFLE_SCENE_PATH := "res://scenes/weapons/rifle_ak74m.tscn"
const SKELETON_PATH := ^"Armature/Skeleton3D"
## Meshes that wear the player's colour (as in PlayerController.paint), under the skeleton.
const PAINTED_MESHES: Array[NodePath] = [
	^"Torso", ^"head_bone/HeadVisual", ^"left_hand_bone/left_hand", ^"right_hand_bone/right_hand",
]
const BODY_YAW_DEGREES := 25.0

var viewport: SubViewport
var body: Node3D


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	texture = viewport.get_texture()
	add_lights()
	body = create_body()
	body.rotation_degrees.y = BODY_YAW_DEGREES
	viewport.add_child(body)
	(body.get_node("AnimationTree") as AnimationTree).active = true
	var camera := Camera3D.new()
	camera.fov = 35.0
	viewport.add_child(camera)
	# The body faces -Z.
	camera.look_at_from_position(Vector3(0.0, 1.5, -4.8), Vector3(0.0, 1.2, 0.0))
	camera.current = true
	resized.connect(fit_viewport)
	get_viewport().size_changed.connect(fit_viewport)
	fit_viewport()


## Renders at the window's real pixels; the UI itself is laid out at a fixed size and scaled up.
func fit_viewport() -> void:
	var pixels := size * get_viewport().get_screen_transform().get_scale()
	viewport.size = Vector2i(pixels.max(Vector2(2.0, 2.0)))


## The player scene without its controller, hitboxes and camera. The player itself never enters the
## tree, so none of its scripts run.
static func create_body() -> Node3D:
	var player := (load(PLAYER_SCENE_PATH) as PackedScene).instantiate()
	var torso := player.get_node("Torso") as Node3D
	player.remove_child(torso)
	player.free()
	for type in ["Area3D", "Camera3D"]:
		for node in torso.find_children("*", type, true, false):
			node.free()
	var skeleton := torso.get_node(SKELETON_PATH) as Skeleton3D
	var material := StandardMaterial3D.new()
	material.albedo_color = PlayerRegistry.PLAYER_COLORS[0]
	for path in PAINTED_MESHES:
		(skeleton.get_node(path) as MeshInstance3D).material_override = material
	add_rifle(skeleton.get_node(^"left_hand_bone/Weapon") as Node3D)
	return torso


## Only the gun's model: the Firearm script needs a match around it.
static func add_rifle(grip_mount: Node3D) -> void:
	var rifle := (load(RIFLE_SCENE_PATH) as PackedScene).instantiate() as Node3D
	var model := rifle.get_node("Model") as Node3D
	rifle.remove_child(model)
	model.transform = rifle.transform * model.transform
	rifle.free()
	grip_mount.add_child(model)


func add_lights() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.6, 0.7, 0.8)
	environment.ambient_light_energy = 0.45
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	viewport.add_child(world_environment)
	add_light(Vector3(-35.0, 150.0, 0.0), Color(1.0, 0.92, 0.8), 1.3, true)
	# From behind, so the body stands out from the dark background.
	add_light(Vector3(-20.0, -40.0, 0.0), Color(0.3, 0.9, 0.85), 1.2, false)


func add_light(angles_degrees: Vector3, color: Color, energy: float, casts_shadow: bool) -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = angles_degrees
	light.light_color = color
	light.light_energy = energy
	light.shadow_enabled = casts_shadow
	viewport.add_child(light)
