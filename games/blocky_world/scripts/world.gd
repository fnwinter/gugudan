extends Node3D
## 블록(복셀) 월드: 지형 생성, 청크 메시 생성, 블록 편집을 담당합니다.

const SIZE_X := 96
const SIZE_Y := 48
const SIZE_Z := 96
const CHUNK := 16
const CHUNKS_X := SIZE_X / CHUNK
const CHUNKS_Z := SIZE_Z / CHUNK
const SEA_LEVEL := 10

# 블록 종류
const AIR := 0
const GRASS := 1
const DIRT := 2
const STONE := 3
const SAND := 4
const LOG := 5
const LEAVES := 6
const PLANKS := 7

const BLOCK_NAMES := {
	GRASS: "잔디", DIRT: "흙", STONE: "돌", SAND: "모래",
	LOG: "나무", LEAVES: "나뭇잎", PLANKS: "판자",
}

# 텍스처 아틀라스 타일 번호
const T_GRASS_TOP := 0
const T_GRASS_SIDE := 1
const T_DIRT := 2
const T_STONE := 3
const T_SAND := 4
const T_LOG_SIDE := 5
const T_LOG_TOP := 6
const T_LEAVES := 7
const T_PLANKS := 8
const TILE_COUNT := 9
const TILE_PX := 16

# 면 순서: 위, 아래, +X, -X, +Z, -Z
const FACE_NORMALS := [
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1),
]
# 바깥에서 봤을 때 좌상, 우상, 우하, 좌하 (Godot 는 시계방향이 앞면)
const FACE_CORNERS := [
	[Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(0, 1, 1)],
	[Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(1, 0, 0), Vector3(0, 0, 0)],
	[Vector3(1, 1, 1), Vector3(1, 1, 0), Vector3(1, 0, 0), Vector3(1, 0, 1)],
	[Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(0, 0, 1), Vector3(0, 0, 0)],
	[Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 0, 1), Vector3(0, 0, 1)],
	[Vector3(1, 1, 0), Vector3(0, 1, 0), Vector3(0, 0, 0), Vector3(1, 0, 0)],
]
const FACE_UVS := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]

var blocks := PackedByteArray()
var material: StandardMaterial3D
var atlas: Image
var chunks := {}
var rng := RandomNumberGenerator.new()


func generate(seed_value := 20260930) -> void:
	rng.seed = seed_value
	blocks.resize(SIZE_X * SIZE_Y * SIZE_Z)
	blocks.fill(AIR)
	_make_material()
	_generate_terrain(seed_value)
	_plant_trees()
	_add_ocean()
	for cx in CHUNKS_X:
		for cz in CHUNKS_Z:
			_create_chunk(Vector2i(cx, cz))


# ---------------------------------------------------------------- 블록 접근

func _idx(x: int, y: int, z: int) -> int:
	return x + z * SIZE_X + y * SIZE_X * SIZE_Z


func in_bounds(p: Vector3i) -> bool:
	return p.x >= 0 and p.x < SIZE_X and p.y >= 0 and p.y < SIZE_Y and p.z >= 0 and p.z < SIZE_Z


func get_block(p: Vector3i) -> int:
	if not in_bounds(p):
		return AIR
	return blocks[_idx(p.x, p.y, p.z)]


func set_block(p: Vector3i, b: int) -> bool:
	if not in_bounds(p):
		return false
	blocks[_idx(p.x, p.y, p.z)] = b
	var dirty := {}
	_mark_dirty(p, dirty)
	for k in dirty:
		_rebuild_chunk(k)
	return true


## 폭발: 반지름 안의 블록을 없애고, 바뀐 청크만 한 번씩 다시 만듭니다.
func explode(center: Vector3, radius: float) -> void:
	var dirty := {}
	var c := Vector3i(center.floor())
	var r := ceili(radius)
	for x in range(-r, r + 1):
		for y in range(-r, r + 1):
			for z in range(-r, r + 1):
				var p := c + Vector3i(x, y, z)
				if not in_bounds(p) or p.y < 1:
					continue
				if Vector3(x, y, z).length() > radius + randf_range(-0.5, 0.2):
					continue
				var i := _idx(p.x, p.y, p.z)
				if blocks[i] == AIR:
					continue
				blocks[i] = AIR
				_mark_dirty(p, dirty)
	for k in dirty:
		_rebuild_chunk(k)


func _mark_dirty(p: Vector3i, dirty: Dictionary) -> void:
	var c := Vector2i(p.x / CHUNK, p.z / CHUNK)
	dirty[c] = true
	var lx := p.x % CHUNK
	var lz := p.z % CHUNK
	if lx == 0 and c.x > 0:
		dirty[c + Vector2i(-1, 0)] = true
	if lx == CHUNK - 1 and c.x < CHUNKS_X - 1:
		dirty[c + Vector2i(1, 0)] = true
	if lz == 0 and c.y > 0:
		dirty[c + Vector2i(0, -1)] = true
	if lz == CHUNK - 1 and c.y < CHUNKS_Z - 1:
		dirty[c + Vector2i(0, 1)] = true


