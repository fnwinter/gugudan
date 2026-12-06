extends CharacterBody3D
## 블록 모양 주인공: 이동, 3인칭 카메라, 기관총, 블록 부수기/놓기.

const World := preload("res://scripts/world.gd")
const Sfx := preload("res://scripts/sfx.gd")

signal selection_changed(index: int)
signal meat_changed(count: int)
signal health_changed(health: float, max_health: float)
signal hurt
signal died
signal respawned

const WALK_SPEED := 4.5
const SPRINT_SPEED := 7.5
const JUMP_VELOCITY := 8.2
const GRAVITY := 24.0
const MOUSE_SENS := 0.0025
const REACH := 7.0
const CAMERA_DISTANCE := 5.0
const GUN := -1 # 핫바에서 기관총 칸
const FIRE_INTERVAL := 0.09
const GUN_RANGE := 80.0
const MAX_HEALTH := 20.0 # 하트 10칸
const RESPAWN_DELAY := 3.0
const MEAT_HEAL := 4.0   # 고기 1개 = 하트 2칸

var world
var hotbar := [GUN, World.GRASS, World.DIRT, World.STONE, World.SAND, World.LOG, World.LEAVES, World.PLANKS]
var selected := 0

var yaw := PI
var pitch := deg_to_rad(-4.0)
var walk_phase := 0.0
var punch := 0.0
var first_person := false
var meat := 0
var fire_cooldown := 0.0
var recoil := 0.0
var flash_time := 0.0

var health := MAX_HEALTH
var dead := false
var respawn_timer := 0.0
var invuln := 0.0
var knock_time := 0.0
var hurt_time := 0.0
var _hurt_mat: StandardMaterial3D

var model: Node3D
var head: Node3D
var arm_l: Node3D
var arm_r: Node3D
var leg_l: Node3D
var leg_r: Node3D
var cam_pivot: Node3D
var spring: SpringArm3D
var camera: Camera3D
var highlight: MeshInstance3D
var gun_tp: Node3D # 3인칭: 오른손에 든 총
var gun_fp: Node3D # 1인칭: 화면에 보이는 총
var shot_sound: AudioStreamPlayer
var pickup_sound: AudioStreamPlayer

var has_target := false
var target_block := Vector3i.ZERO
var place_pos := Vector3i.ZERO

var _materials := {}


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1 | 4
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.3
	capsule.height = 1.8
	shape.shape = capsule
	shape.position.y = 0.9
	add_child(shape)
	_build_model()
	_build_camera()
	_build_highlight()
	add_to_group("player")
	# 팔이 앞으로 들렸을 때 팔 기준 -Y 가 앞쪽이라 총을 -90도 돌려 붙입니다
	gun_tp = _build_gun(arm_r)
	gun_tp.position = Vector3(0, -0.7, 0)
	gun_tp.rotation.x = -PI * 0.5
	gun_tp.scale = Vector3.ONE * 1.5
	gun_fp = _build_gun(camera)
	gun_fp.position = Vector3(0.32, -0.3, -0.55)
	shot_sound = _sound_player(Sfx.stream("gunshot"), -10.0)
	pickup_sound = _sound_player(Sfx.stream("pop"), -6.0)
	_hurt_mat = StandardMaterial3D.new()
	_hurt_mat.albedo_color = Color(1, 0, 0, 0.5)
	_hurt_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_hurt_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_update_gun_visibility()


# ---------------------------------------------------------------- 모델

func _mat(color: Color) -> StandardMaterial3D:
	if not _materials.has(color):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		_materials[color] = m
	return _materials[color]


