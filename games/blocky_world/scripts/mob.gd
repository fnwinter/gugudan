extends CharacterBody3D
## 밤에 나타나는 몹(좀비, 스켈레톤, 크리퍼).
## 평소엔 어슬렁거리다가 주인공을 발견하면 쫓아와 공격합니다.

const World := preload("res://scripts/world.gd")
const Meat := preload("res://scripts/meat.gd")
const Arrow := preload("res://scripts/arrow.gd")
const Sfx := preload("res://scripts/sfx.gd")

enum Kind { ZOMBIE, SKELETON, CREEPER }

const GRAVITY := 24.0
const JUMP_VELOCITY := 8.0
const SIGHT := 18.0          # 주인공을 알아채는 거리
const ZOMBIE_DAMAGE := 3.0   # 하트 1칸 반
const FUSE_TIME := 1.5       # 크리퍼 폭발까지 걸리는 시간
const EXPLOSION_RADIUS := 2.6

var kind: int = Kind.ZOMBIE
var world
var speed := 1.6

var model: Node3D
var head: Node3D
var legs: Array[Node3D] = []
var arms: Array[Node3D] = []
var arm_rest := 0.0

var move_dir := Vector3.ZERO
var state_timer := 0.0
var walk_phase := 0.0

var burning := false
var burn_delay := -1.0
var burn_time := 0.0

var dying := false
var death_time := 0.0

var player
var chasing := false
var face_dir := Vector3.ZERO
var attack_cooldown := 0.0
var attack_anim := 0.0
var fuse := -1.0 # 크리퍼: 0 이상이면 불붙은 상태
var _meshes: Array = []
static var _flash_mat: StandardMaterial3D

var _materials := {}
static var _creeper_mat: StandardMaterial3D


func _ready() -> void:
	add_to_group("mobs")
	collision_layer = 4
	collision_mask = 1 | 2 | 4
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.3
	capsule.height = 1.55 if kind == Kind.CREEPER else 1.8
	shape.shape = capsule
	shape.position.y = capsule.height * 0.5
	add_child(shape)

	model = Node3D.new()
	model.scale = Vector3.ONE * 0.9
	model.rotation.y = randf() * TAU
	add_child(model)
	match kind:
		Kind.ZOMBIE:
			speed = 1.6
			_build_zombie()
		Kind.SKELETON:
			speed = 1.9
			_build_skeleton()
		Kind.CREEPER:
			speed = 1.5
			_build_creeper()
	walk_phase = randf() * TAU
	state_timer = randf_range(0.2, 2.0)
	_meshes = model.find_children("*", "MeshInstance3D", true, false)
	player = get_tree().get_first_node_in_group("player")


# ---------------------------------------------------------------- 모델

func _mat(color: Color) -> StandardMaterial3D:
	if not _materials.has(color):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		_materials[color] = m
	return _materials[color]


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Variant) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat if mat is Material else _mat(mat)
	mi.mesh = bm
	mi.position = pos
	parent.add_child(mi)


func _pivot(parent: Node3D, pos: Vector3) -> Node3D:
	var p := Node3D.new()
	p.position = pos
	parent.add_child(p)
	return p


func _build_zombie() -> void:
	var skin := Color(0.36, 0.56, 0.3)
	var shirt := Color(0.0, 0.58, 0.6)
	var pants := Color(0.27, 0.22, 0.55)
	for side in [-1.0, 1.0]:
		var leg := _pivot(model, Vector3(0.125 * side, 0.75, 0))
		_box(leg, Vector3(0.25, 0.75, 0.25), Vector3(0, -0.375, 0), pants)
		legs.append(leg)
		var arm := _pivot(model, Vector3(0.375 * side, 1.45, 0))
		_box(arm, Vector3(0.26, 0.3, 0.26), Vector3(0, -0.1, 0), shirt)
		_box(arm, Vector3(0.24, 0.5, 0.24), Vector3(0, -0.5, 0), skin)
		arms.append(arm)
	arm_rest = 1.45 # 좀비는 팔을 앞으로 뻗고 걷습니다
	_box(model, Vector3(0.5, 0.75, 0.25), Vector3(0, 1.125, 0), shirt)
	head = _pivot(model, Vector3(0, 1.5, 0))
	_box(head, Vector3(0.5, 0.5, 0.5), Vector3(0, 0.25, 0), skin)
	_box(head, Vector3(0.52, 0.1, 0.52), Vector3(0, 0.48, 0), skin.darkened(0.35))
	for side in [-1.0, 1.0]:
		_box(head, Vector3(0.11, 0.07, 0.02), Vector3(0.11 * side, 0.26, -0.255), Color(0.05, 0.05, 0.05))
	_box(head, Vector3(0.2, 0.05, 0.02), Vector3(0, 0.12, -0.255), skin.darkened(0.45))