func top_y(x: int, z: int) -> int:
	for y in range(SIZE_Y - 1, -1, -1):
		if blocks[_idx(x, y, z)] != AIR:
			return y
	return -1


## 월드 중앙에서 가장 가까운 잔디 위를 스폰 위치로 사용합니다.
func spawn_position() -> Vector3:
	var cx := SIZE_X / 2
	var cz := SIZE_Z / 2
	for r in range(0, SIZE_X / 2):
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r:
					continue
				var x := cx + dx
				var z := cz + dz
				var y := top_y(x, z)
				if y >= 0 and blocks[_idx(x, y, z)] == GRASS:
					return Vector3(x + 0.5, y + 1.05, z + 0.5)
	return Vector3(cx, SIZE_Y, cz)


# ---------------------------------------------------------------- 지형 생성

func _generate_terrain(s: int) -> void:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = s
	noise.frequency = 0.025
	noise.fractal_octaves = 4
	var hills := FastNoiseLite.new()
	hills.seed = s + 1
	hills.frequency = 0.012

	var center := Vector2(SIZE_X, SIZE_Z) * 0.5
	# 스폰 지점 주변은 평평한 들판으로 만듭니다
	var spawn_h := maxf(14.0 + noise.get_noise_2d(center.x, center.y) * 6.0, SEA_LEVEL + 3.0)
	for x in SIZE_X:
		for z in SIZE_Z:
			# 가장자리로 갈수록 낮아져서 바다에 둘러싸인 섬이 됩니다.
			var d := Vector2(x + 0.5, z + 0.5).distance_to(center) / (SIZE_X * 0.5)
			var h := 14.0 + noise.get_noise_2d(x, z) * 6.0 + maxf(hills.get_noise_2d(x, z), 0.0) * 16.0
			h -= smoothstep(0.55, 1.0, d) * 14.0
			var ds := Vector2(x + 0.5, z + 0.5).distance_to(center)
			h = lerpf(spawn_h, h, smoothstep(7.0, 13.0, ds))
			var top := clampi(int(h), 2, SIZE_Y - 12)
			var beach := top <= SEA_LEVEL
			for y in top + 1:
				var b := STONE
				if y == top:
					b = SAND if beach else GRASS
				elif y >= top - 3:
					b = SAND if beach else DIRT
				blocks[_idx(x, y, z)] = b


func _plant_trees() -> void:
	for x in range(3, SIZE_X - 3):
		for z in range(3, SIZE_Z - 3):
			if rng.randf() > 0.014:
				continue
			if Vector2(x - SIZE_X / 2, z - SIZE_Z / 2).length() < 9.0:
				continue # 스폰 지점은 비워둡니다
			var top := top_y(x, z)
			if top < 0 or blocks[_idx(x, top, z)] != GRASS or top + 9 >= SIZE_Y:
				continue
			var th := rng.randi_range(4, 6)
			for dy in range(1, th + 1):
				blocks[_idx(x, top + dy, z)] = LOG
			for ly in range(th - 1, th + 3):
				var r := 2 if ly <= th else 1
				for lx in range(-r, r + 1):
					for lz in range(-r, r + 1):
						var corner := absi(lx) == r and absi(lz) == r
						if corner and (ly > th or rng.randf() < 0.5):
							continue
						var i := _idx(x + lx, top + ly, z + lz)
						if blocks[i] == AIR:
							blocks[i] = LEAVES


func _add_ocean() -> void:
	# 반투명 바다
	var water := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1200, 1200)
	var wm := StandardMaterial3D.new()
	wm.albedo_color = Color(0.18, 0.42, 0.85, 0.62)
	wm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wm.roughness = 0.08
	wm.metallic_specular = 0.8
	wm.cull_mode = BaseMaterial3D.CULL_DISABLED
	plane.material = wm
	water.mesh = plane
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.position = Vector3(SIZE_X * 0.5, SEA_LEVEL + 0.85, SIZE_Z * 0.5)
	add_child(water)

	# 월드 바깥 바다 밑바닥 (모래)
	var floor_mesh := MeshInstance3D.new()
	var fplane := PlaneMesh.new()
	fplane.size = Vector2(1200, 1200)
	var fm := StandardMaterial3D.new()
	fm.albedo_texture = ImageTexture.create_from_image(atlas.get_region(Rect2i(T_SAND * TILE_PX, 0, TILE_PX, TILE_PX)))
	fm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	fm.uv1_scale = Vector3(1200, 1200, 1)
	fm.roughness = 1.0
	fplane.material = fm
	floor_mesh.mesh = fplane
	floor_mesh.position = Vector3(SIZE_X * 0.5, 2.98, SIZE_Z * 0.5)
	add_child(floor_mesh)

	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	cs.position.y = 3.0
	body.add_child(cs)
	add_child(body)


# ---------------------------------------------------------------- 메시