func _box(parent: Node3D, size: Vector3, pos: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = _mat(color)
	mi.mesh = bm
	mi.position = pos
	parent.add_child(mi)


func _pivot(parent: Node3D, pos: Vector3) -> Node3D:
	var p := Node3D.new()
	p.position = pos
	parent.add_child(p)
	return p


func _build_model() -> void:
	# 앞쪽은 -Z 방향
	model = Node3D.new()
	model.rotation.y = yaw
	model.scale = Vector3.ONE * 0.9
	add_child(model)

	var skin := Color(0.86, 0.64, 0.48)
	var shirt := Color(0.0, 0.62, 0.68)
	var pants := Color(0.22, 0.24, 0.6)
	var shoe := Color(0.33, 0.33, 0.36)
	var hair := Color(0.28, 0.18, 0.09)

	for side in [-1.0, 1.0]:
		var leg := _pivot(model, Vector3(0.125 * side, 0.75, 0))
		_box(leg, Vector3(0.25, 0.6, 0.25), Vector3(0, -0.3, 0), pants)
		_box(leg, Vector3(0.25, 0.15, 0.25), Vector3(0, -0.675, 0), shoe)
		var arm := _pivot(model, Vector3(0.375 * side, 1.45, 0))
		_box(arm, Vector3(0.25, 0.3, 0.25), Vector3(0, -0.1, 0), shirt)
		_box(arm, Vector3(0.24, 0.5, 0.24), Vector3(0, -0.5, 0), skin)
		if side < 0:
			leg_l = leg
			arm_l = arm
		else:
			leg_r = leg
			arm_r = arm

	_box(model, Vector3(0.5, 0.75, 0.25), Vector3(0, 1.125, 0), shirt)

	head = _pivot(model, Vector3(0, 1.5, 0))
	_box(head, Vector3(0.5, 0.5, 0.5), Vector3(0, 0.25, 0), skin)
	_box(head, Vector3(0.52, 0.14, 0.52), Vector3(0, 0.46, 0), hair)
	_box(head, Vector3(0.52, 0.42, 0.08), Vector3(0, 0.3, 0.23), hair)
	_box(head, Vector3(0.52, 0.06, 0.04), Vector3(0, 0.37, -0.24), hair)
	for side in [-1.0, 1.0]:
		_box(head, Vector3(0.11, 0.06, 0.02), Vector3(0.11 * side, 0.26, -0.255), Color.WHITE)
		_box(head, Vector3(0.055, 0.06, 0.02), Vector3(0.08 * side, 0.26, -0.262), Color(0.3, 0.24, 0.6))
	_box(head, Vector3(0.16, 0.04, 0.02), Vector3(0, 0.12, -0.255), Color(0.55, 0.3, 0.25))


func _build_gun(parent: Node3D) -> Node3D:
	# 앞쪽 -Z, 위쪽 +Y, 원점은 손잡이
	var gun := Node3D.new()
	parent.add_child(gun)
	var metal := Color(0.18, 0.18, 0.2)
	_box(gun, Vector3(0.08, 0.2, 0.1), Vector3(0, -0.06, 0.02), Color(0.12, 0.12, 0.12))   # 손잡이
	_box(gun, Vector3(0.13, 0.15, 0.62), Vector3(0, 0.08, -0.1), metal)                  # 몸통
	_box(gun, Vector3(0.11, 0.11, 0.34), Vector3(0, 0.09, -0.56), Color(0.3, 0.3, 0.32)) # 냉각 덮개
	_box(gun, Vector3(0.05, 0.05, 0.3), Vector3(0, 0.09, -0.86), Color(0.06, 0.06, 0.06)) # 총열
	_box(gun, Vector3(0.1, 0.18, 0.16), Vector3(0.0, -0.06, -0.24), Color(0.33, 0.35, 0.18)) # 탄창
	_box(gun, Vector3(0.09, 0.13, 0.26), Vector3(0, 0.05, 0.32), Color(0.45, 0.28, 0.13)) # 개머리판
	_box(gun, Vector3(0.03, 0.05, 0.03), Vector3(0, 0.18, -0.3), Color(0.06, 0.06, 0.06)) # 가늠쇠
	var muzzle := Node3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = Vector3(0, 0.09, -1.02)
	gun.add_child(muzzle)
	# 총구 화염 + 번쩍이는 빛 (밤에 특히 멋집니다)
	var flash_mat := StandardMaterial3D.new()
	flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_mat.albedo_color = Color(1.0, 0.85, 0.3)
	var flash := MeshInstance3D.new()
	flash.name = "Flash"
	var fm := BoxMesh.new()
	fm.size = Vector3(0.16, 0.16, 0.26)
	fm.material = flash_mat
	flash.mesh = fm
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash.visible = false
	muzzle.add_child(flash)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.75, 0.35)
	light.light_energy = 3.0
	light.omni_range = 5.0
	flash.add_child(light)
	return gun


func _build_camera() -> void:
	cam_pivot = Node3D.new()
	cam_pivot.position = Vector3(0, 1.55, 0)
	add_child(cam_pivot)
	spring = SpringArm3D.new()
	spring.spring_length = CAMERA_DISTANCE
	spring.collision_mask = 1
	spring.margin = 0.2
	var sphere := SphereShape3D.new()
	sphere.radius = 0.25
	spring.shape = sphere
	cam_pivot.add_child(spring)
	camera = Camera3D.new()
	camera.fov = 75.0
	camera.far = 1500.0
	camera.h_offset = 0.6
	spring.add_child(camera)
	camera.make_current()


