class_name ParticleEffects
extends RefCounted
## One-shot visual effects built from GPUParticles3D. Cosmetic only: never spawned on a headless
## server. Each effect is a top-level Node3D that frees itself once its particles have finished.

enum ImpactKind { SURFACE, FLESH }

const SPARK_COLOR := Color(1.0, 0.78, 0.35)
const FIRE_COLOR := Color(1.0, 0.55, 0.15)
const SMOKE_COLOR := Color(0.22, 0.21, 0.2)
const DIRT_COLOR := Color(0.2, 0.14, 0.08)
const DUST_COLOR := Color(0.42, 0.37, 0.3)
const BLOOD_COLOR := Color(0.55, 0.0, 0.0)

static var soft_dot_texture: Texture2D


static func can_show() -> bool:
	return DisplayServer.get_name() != "headless"


## Grenade blast: fireball, sparks, flying dirt and a rising smoke cloud.
static func spawn_explosion(parent: Node, center: Vector3, radius: float) -> Node3D:
	if not can_show() or parent == null:
		return null
	var holder := create_holder(parent, center, Vector3.UP, 4.0)
	var size := maxf(radius, 0.25)
	holder.add_child(create_burst({
		"name": "Fireball", "amount": 28, "lifetime": 0.5,
		"velocity": Vector2(1.5, 4.5) * size, "spread": 180.0,
		"emission_radius": 0.35 * size, "quad": 1.3 * size,
		"scale_curve": [0.6, 1.0, 1.3], "colors": fade(FIRE_COLOR, 1.0),
		"unshaded": true, "damping": 4.0
	}))
	holder.add_child(create_burst({
		"name": "Sparks", "amount": 70, "lifetime": 0.7,
		"velocity": Vector2(7.0, 16.0), "spread": 180.0, "direction": Vector3.UP,
		"gravity": Vector3(0.0, -9.8, 0.0), "quad": 0.035,
		"scale_curve": [1.0, 0.8, 0.0], "colors": fade(SPARK_COLOR, 1.0),
		"unshaded": true, "damping": 1.5, "stretch": true
	}))
	holder.add_child(create_burst({
		"name": "Dirt", "amount": 48, "lifetime": 1.3,
		"velocity": Vector2(3.0, 8.0), "spread": 40.0, "direction": Vector3.UP,
		"gravity": Vector3(0.0, -12.0, 0.0), "quad": 0.13,
		"scale_curve": [1.0, 1.0, 0.6], "colors": fade(DIRT_COLOR, 1.0),
		"damping": 0.5
	}))
	holder.add_child(create_burst({
		"name": "Smoke", "amount": 26, "lifetime": 3.0,
		"velocity": Vector2(0.4, 1.8) * size, "spread": 180.0,
		"emission_radius": 0.4 * size, "gravity": Vector3(0.0, 0.7, 0.0),
		"quad": 1.0 * size, "scale_curve": [0.5, 1.6, 2.6],
		"colors": fade(SMOKE_COLOR, 0.65), "damping": 1.2, "explosiveness": 0.85
	}))
	return holder


## Bullet or fragment hit. `normal` points out of the surface that was hit.
static func spawn_impact(parent: Node, point: Vector3, normal: Vector3, kind: int) -> Node3D:
	if not can_show() or parent == null:
		return null
	var holder := create_holder(parent, point, normal, 1.0)
	if kind == ImpactKind.FLESH:
		holder.add_child(create_burst({
			"name": "BloodMist", "amount": 14, "lifetime": 0.5,
			"velocity": Vector2(0.8, 2.5), "spread": 45.0, "direction": Vector3.UP,
			"quad": 0.2, "scale_curve": [0.6, 1.2, 1.6], "colors": fade(BLOOD_COLOR, 1.0),
			"damping": 3.0
		}))
		holder.add_child(create_burst({
			"name": "BloodDrops", "amount": 6, "lifetime": 0.6,
			"velocity": Vector2(1.5, 3.5), "spread": 35.0, "direction": Vector3.UP,
			"gravity": Vector3(0.0, -9.8, 0.0), "quad": 0.05,
			"scale_curve": [1.0, 1.0, 0.5], "colors": fade(BLOOD_COLOR, 1.0)
		}))
	else:
		holder.add_child(create_burst({
			"name": "Sparks", "amount": 8, "lifetime": 0.25,
			"velocity": Vector2(3.0, 7.0), "spread": 35.0, "direction": Vector3.UP,
			"gravity": Vector3(0.0, -9.8, 0.0), "quad": 0.02,
			"scale_curve": [1.0, 0.7, 0.0], "colors": fade(SPARK_COLOR, 1.0),
			"unshaded": true, "stretch": true
		}))
		holder.add_child(create_burst({
			"name": "Dust", "amount": 9, "lifetime": 0.9,
			"velocity": Vector2(0.4, 1.4), "spread": 50.0, "direction": Vector3.UP,
			"gravity": Vector3(0.0, -0.6, 0.0), "quad": 0.2,
			"scale_curve": [0.4, 1.0, 1.6], "colors": fade(DUST_COLOR, 0.75),
			"damping": 2.0
		}))
	return holder