func _create_chunk(c: Vector2i) -> void:
	var mi := MeshInstance3D.new()
	mi.material_override = material
	add_child(mi)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	body.add_child(cs)
	add_child(body)
	chunks[c] = [mi, cs]
	_rebuild_chunk(c)


func _rebuild_chunk(c: Vector2i) -> void:
	var mesh := _build_mesh(c)
	var parts: Array = chunks[c]
	parts[0].mesh = mesh
	parts[1].shape = mesh.create_trimesh_shape() if mesh else null


func _is_opaque(x: int, y: int, z: int) -> bool:
	if y < 0:
		return true
	if x < 0 or x >= SIZE_X or z < 0 or z >= SIZE_Z or y >= SIZE_Y:
		return false
	return blocks[x + z * SIZE_X + y * SIZE_X * SIZE_Z] != AIR


func _build_mesh(c: Vector2i) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var tile_w := 1.0 / TILE_COUNT
	var x0 := c.x * CHUNK
	var z0 := c.y * CHUNK
	for y in SIZE_Y:
		for z in range(z0, z0 + CHUNK):
			for x in range(x0, x0 + CHUNK):
				var b := blocks[x + z * SIZE_X + y * SIZE_X * SIZE_Z]
				if b == AIR:
					continue
				var origin := Vector3(x, y, z)
				for f in 6:
					var n: Vector3i = FACE_NORMALS[f]
					if _is_opaque(x + n.x, y + n.y, z + n.z):
						continue
					var tile := _tile_for(b, f)
					var corners: Array = FACE_CORNERS[f]
					var base := verts.size()
					var nf := Vector3(n)
					for i in 4:
						verts.append(origin + corners[i])
						normals.append(nf)
						var uv: Vector2 = FACE_UVS[i]
						uvs.append(Vector2((tile + 0.002 + uv.x * 0.996) * tile_w, 0.002 + uv.y * 0.996))
					indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _tile_for(b: int, face: int) -> int:
	match b:
		GRASS:
			return T_GRASS_TOP if face == 0 else (T_DIRT if face == 1 else T_GRASS_SIDE)
		DIRT:
			return T_DIRT
		STONE:
			return T_STONE
		SAND:
			return T_SAND
		LOG:
			return T_LOG_TOP if face <= 1 else T_LOG_SIDE
		LEAVES:
			return T_LEAVES
		PLANKS:
			return T_PLANKS
	return T_STONE


# ---------------------------------------------------------------- 픽셀 텍스처

func _make_material() -> void:
	atlas = Image.create_empty(TILE_PX * TILE_COUNT, TILE_PX, false, Image.FORMAT_RGBA8)
	var trng := RandomNumberGenerator.new()
	trng.seed = 7
	for t in TILE_COUNT:
		for py in TILE_PX:
			for px in TILE_PX:
				atlas.set_pixel(t * TILE_PX + px, py, _tile_pixel(t, px, py, trng))
	material = StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(atlas)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.roughness = 1.0


func _vary(c: Color, a: float) -> Color:
	return c.lightened(a) if a > 0.0 else c.darkened(-a)


func _tile_pixel(t: int, px: int, py: int, r: RandomNumberGenerator) -> Color:
	var n := r.randf_range(-1.0, 1.0)
	var grass := Color(0.36, 0.62, 0.21)
	var dirt := Color(0.53, 0.37, 0.23)
	var bark := Color(0.40, 0.29, 0.17)
	match t:
		T_GRASS_TOP:
			return _vary(grass, n * 0.12)
		T_GRASS_SIDE:
			var edge := 3 + (px * 7 + px / 3) % 3
			return _vary(grass, n * 0.12) if py < edge else _vary(dirt, n * 0.1)
		T_DIRT:
			return _vary(dirt, n * 0.1)
		T_STONE:
			var s := Color(0.52, 0.52, 0.53)
			if r.randf() < 0.14:
				s = Color(0.40, 0.40, 0.42)
			return _vary(s, n * 0.06)
		T_SAND:
			return _vary(Color(0.88, 0.82, 0.58), n * 0.05)
		T_LOG_SIDE:
			var c := bark.darkened(0.25) if (px % 4 == 0 or (px + py) % 7 == 0) else bark
			return _vary(c, n * 0.06)
		T_LOG_TOP:
			var d := maxf(absf(px - 7.5), absf(py - 7.5))
			if d > 6.5:
				return _vary(bark, n * 0.06)
			var ring := Color(0.72, 0.57, 0.35) if int(d) % 2 == 0 else Color(0.62, 0.48, 0.28)
			return _vary(ring, n * 0.04)
		T_LEAVES:
			var l := Color(0.20, 0.50, 0.15)
			if r.randf() < 0.22:
				l = Color(0.11, 0.32, 0.09)
			return _vary(l, n * 0.1)
		T_PLANKS:
			var p := Color(0.72, 0.56, 0.33)
			var seam := 8 if (py / 4) % 2 == 0 else 0
			if py % 4 == 3 or px == seam:
				p = p.darkened(0.3)
			return _vary(p, n * 0.05)
	return Color.MAGENTA