func _build_highlight() -> void:
	var pts := PackedVector3Array()
	var e := 0.004
	for i in 8:
		for bit in [1, 2, 4]:
			if (i & bit) == 0:
				pts.append(_cube_corner(i, e))
				pts.append(_cube_corner(i | bit, e))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pts
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.05, 0.05, 0.05)
	highlight = MeshInstance3D.new()
	highlight.mesh = am
	highlight.material_override = m
	highlight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	highlight.top_level = true
	highlight.visible = false
	add_child(highlight)


func _cube_corner(i: int, e: float) -> Vector3:
	return Vector3(i & 1, (i >> 1) & 1, (i >> 2) & 1) * (1.0 + 2.0 * e) - Vector3.ONE * e


# ---------------------------------------------------------------- 입력

func _unhandled_input(event: InputEvent) -> void:
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if dead and not (event is InputEventMouseMotion):
		return
	if event is InputEventMouseMotion and captured:
		yaw -= event.relative.x * MOUSE_SENS
		pitch = clampf(pitch - event.relative.y * MOUSE_SENS, deg_to_rad(-80), deg_to_rad(40))
	elif event is InputEventMouseButton and event.pressed:
		if not captured:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			return
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if not holding_gun():
					_break_block()
			MOUSE_BUTTON_RIGHT:
				if not holding_gun():
					_place_block()
			MOUSE_BUTTON_WHEEL_UP:
				select(selected - 1)
			MOUSE_BUTTON_WHEEL_DOWN:
				select(selected + 1)
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		elif event.keycode == KEY_V:
			_toggle_view()
		elif event.keycode == KEY_F:
			eat_meat()
		elif event.keycode >= KEY_1 and event.keycode < KEY_1 + hotbar.size():
			select(event.keycode - KEY_1)


func select(i: int) -> void:
	selected = posmod(i, hotbar.size())
	_update_gun_visibility()
	selection_changed.emit(selected)


func holding_gun() -> bool:
	return hotbar[selected] == GUN


func item_name(i: int) -> String:
	return "기관총" if hotbar[i] == GUN else World.BLOCK_NAMES[hotbar[i]]


func add_meat(n: int) -> void:
	meat += n
	pickup_sound.pitch_scale = randf_range(0.9, 1.2)
	pickup_sound.play()
	meat_changed.emit(meat)


func eat_meat() -> void:
	if meat <= 0 or health >= MAX_HEALTH:
		return
	meat -= 1
	health = minf(MAX_HEALTH, health + MEAT_HEAL)
	Sfx.play(self, "pop", null, -4.0, 0.6)
	meat_changed.emit(meat)
	health_changed.emit(health, MAX_HEALTH)


# ---------------------------------------------------------------- 체력

## 몹에게 맞았을 때. from 쪽에서 반대로 밀려납니다.
func take_damage(amount: float, from: Vector3, knockback := 6.0) -> void:
	if dead or invuln > 0.0:
		return
	health = maxf(0.0, health - amount)
	invuln = 0.5
	var away := global_position - from
	away.y = 0.0
	away = away.normalized() if away.length() > 0.01 else Vector3.ZERO
	velocity = away * knockback + Vector3.UP * (4.0 + knockback * 0.25)
	knock_time = 0.35
	hurt_time = 0.3
	_set_overlay(_hurt_mat)
	Sfx.play(self, "hurt", null, -2.0, randf_range(0.9, 1.1))
	health_changed.emit(health, MAX_HEALTH)
	hurt.emit()
	if health <= 0.0:
		_die()


func _die() -> void:
	dead = true
	respawn_timer = RESPAWN_DELAY
	highlight.visible = false
	create_tween().tween_property(model, "rotation:z", PI * 0.5, 0.4).set_trans(Tween.TRANS_QUAD)
	died.emit()


## 가운데(스폰 지점)에서 다시 시작합니다.
func _respawn() -> void:
	dead = false
	health = MAX_HEALTH
	velocity = Vector3.ZERO
	model.rotation.z = 0.0
	_set_overlay(null)
	global_position = world.spawn_position()
	invuln = 2.0 # 부활 직후 잠깐 무적
	health_changed.emit(health, MAX_HEALTH)
	respawned.emit()


