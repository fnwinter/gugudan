extends Node3D
## 몹이 떨어뜨리는 고기. 튀어나왔다가 땅에 떨어져 빙글빙글 돌고, 주인공이 가까이 오면 빨려 들어갑니다.

const World := preload("res://scripts/world.gd")

const GRAVITY := 20.0
const HALF := 0.12
const MAGNET_RANGE := 3.0
const PICKUP_RANGE := 0.7
const LIFETIME := 300.0

var world
var velocity := Vector3.ZERO
var landed := false
var age := 0.0
var mesh_root: Node3D

static var _meat_mat: StandardMaterial3D
static var _bone_mat: StandardMaterial3D


func _ready() -> void:
	velocity = Vector3(randf_range(-1.5, 1.5), randf_range(4.0, 5.5), randf_range(-1.5, 1.5))
	mesh_root = Node3D.new()
	mesh_root.rotation.y = randf() * TAU
	add_child(mesh_root)
	_build_mesh()


func _build_mesh() -> void:
	if _meat_mat == null:
		# 빨간 살코기 + 하얀 지방 무늬 픽셀 텍스처
		var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
		var r := RandomNumberGenerator.new()
		r.seed = 5
		for y in 8:
			for x in 8:
				var c := Color(0.78, 0.2, 0.2)
				if y == 0 or y == 7 or r.randf() < 0.18:
					c = Color(0.96, 0.8, 0.75)
				elif r.randf() < 0.25:
					c = Color(0.62, 0.12, 0.14)
				img.set_pixel(x, y, c)
		_meat_mat = StandardMaterial3D.new()
		_meat_mat.albedo_texture = ImageTexture.create_from_image(img)
		_meat_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		_meat_mat.roughness = 0.6
		_bone_mat = StandardMaterial3D.new()
		_bone_mat.albedo_color = Color(0.95, 0.93, 0.86)
	var meat := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.34, 0.14, 0.26)
	bm.material = _meat_mat
	meat.mesh = bm
	mesh_root.add_child(meat)
	var bone := MeshInstance3D.new()
	var bb := BoxMesh.new()
	bb.size = Vector3(0.16, 0.07, 0.07)
	bb.material = _bone_mat
	bone.mesh = bb
	bone.position = Vector3(0.23, 0.0, 0.0)
	mesh_root.add_child(bone)


func _solid(p: Vector3) -> bool:
	if p.y < 3.0:
		return true # 바다 밑바닥
	return world.get_block(Vector3i(p.floor())) != World.AIR


func _process(delta: float) -> void:
	age += delta
	if age > LIFETIME:
		queue_free()
		return

	var player := get_tree().get_first_node_in_group("player") as Node3D
	var target := player.global_position + Vector3(0, 0.9, 0) if player else Vector3.ZERO
	if player and age > 0.4 and global_position.distance_to(target) < MAGNET_RANGE:
		# 주인공 쪽으로 빨려 들어갑니다
		global_position = global_position.move_toward(target, delta * 8.0)
		if global_position.distance_to(target) < PICKUP_RANGE:
			player.add_meat(1)
			queue_free()
		return

	if not landed:
		velocity.y -= GRAVITY * delta
		var next := global_position + velocity * delta
		if _solid(Vector3(next.x, global_position.y, next.z)):
			velocity.x = 0.0
			velocity.z = 0.0
			next.x = global_position.x
			next.z = global_position.z
		if velocity.y < 0.0 and _solid(next - Vector3(0, HALF, 0)):
			next.y = floorf(next.y - HALF) + 1.0 + HALF
			if next.y - HALF < 3.0:
				next.y = 3.0 + HALF
			landed = true
			velocity = Vector3.ZERO
		global_position = next
	elif not _solid(global_position - Vector3(0, HALF + 0.05, 0)):
		landed = false # 밑의 블록이 부서지면 다시 떨어집니다

	mesh_root.rotation.y += delta * 2.0
	mesh_root.position.y = sin(age * 3.0) * 0.06 + 0.08 if landed else 0.0