## A top-level node at `point` whose +Y axis points along `up_direction`, freed after `lifetime`.
static func create_holder(parent: Node, point: Vector3, up_direction: Vector3, lifetime: float) -> Node3D:
	var holder := Node3D.new()
	holder.name = "ParticleEffect"
	holder.top_level = true
	parent.add_child(holder)
	holder.global_transform = Transform3D(basis_with_up(up_direction), point)
	if holder.is_inside_tree():
		holder.get_tree().create_timer(lifetime).timeout.connect(holder.queue_free)
	return holder


static func basis_with_up(up_direction: Vector3) -> Basis:
	var up := up_direction.normalized() if up_direction.length_squared() > 0.0001 else Vector3.UP
	var helper_axis := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT
	var x_axis := helper_axis.cross(up).normalized()
	var z_axis := x_axis.cross(up).normalized()
	return Basis(x_axis, up, z_axis)


## Gradient from a colour at `alpha` to the same colour fully transparent.
static func fade(color: Color, alpha: float) -> Array[Color]:
	return [Color(color, alpha), Color(color, alpha * 0.8), Color(color, 0.0)]


## One one-shot GPUParticles3D burst. Keys: name, amount, lifetime, velocity (min, max),
## spread, direction, gravity, emission_radius, quad, scale_curve [start, mid, end],
## colors [start, mid, end], unshaded, damping, explosiveness, stretch.
static func create_burst(settings: Dictionary) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = str(settings.get("name", "Burst"))
	particles.amount = int(settings.get("amount", 8))
	particles.lifetime = float(settings.get("lifetime", 0.5))
	particles.one_shot = true
	particles.explosiveness = float(settings.get("explosiveness", 1.0))
	particles.local_coords = false
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-8.0, -8.0, -8.0), Vector3(16.0, 16.0, 16.0))

	var process := ParticleProcessMaterial.new()
	process.direction = settings.get("direction", Vector3.UP)
	process.spread = float(settings.get("spread", 180.0))
	var velocity: Vector2 = settings.get("velocity", Vector2(1.0, 2.0))
	process.initial_velocity_min = velocity.x
	process.initial_velocity_max = velocity.y
	process.gravity = settings.get("gravity", Vector3.ZERO)
	var damping := float(settings.get("damping", 0.0))
	process.damping_min = damping * 0.75
	process.damping_max = damping
	var emission_radius := float(settings.get("emission_radius", 0.0))
	if emission_radius > 0.0:
		process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		process.emission_sphere_radius = emission_radius
	process.scale_min = 0.7
	process.scale_max = 1.2
	process.scale_curve = create_curve_texture(settings.get("scale_curve", [1.0, 1.0, 1.0]))
	process.color_ramp = create_gradient_texture(settings.get("colors", fade(Color.WHITE, 1.0)))
	process.angle_min = 0.0
	process.angle_max = 360.0
	particles.process_material = process

	var quad := QuadMesh.new()
	var quad_size := float(settings.get("quad", 0.1))
	quad.size = Vector2(quad_size, quad_size)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.vertex_color_use_as_albedo = true
	material.albedo_texture = get_soft_dot_texture()
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.billboard_keep_scale = true
	if bool(settings.get("unshaded", false)):
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if bool(settings.get("stretch", false)):
		quad.size = Vector2(quad_size, quad_size * 4.0)
		material.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
		process.particle_flag_align_y = true
	quad.material = material
	particles.draw_pass_1 = quad
	particles.emitting = true
	return particles


## A white dot that fades to transparent at its edge, so particles read as soft puffs, not tiles.
static func get_soft_dot_texture() -> Texture2D:
	if soft_dot_texture != null:
		return soft_dot_texture
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	gradient.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	texture.width = 64
	texture.height = 64
	soft_dot_texture = texture
	return texture


static func create_curve_texture(points: Array) -> CurveTexture:
	var curve := Curve.new()
	curve.max_value = 4.0
	for index in range(points.size()):
		var offset := float(index) / maxf(points.size() - 1, 1)
		curve.add_point(Vector2(offset, float(points[index])))
	var texture := CurveTexture.new()
	texture.curve = curve
	return texture


static func create_gradient_texture(colors: Array) -> GradientTexture1D:
	var gradient := Gradient.new()
	var offsets := PackedFloat32Array()
	var gradient_colors := PackedColorArray()
	for index in range(colors.size()):
		offsets.append(float(index) / maxf(colors.size() - 1, 1))
		gradient_colors.append(colors[index])
	gradient.offsets = offsets
	gradient.colors = gradient_colors
	var texture := GradientTexture1D.new()
	texture.gradient = gradient
	return texture
