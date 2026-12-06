extends Node3D
## 스켈레톤이 쏘는 화살. 포물선으로 날아가 주인공에게 맞으면 피해를 주고, 블록에 맞으면 꽂힙니다.

const World := preload("res://scripts/world.gd")
const Sfx := preload("res://scripts/sfx.gd")

const GRAVITY := 9.0
const SPEED := 20.0
const DAMAGE := 3.0

var world
var velocity := Vector3.ZERO
var stuck := false
var age := 0.0


func _ready() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.55, 0.42, 0.28)
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.4, 0.4, 0.42)
	var feather := StandardMaterial3D.new()
	feather.albedo_color = Color(0.95, 0.95, 0.95)
	_part(Vector3(0.03, 0.03, 0.6), Vector3.ZERO, wood)
	_part(Vector3(0.07, 0.07, 0.1), Vector3(0, 0, -0.33), stone)
	_part(Vector3(0.14, 0.01, 0.14), Vector3(0, 0, 0.25), feather)
	_part(Vector3(0.01, 0.14, 0.14), Vector3(0, 0, 0.25), feather)


func _part(size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	mi.position = pos
	add_child(mi)


func _process(delta: float) -> void:
	age += delta
	if stuck:
		if age > 6.0:
			queue_free()
		return
	if age > 5.0:
		queue_free()
		return

	velocity.y -= GRAVITY * delta
	var next := global_position + velocity * delta

	var player = get_tree().get_first_node_in_group("player")
	if player and not player.dead:
		var local: Vector3 = next - player.global_position
		if absf(local.x) < 0.4 and absf(local.z) < 0.4 and local.y > 0.0 and local.y < 1.85:
			player.take_damage(DAMAGE, global_position)
			queue_free()
			return

	if next.y < 3.0 or world.get_block(Vector3i(next.floor())) != World.AIR:
		# 블록에 꽂힘
		stuck = true
		age = 0.0
		Sfx.play(get_parent(), "hit", next, -6.0, 1.4)
		return

	if velocity.length_squared() > 0.01:
		look_at_from_position(next, next + velocity, Vector3.UP)
	else:
		global_position = next