func _build_skeleton() -> void:
	var bone := Color(0.84, 0.84, 0.8)
	var dark := Color(0.12, 0.12, 0.12)
	var wood := Color(0.45, 0.3, 0.15)
	for side in [-1.0, 1.0]:
		var leg := _pivot(model, Vector3(0.1 * side, 0.75, 0))
		_box(leg, Vector3(0.12, 0.75, 0.12), Vector3(0, -0.375, 0), bone)
		legs.append(leg)
		var arm := _pivot(model, Vector3(0.3 * side, 1.45, 0))
		_box(arm, Vector3(0.12, 0.72, 0.12), Vector3(0, -0.36, 0), bone)
		arms.append(arm)
	arm_rest = 1.4 # 활을 들고 있는 자세
	_box(model, Vector3(0.36, 0.1, 0.14), Vector3(0, 0.8, 0), bone)
	_box(model, Vector3(0.1, 0.7, 0.1), Vector3(0, 1.12, 0), bone)
	for i in 3:
		_box(model, Vector3(0.44, 0.06, 0.22), Vector3(0, 1.22 + i * 0.1, 0), bone)
	_box(model, Vector3(0.5, 0.08, 0.14), Vector3(0, 1.49, 0), bone)
	# 왼손에 든 활 (팔이 앞으로 들려 있어서 팔 기준 -Z 가 위쪽)
	var bow := _pivot(arms[0], Vector3(0, -0.74, 0))
	_box(bow, Vector3(0.05, 0.05, 0.42), Vector3(0, 0, 0), wood)
	_box(bow, Vector3(0.05, 0.05, 0.2), Vector3(0, 0.07, -0.28), wood)
	_box(bow, Vector3(0.05, 0.05, 0.2), Vector3(0, 0.07, 0.28), wood)
	_box(bow, Vector3(0.015, 0.015, 0.74), Vector3(0, 0.14, 0), Color(0.9, 0.9, 0.9))
	head = _pivot(model, Vector3(0, 1.5, 0))
	_box(head, Vector3(0.5, 0.5, 0.5), Vector3(0, 0.25, 0), bone)
	for side in [-1.0, 1.0]:
		_box(head, Vector3(0.13, 0.11, 0.02), Vector3(0.11 * side, 0.27, -0.255), dark)
	_box(head, Vector3(0.06, 0.06, 0.02), Vector3(0, 0.17, -0.255), dark)
	_box(head, Vector3(0.32, 0.04, 0.02), Vector3(0, 0.08, -0.255), dark)


func _creeper_material() -> StandardMaterial3D:
	if _creeper_mat == null:
		var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
		var r := RandomNumberGenerator.new()
		r.seed = 42
		for y in 16:
			for x in 16:
				var c := Color(0.33, 0.68, 0.28)
				var roll := r.randf()
				if roll < 0.25:
					c = Color(0.22, 0.5, 0.18)
				elif roll < 0.35:
					c = Color(0.62, 0.82, 0.55)
				img.set_pixel(x, y, c)
		_creeper_mat = StandardMaterial3D.new()
		_creeper_mat.albedo_texture = ImageTexture.create_from_image(img)
		_creeper_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		_creeper_mat.roughness = 0.9
	return _creeper_mat


func _build_creeper() -> void:
	var skin := _creeper_material()
	var face := Color(0.04, 0.07, 0.04)
	for fz in [-1.0, 1.0]:
		for fx in [-1.0, 1.0]:
			var leg := _pivot(model, Vector3(0.125 * fx, 0.375, 0.25 * fz))
			_box(leg, Vector3(0.25, 0.375, 0.25), Vector3(0, -0.1875, 0), skin)
			legs.append(leg)
	_box(model, Vector3(0.5, 0.75, 0.25), Vector3(0, 0.75, 0), skin)
	head = _pivot(model, Vector3(0, 1.125, 0))
	_box(head, Vector3(0.5, 0.5, 0.5), Vector3(0, 0.25, 0), skin)
	# 크리퍼 얼굴 (8x8 픽셀 기준)
	for side in [-1.0, 1.0]:
		_box(head, Vector3(0.125, 0.125, 0.02), Vector3(0.125 * side, 0.3125, -0.255), face)
		_box(head, Vector3(0.0625, 0.1875, 0.02), Vector3(0.094 * side, 0.094, -0.255), face)
	_box(head, Vector3(0.125, 0.1875, 0.02), Vector3(0, 0.156, -0.255), face)