func _set_overlay(mat: Material) -> void:
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		mi.material_overlay = mat


func _update_gun_visibility() -> void:
	if gun_tp:
		gun_tp.visible = holding_gun()
		gun_fp.visible = holding_gun() and first_person


func _toggle_view() -> void:
	first_person = not first_person
	spring.spring_length = 0.0 if first_person else CAMERA_DISTANCE
	camera.h_offset = 0.0 if first_person else 0.6
	model.visible = not first_person
	_update_gun_visibility()


# ---------------------------------------------------------------- 이동

func _physics_process(delta: float) -> void:
	if dead:
		velocity.y -= GRAVITY * delta
		velocity.x = lerpf(velocity.x, 0.0, minf(1.0, 3.0 * delta))
		velocity.z = lerpf(velocity.z, 0.0, minf(1.0, 3.0 * delta))
		move_and_slide()
		respawn_timer -= delta
		if respawn_timer <= 0.0:
			_respawn()
		return

	invuln -= delta
	knock_time -= delta
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif Input.is_action_pressed("jump") and knock_time <= 0.0:
		velocity.y = JUMP_VELOCITY

	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var dir := Vector3(input.x, 0, input.y).rotated(Vector3.UP, yaw)
	var speed := SPRINT_SPEED if Input.is_action_pressed("sprint") else WALK_SPEED
	var accel := 14.0 if is_on_floor() else 5.0
	var t := minf(1.0, accel * delta)
	if knock_time > 0.0:
		t *= 0.1 # 밀려나는 동안은 조작이 거의 안 먹힙니다
	velocity.x = lerpf(velocity.x, dir.x * speed, t)
	velocity.z = lerpf(velocity.z, dir.z * speed, t)
	move_and_slide()

	if first_person or holding_gun():
		# 총을 들고 있으면 카메라가 보는 쪽(조준 방향)을 바라봅니다
		model.rotation.y = lerp_angle(model.rotation.y, yaw, minf(1.0, 15.0 * delta))
	elif dir.length_squared() > 0.01:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(-dir.x, -dir.z), minf(1.0, 12.0 * delta))

	if global_position.y < -20.0:
		global_position = world.spawn_position()
		velocity = Vector3.ZERO


func _process(delta: float) -> void:
	cam_pivot.rotation.y = yaw
	spring.rotation.x = pitch
	if hurt_time > 0.0:
		hurt_time -= delta
		if hurt_time <= 0.0 and not dead:
			_set_overlay(null)
	_update_target()
	_update_gun(delta)
	_animate(delta)


func _animate(delta: float) -> void:
	var hspeed := Vector2(velocity.x, velocity.z).length()
	var amp := 0.0
	if hspeed > 0.5 and is_on_floor():
		walk_phase += delta * hspeed * 2.2
		amp = clampf(hspeed / WALK_SPEED, 0.0, 1.3) * 0.7
	var swing := sin(walk_phase) * amp
	var k := minf(1.0, 15.0 * delta)
	punch = maxf(0.0, punch - delta * 5.0)
	leg_l.rotation.x = lerpf(leg_l.rotation.x, swing, k)
	leg_r.rotation.x = lerpf(leg_r.rotation.x, -swing, k)
	arm_l.rotation.x = lerpf(arm_l.rotation.x, -swing, k)
	if holding_gun():
		# 조준 자세: 오른손은 총, 왼손은 총 앞쪽을 받칩니다
		var aim := PI * 0.5 + pitch
		arm_r.rotation = arm_r.rotation.lerp(Vector3(aim + recoil * 0.25, 0.0, 0.0), k)
		arm_l.rotation = arm_l.rotation.lerp(Vector3(aim + 0.1, -0.6, 0.0), k)
	else:
		arm_l.rotation.y = lerpf(arm_l.rotation.y, 0.0, k)
		arm_r.rotation.y = 0.0
		arm_r.rotation.x = lerpf(arm_r.rotation.x, swing, k) if punch <= 0.0 else sin(punch * PI) * 1.6
	# 머리는 카메라가 보는 방향을 살짝 따라갑니다
	head.rotation.x = lerpf(head.rotation.x, clampf(-pitch * 0.6, -0.6, 0.6), k)


# ---------------------------------------------------------------- 블록 조작