# ---------------------------------------------------------------- 행동

func ignite(delay: float) -> void:
	if burn_delay < 0.0 and not burning and not dying:
		burn_delay = delay


## 총에 맞았을 때: 빨갛게 변해 쓰러지고, 연기와 함께 사라지며 고기를 떨어뜨립니다.
func hit(from_dir: Vector3) -> void:
	if dying:
		return
	dying = true
	remove_from_group("mobs")
	collision_layer = 0
	collision_mask = 1
	move_dir = Vector3.ZERO
	velocity = Vector3(from_dir.x, 0, from_dir.z).normalized() * 4.0 + Vector3.UP * 3.5
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(1.0, 0.0, 0.0, 0.55)
	red.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	model.scale = Vector3.ONE * 0.9
	for mi in _meshes:
		mi.material_overlay = red
	var tween := create_tween()
	tween.tween_property(model, "rotation:z", PI * 0.5, 0.35).set_trans(Tween.TRANS_QUAD)


func _die() -> void:
	var parent := get_parent()
	var pos := global_position
	# 하얀 연기
	var smoke := CPUParticles3D.new()
	smoke.one_shot = true
	smoke.explosiveness = 0.9
	smoke.amount = 24
	smoke.lifetime = 0.8
	smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	smoke.emission_box_extents = Vector3(0.4, 0.4, 0.4)
	smoke.direction = Vector3.UP
	smoke.spread = 60.0
	smoke.gravity = Vector3(0, 1.0, 0)
	smoke.initial_velocity_min = 0.5
	smoke.initial_velocity_max = 1.5
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.9))
	grad.set_color(1, Color(0.8, 0.8, 0.8, 0.0))
	smoke.color_ramp = grad
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * 0.18
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = m
	smoke.mesh = mesh
	parent.add_child(smoke)
	smoke.global_position = pos + Vector3(0, 0.5, 0)
	smoke.emitting = true
	get_tree().create_timer(1.5).timeout.connect(smoke.queue_free)
	# 고기 1~2개
	for i in randi_range(1, 2):
		var meat := Meat.new()
		meat.world = world
		parent.add_child(meat)
		meat.global_position = pos + Vector3(0, 0.6, 0)
	queue_free()


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= GRAVITY * delta

	if dying:
		velocity.x = lerpf(velocity.x, 0.0, minf(1.0, 4.0 * delta))
		velocity.z = lerpf(velocity.z, 0.0, minf(1.0, 4.0 * delta))
		move_and_slide()
		death_time += delta
		if death_time > 0.6:
			_die()
		return

	attack_cooldown -= delta
	chasing = _update_ai(delta)
	if not chasing:
		face_dir = Vector3.ZERO
		state_timer -= delta
		if state_timer <= 0.0:
			_pick_state()
	if dying:
		return # 크리퍼가 방금 폭발함

	var step := 0
	if move_dir != Vector3.ZERO:
		step = _step_ahead()
		if step > 1 or step < -3:
			# 막혔거나 물/절벽이면 멈춥니다
			move_dir = Vector3.ZERO
			if not chasing:
				state_timer = randf_range(0.3, 1.0)

	var spd := speed * (1.6 if chasing else 1.0)
	var t := minf(1.0, 10.0 * delta)
	velocity.x = lerpf(velocity.x, move_dir.x * spd, t)
	velocity.z = lerpf(velocity.z, move_dir.z * spd, t)
	if is_on_floor() and move_dir != Vector3.ZERO and (step == 1 or is_on_wall()):
		velocity.y = JUMP_VELOCITY
	move_and_slide()

	var look := face_dir if face_dir != Vector3.ZERO else move_dir
	if look != Vector3.ZERO:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(-look.x, -look.z), minf(1.0, 8.0 * delta))

	_update_burning(delta)
	if global_position.y < -20.0:
		queue_free()


# ---------------------------------------------------------------- 추격과 공격

## 주인공이 보이면 쫓아가고 공격합니다. 추격 중이면 true.
func _update_ai(delta: float) -> bool:
	if player == null or player.dead:
		_cancel_fuse()
		return false
	var to: Vector3 = player.global_position - global_position
	var flat := Vector3(to.x, 0, to.z)
	var dist := flat.length()
	if dist > SIGHT or absf(to.y) > 8.0:
		_cancel_fuse()
		return false
	var dir := flat / maxf(dist, 0.001)
	face_dir = dir

	match kind:
		Kind.ZOMBIE:
			move_dir = dir if dist > 0.9 else Vector3.ZERO
			if dist < 1.5 and absf(to.y) < 1.5 and attack_cooldown <= 0.0:
				attack_cooldown = 1.0
				attack_anim = 1.0
				player.take_damage(ZOMBIE_DAMAGE, global_position)
		Kind.SKELETON:
			# 거리를 두고 활을 쏩니다
			if dist < 5.0:
				move_dir = -dir
			elif dist > 11.0:
				move_dir = dir
			else:
				move_dir = Vector3.ZERO
			if attack_cooldown <= 0.0 and dist < 16.0 and _can_see_player():
				attack_cooldown = randf_range(1.8, 2.8)
				attack_anim = 1.0
				_shoot_arrow()
		Kind.CREEPER:
			if fuse >= 0.0:
				move_dir = Vector3.ZERO
				fuse += delta
				if dist > 6.0:
					_cancel_fuse()
				elif fuse >= FUSE_TIME:
					_explode()
			else:
				move_dir = dir if dist > 1.5 else Vector3.ZERO
				if dist < 2.8 and absf(to.y) < 2.0:
					fuse = 0.0
					Sfx.play(get_parent(), "fuse", global_position, 2.0)
	return true


func _can_see_player() -> bool:
	var from := global_position + Vector3(0, 1.5, 0)
	var to: Vector3 = player.global_position + Vector3(0, 1.2, 0)
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _shoot_arrow() -> void:
	var start := global_position + Vector3(0, 1.4, 0) + face_dir * 0.6
	var target: Vector3 = player.global_position + Vector3(0, 1.1, 0)
	var flight := start.distance_to(target) / Arrow.SPEED
	var aim := target - start
	aim.y += 0.5 * Arrow.GRAVITY * flight * flight # 포물선 보정
	aim += Vector3(randf_range(-1, 1), randf_range(-0.5, 0.5), randf_range(-1, 1)) * 0.6 # 가끔 빗나감
	var arrow := Arrow.new()
	arrow.world = world
	arrow.velocity = aim.normalized() * Arrow.SPEED
	get_parent().add_child(arrow)
	arrow.global_position = start
	Sfx.play(get_parent(), "bow", start, -2.0, randf_range(0.9, 1.1))


func _cancel_fuse() -> void:
	if fuse >= 0.0:
		fuse = -1.0
		model.scale = Vector3.ONE * 0.9
		_set_overlay(null)


func _set_overlay(mat: Material) -> void:
	for mi in _meshes:
		mi.material_overlay = mat


func _explode() -> void:
	var pos := global_position + Vector3(0, 0.8, 0)
	var parent := get_parent()
	dying = true
	remove_from_group("mobs")
	world.explode(pos, EXPLOSION_RADIUS)
	# 주인공: 가까울수록 큰 피해 + 크게 날아갑니다
	var pd: float = (player.global_position + Vector3(0, 0.9, 0)).distance_to(pos)
	if pd < 6.0:
		player.take_damage(lerpf(15.0, 2.0, pd / 6.0), pos, 12.0)
	# 주변 몹도 휘말립니다
	for m in get_tree().get_nodes_in_group("mobs"):
		if m.global_position.distance_to(pos) < 4.5:
			m.hit((m.global_position - pos).normalized())
	_spawn_explosion_fx(parent, pos)
	Sfx.play(parent, "explosion", pos, 8.0)
	queue_free()


static func _spawn_explosion_fx(parent: Node, pos: Vector3) -> void:
	var fx := Node3D.new()
	parent.add_child(fx)
	fx.global_position = pos
	for layer in 2:
		var p := CPUParticles3D.new()
		p.one_shot = true
		p.explosiveness = 0.95
		p.amount = 40 if layer == 0 else 25
		p.lifetime = 1.2 if layer == 0 else 0.5
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = 1.2
		p.direction = Vector3.UP
		p.spread = 180.0
		p.initial_velocity_min = 2.0
		p.initial_velocity_max = 6.0 if layer == 0 else 9.0
		p.gravity = Vector3(0, 1.5, 0) if layer == 0 else Vector3(0, -6, 0)
		p.damping_min = 3.0
		p.damping_max = 5.0
		p.scale_amount_min = 1.0
		p.scale_amount_max = 2.5 if layer == 0 else 1.0
		var grad := Gradient.new()
		if layer == 0:
			grad.set_color(0, Color(0.95, 0.95, 0.95, 0.95))
			grad.set_color(1, Color(0.5, 0.5, 0.5, 0.0))
		else:
			grad.set_color(0, Color(1.0, 0.9, 0.4))
			grad.set_color(1, Color(1.0, 0.3, 0.0, 0.0))
		p.color_ramp = grad
		var bm := BoxMesh.new()
		bm.size = Vector3.ONE * (0.35 if layer == 0 else 0.15)
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		bm.material = m
		p.mesh = bm
		fx.add_child(p)
		p.emitting = true
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.7, 0.35)
	light.light_energy = 8.0
	light.omni_range = 12.0
	fx.add_child(light)
	fx.create_tween().tween_property(light, "light_energy", 0.0, 0.4)
	fx.get_tree().create_timer(2.0).timeout.connect(fx.queue_free)