func _update_target() -> void:
	has_target = false
	if holding_gun() or dead:
		highlight.visible = false
		return
	var from := camera.global_position + camera.global_basis.x * camera.h_offset
	var dir := -camera.global_basis.z
	var to := from + dir * (spring.get_hit_length() + REACH)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var eye := global_position + Vector3(0, 1.5, 0)
		var n: Vector3 = hit.normal
		var p: Vector3 = hit.position
		if p.distance_to(eye) <= REACH:
			target_block = Vector3i((p - n * 0.5).floor())
			place_pos = Vector3i((p + n * 0.5).floor())
			has_target = world.get_block(target_block) != World.AIR
	highlight.visible = has_target
	if has_target:
		highlight.global_position = Vector3(target_block)


func _break_block() -> void:
	punch = 1.0
	if has_target:
		world.set_block(target_block, World.AIR)


func _place_block() -> void:
	punch = 1.0
	if not has_target or world.get_block(place_pos) != World.AIR:
		return
	# 주인공 몸과 겹치는 곳에는 놓지 않습니다
	var p := global_position
	var b := Vector3(place_pos)
	var overlap := b.x < p.x + 0.3 and b.x + 1.0 > p.x - 0.3 \
		and b.y < p.y + 1.8 and b.y + 1.0 > p.y \
		and b.z < p.z + 0.3 and b.z + 1.0 > p.z - 0.3
	if not overlap:
		world.set_block(place_pos, hotbar[selected])


# ---------------------------------------------------------------- 기관총

func _update_gun(delta: float) -> void:
	fire_cooldown -= delta
	recoil = maxf(0.0, recoil - delta * 10.0)
	flash_time -= delta
	for g in [gun_tp, gun_fp]:
		g.get_node("Muzzle/Flash").visible = flash_time > 0.0
	gun_fp.position.z = -0.55 + recoil * 0.08
	if holding_gun() and not dead and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and fire_cooldown <= 0.0:
		fire_cooldown = FIRE_INTERVAL
		_fire()


func _fire() -> void:
	recoil = 1.0
	flash_time = 0.04
	var flash: Node3D = (gun_fp if first_person else gun_tp).get_node("Muzzle/Flash")
	flash.rotation.z = randf() * TAU
	shot_sound.pitch_scale = randf_range(0.92, 1.08)
	shot_sound.play()

	# 조준점(화면 가운데)으로 광선을 쏩니다. 지형(1) + 몹(4)
	var from := camera.global_position + camera.global_basis.x * camera.h_offset
	var dir := -camera.global_basis.z
	# 살짝 흩어지는 탄
	dir = (dir + Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 0.008).normalized()
	var to := from + dir * GUN_RANGE
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 4)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var end := to
	if not hit.is_empty():
		end = hit.position
		if hit.collider.has_method("hit"):
			hit.collider.hit(dir)
			_spawn_impact(end, Color(0.8, 0.1, 0.1))
		else:
			_spawn_impact(end, Color(0.55, 0.5, 0.45))
	var muzzle: Node3D = (gun_fp if first_person else gun_tp).get_node("Muzzle")
	_spawn_tracer(muzzle.global_position, end)


func _spawn_tracer(a: Vector3, b: Vector3) -> void:
	var length := a.distance_to(b)
	if length < 0.1:
		return
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(1.0, 0.9, 0.5, 0.9)
	var bm := BoxMesh.new()
	bm.size = Vector3(0.03, 0.03, length)
	bm.material = m
	var tracer := MeshInstance3D.new()
	tracer.mesh = bm
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	get_parent().add_child(tracer)
	tracer.look_at_from_position((a + b) * 0.5, b, Vector3.UP if absf((b - a).normalized().y) < 0.99 else Vector3.RIGHT)
	var tween := tracer.create_tween()
	tween.tween_property(m, "albedo_color:a", 0.0, 0.06)
	tween.tween_callback(tracer.queue_free)


func _spawn_impact(pos: Vector3, color: Color) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = 8
	p.lifetime = 0.35
	p.direction = Vector3.UP
	p.spread = 70.0
	p.initial_velocity_min = 1.5
	p.initial_velocity_max = 3.0
	p.gravity = Vector3(0, -12, 0)
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE * 0.06
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.material = m
	p.mesh = bm
	get_parent().add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(1.0).timeout.connect(p.queue_free)


# ---------------------------------------------------------------- 효과음 (코드로 합성)

func _sound_player(stream: AudioStream, volume_db: float) -> AudioStreamPlayer:
	var sp := AudioStreamPlayer.new()
	sp.stream = stream
	sp.volume_db = volume_db
	sp.max_polyphony = 8
	add_child(sp)
	return sp