func _pick_state() -> void:
	if randf() < 0.35:
		move_dir = Vector3.ZERO
		state_timer = randf_range(1.0, 3.5)
	else:
		move_dir = Vector3.FORWARD.rotated(Vector3.UP, randf() * TAU)
		state_timer = randf_range(2.0, 6.0)


## 앞쪽 칸의 높이 차이. 물이나 월드 밖이면 큰 값(=못 감)을 돌려줍니다.
func _step_ahead() -> int:
	var ahead := global_position + move_dir * 0.7
	var x := floori(ahead.x)
	var z := floori(ahead.z)
	if x < 1 or z < 1 or x >= World.SIZE_X - 1 or z >= World.SIZE_Z - 1:
		return 99
	var top: int = world.top_y(x, z)
	if top < World.SEA_LEVEL:
		return 99
	return top + 1 - floori(global_position.y + 0.05)


func _process(delta: float) -> void:
	var hspeed := Vector2(velocity.x, velocity.z).length()
	var amp := 0.0
	if hspeed > 0.3:
		walk_phase += delta * hspeed * 3.0
		amp = 0.6
	var swing := sin(walk_phase) * amp
	var k := minf(1.0, 12.0 * delta)
	for i in legs.size():
		# 사람형은 좌우 교차, 크리퍼는 대각선 다리끼리 같이 움직입니다
		var s := swing if (i % 2 == 0) != (kind == Kind.CREEPER and i >= 2) else -swing
		legs[i].rotation.x = lerpf(legs[i].rotation.x, s, k)
	attack_anim = maxf(0.0, attack_anim - delta * 3.0)
	for i in arms.size():
		var s := swing * 0.15 * (1.0 if i == 0 else -1.0)
		# 공격할 때 팔을 휘두릅니다
		arms[i].rotation.x = lerpf(arms[i].rotation.x, arm_rest + s + sin(attack_anim * PI) * 0.7, k)
	if chasing:
		head.rotation.y = lerp_angle(head.rotation.y, 0.0, k)
	else:
		# 두리번거리기
		head.rotation.y = sin(Time.get_ticks_msec() * 0.0007 + walk_phase) * 0.4

	# 크리퍼: 폭발 직전에 부풀면서 하얗게 깜빡입니다
	if fuse >= 0.0 and not dying:
		model.scale = Vector3.ONE * 0.9 * (1.0 + 0.18 * fuse / FUSE_TIME)
		if _flash_mat == null:
			_flash_mat = StandardMaterial3D.new()
			_flash_mat.albedo_color = Color(1, 1, 1, 0.6)
			_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_set_overlay(_flash_mat if int(fuse * 7.0) % 2 == 0 else null)


# ---------------------------------------------------------------- 햇빛에 타기

func _update_burning(delta: float) -> void:
	if dying:
		return
	if burn_delay >= 0.0:
		burn_delay -= delta
		if burn_delay < 0.0:
			_start_fire()
	if burning:
		burn_time += delta
		if burn_time > 2.5:
			queue_free()


func _start_fire() -> void:
	burning = true
	var fire := CPUParticles3D.new()
	fire.amount = 40
	fire.lifetime = 0.7
	fire.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	fire.emission_box_extents = Vector3(0.3, 0.8, 0.3)
	fire.position.y = 0.9
	fire.direction = Vector3.UP
	fire.spread = 15.0
	fire.gravity = Vector3(0, 2.5, 0)
	fire.initial_velocity_min = 0.5
	fire.initial_velocity_max = 1.2
	fire.scale_amount_min = 0.6
	fire.scale_amount_max = 1.2
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.85, 0.2))
	grad.set_color(1, Color(0.9, 0.2, 0.0, 0.0))
	fire.color_ramp = grad
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * 0.12
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.material = m
	fire.mesh = mesh
	add_child(fire)
	speed *= 1.8 # 불붙으면 허둥지둥
