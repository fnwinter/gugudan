extends Node3D
## 게임 진입점: 하늘/해/달/구름, 낮밤 순환, 몹 스폰, 월드, 주인공, HUD 를 구성합니다.

const World := preload("res://scripts/world.gd")
const Player := preload("res://scripts/player.gd")
const Mob := preload("res://scripts/mob.gd")

const DAY_LENGTH := 240.0 # 하루(낮+밤) 길이, 초
const FAST_TIME_SCALE := 20.0
const MAX_MOBS := 16
# 해가 뜨는 방향과 궤도 기울기
const SUNRISE_DIR := Vector3(-0.31, 0.0, 0.95)
const ORBIT_TILT := 0.44 # 약 25도 → 한낮 고도 약 65도

const SKY_SHADER := """
shader_type sky;
uniform vec3 top_color;
uniform vec3 horizon_color;
uniform vec3 bottom_color;
uniform float star_strength;

float hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 45.164))) * 43758.5453);
}

void sky() {
	float y = EYEDIR.y;
	vec3 col = mix(horizon_color, top_color, smoothstep(0.0, 0.55, y));
	col = mix(col, bottom_color, 1.0 - smoothstep(-0.3, 0.0, y));
	if (star_strength > 0.0 && y > 0.0) {
		// 네모난 픽셀 별
		vec3 cell = floor(EYEDIR * 160.0);
		float h = hash(cell);
		float twinkle = 0.7 + 0.3 * sin(TIME * 2.0 + h * 60.0);
		col += vec3(step(0.9965, h) * smoothstep(0.0, 0.25, y) * twinkle * star_strength);
	}
	COLOR = col;
}
"""

const SUN_SHADER := """
shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec3 core_color = vec3(1.0, 0.98, 0.78);
uniform vec3 glow_color = vec3(1.0, 0.82, 0.4);
uniform float glow_amount = 0.45;
uniform bool craters = false;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void fragment() {
	vec2 p = abs(UV - 0.5) * 2.0;
	float d = max(p.x, p.y);            // 네모난 해/달
	float core = step(d, 0.42);
	float glow = (1.0 - smoothstep(0.42, 1.0, d)) * glow_amount;
	vec3 c = core_color;
	if (craters && hash(floor(UV * 10.0)) > 0.72) {
		c *= 0.78;
	}
	ALBEDO = mix(glow_color, c, core);
	ALPHA = max(core, glow);
}
"""

var world
var player
var env: Environment
var sky_mat: ShaderMaterial
var sun_light: DirectionalLight3D
var sun_mesh: MeshInstance3D
var moon_mesh: MeshInstance3D
var cloud_mat: StandardMaterial3D
var clouds: Array[MeshInstance3D] = []
var hotbar_slots: Array[PanelContainer] = []
var slot_style: StyleBoxFlat
var slot_style_selected: StyleBoxFlat
var clock_label: Label
var meat_label: Label
var hearts: Array[TextureRect] = []
var heart_textures := {}
var item_icons := {}
var damage_flash: ColorRect
var death_screen: Control
var death_countdown: Label

var time_of_day := 0.067 # 0 = 해돋이, 0.25 = 한낮, 0.5 = 해질녘, 0.75 = 한밤
var fast_time := false
var sun_height := 0.0
var spawn_timer := 0.0
var was_night := false

var screenshot_path := ""
var frame := 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshot="):
			screenshot_path = arg.get_slice("=", 1)
		elif arg.begins_with("--time="):
			time_of_day = float(arg.get_slice("=", 1))

	_setup_input()
	_setup_sky_and_sun()
	_setup_clouds()

	world = World.new()
	add_child(world)
	world.generate()

	player = Player.new()
	player.world = world
	add_child(player)
	player.global_position = world.spawn_position()

	_build_hud()
	player.selection_changed.connect(_on_selection_changed)
	player.meat_changed.connect(_on_meat_changed)
	player.health_changed.connect(_on_health_changed)
	player.hurt.connect(_on_player_hurt)
	player.died.connect(func(): death_screen.visible = true)
	player.respawned.connect(func(): death_screen.visible = false)
	_on_health_changed(player.health, player.MAX_HEALTH)
	_on_selection_changed(0)
	_update_day_night(0.0)

	if screenshot_path.is_empty():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _setup_input() -> void:
	var actions := {
		"move_forward": [KEY_W, KEY_UP],
		"move_back": [KEY_S, KEY_DOWN],
		"move_left": [KEY_A, KEY_LEFT],
		"move_right": [KEY_D, KEY_RIGHT],
		"jump": [KEY_SPACE],
		"sprint": [KEY_SHIFT],
	}
	for action in actions:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for key in actions[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_T:
			fast_time = not fast_time
		elif event.keycode == KEY_N:
			# 낮 ↔ 밤 바로 넘기기
			time_of_day = 0.55 if sun_height > 0.0 else 0.02


func _setup_sky_and_sun() -> void:
	var shader := Shader.new()
	shader.code = SKY_SHADER
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = shader
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_density = 0.006
	env.fog_sky_affect = 0.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# 햇빛/달빛 (그림자 포함) — 해가 지면 달 쪽으로 방향이 바뀝니다
	sun_light = DirectionalLight3D.new()
	sun_light.shadow_enabled = true
	sun_light.directional_shadow_max_distance = 70.0
	sun_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(sun_light)

	var body_shader := Shader.new()
	body_shader.code = SUN_SHADER
	sun_mesh = _sky_quad(body_shader, 34.0)
	moon_mesh = _sky_quad(body_shader, 26.0)
	var mm: ShaderMaterial = moon_mesh.material_override
	mm.set_shader_parameter("core_color", Vector3(0.9, 0.92, 0.98))
	mm.set_shader_parameter("glow_color", Vector3(0.6, 0.7, 0.9))
	mm.set_shader_parameter("glow_amount", 0.2)
	mm.set_shader_parameter("craters", true)


func _sky_quad(shader: Shader, size: float) -> MeshInstance3D:
	var sm := ShaderMaterial.new()
	sm.shader = shader
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = sm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func _setup_clouds() -> void:
	cloud_mat = StandardMaterial3D.new()
	cloud_mat.albedo_color = Color(1, 1, 1, 0.85)
	cloud_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cloud_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var r := RandomNumberGenerator.new()
	r.seed = 99
	for i in 40:
		var box := BoxMesh.new()
		box.size = Vector3(r.randi_range(2, 6) * 4, 3, r.randi_range(2, 4) * 4)
		var c := MeshInstance3D.new()
		c.mesh = box
		c.material_override = cloud_mat
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c.position = Vector3(r.randf_range(-160, 260), 62, r.randf_range(-160, 260))
		add_child(c)
		clouds.append(c)


func _process(delta: float) -> void:
	if Engine.get_frames_drawn() % 30 == 0:
		print("DBG drawn=", Engine.get_frames_drawn(), " t=", Time.get_ticks_msec())
	for c in clouds:
		c.position.x += delta * 1.5
		if c.position.x > 260:
			c.position.x -= 420

	_update_day_night(delta)
	_update_mobs(delta)
	if player.dead:
		death_countdown.text = "%d초 후 가운데에서 다시 시작합니다" % ceili(player.respawn_timer)

	if not screenshot_path.is_empty():
		frame += 1
		if frame == 240:
			get_viewport().get_texture().get_image().save_png(screenshot_path)
			get_tree().quit()


# ---------------------------------------------------------------- 낮과 밤

func _sun_direction() -> Vector3:
	var east := SUNRISE_DIR.normalized()
	var side := east.cross(Vector3.UP).normalized()
	var up := Vector3.UP * cos(ORBIT_TILT) + side * sin(ORBIT_TILT)
	var a := time_of_day * TAU
	return (east * cos(a) + up * sin(a)).normalized()


func _update_day_night(delta: float) -> void:
	time_of_day = fposmod(time_of_day + delta / DAY_LENGTH * (FAST_TIME_SCALE if fast_time else 1.0), 1.0)
	var sun_dir := _sun_direction()
	sun_height = sun_dir.y

	var day := smoothstep(-0.12, 0.25, sun_height)          # 0 = 밤, 1 = 낮
	var dusk := 1.0 - smoothstep(0.0, 0.3, absf(sun_height)) # 해 뜰 때/질 때 노을

	var top := Color(0.02, 0.03, 0.09).lerp(Color(0.22, 0.48, 0.92), day)
	var horizon := Color(0.05, 0.07, 0.16).lerp(Color(0.66, 0.82, 0.97), day)
	horizon = horizon.lerp(Color(0.98, 0.55, 0.32), dusk * 0.65)
	sky_mat.set_shader_parameter("top_color", Vector3(top.r, top.g, top.b))
	sky_mat.set_shader_parameter("horizon_color", Vector3(horizon.r, horizon.g, horizon.b))
	var bottom := horizon.darkened(0.5)
	sky_mat.set_shader_parameter("bottom_color", Vector3(bottom.r, bottom.g, bottom.b))
	sky_mat.set_shader_parameter("star_strength", 1.0 - smoothstep(-0.2, 0.05, sun_height))

	env.fog_light_color = horizon
	env.ambient_light_color = Color(0.22, 0.27, 0.45).lerp(Color(0.62, 0.72, 0.9), day)
	env.ambient_light_energy = lerpf(0.45, 0.9, day)
	cloud_mat.albedo_color = Color(0.22, 0.25, 0.35, 0.8).lerp(Color(1, 1, 1, 0.85), day)
	cloud_mat.albedo_color = cloud_mat.albedo_color.lerp(Color(1.0, 0.7, 0.55, 0.85), dusk * 0.5 * day)

	# 해가 떠 있으면 햇빛, 지면 달빛
	var light_dir := sun_dir if sun_height > 0.0 else -sun_dir
	sun_light.global_basis = Basis.looking_at(-light_dir, Vector3.UP)
	if sun_height > 0.0:
		sun_light.light_color = Color(1.0, 0.95, 0.84).lerp(Color(1.0, 0.55, 0.3), dusk)
		sun_light.light_energy = 1.25 * smoothstep(0.0, 0.15, sun_height)
	else:
		sun_light.light_color = Color(0.6, 0.7, 1.0)
		sun_light.light_energy = 0.3 * smoothstep(0.0, 0.15, -sun_height)

	var cam := get_viewport().get_camera_3d()
	if cam:
		sun_mesh.global_position = cam.global_position + sun_dir * 300.0
		sun_mesh.look_at(cam.global_position, Vector3.UP)
		moon_mesh.global_position = cam.global_position - sun_dir * 300.0
		moon_mesh.look_at(cam.global_position, Vector3.UP)

	if clock_label:
		var minutes := int(fposmod(time_of_day * 24.0 + 6.0, 24.0) * 60.0)
		var label := "낮" if sun_height > 0.0 else "밤"
		clock_label.text = "%s %02d:%02d%s\n몹 %d" % [label, minutes / 60, minutes % 60,
			"  ▶▶" if fast_time else "", get_tree().get_node_count_in_group("mobs")]


# ---------------------------------------------------------------- 몹

func _update_mobs(delta: float) -> void:
	var night := sun_height < -0.05
	var mobs := get_tree().get_nodes_in_group("mobs")
	if night:
		if not was_night:
			# 밤이 시작되면 한 무리가 한꺼번에 나타납니다
			for i in 6:
				_try_spawn()
		spawn_timer -= delta
		if spawn_timer <= 0.0 and mobs.size() < MAX_MOBS:
			spawn_timer = 1.5
			_try_spawn()
	was_night = night

	var sunny := sun_height > 0.08
	for m in mobs:
		# 해가 뜨면 좀비와 스켈레톤은 불타 사라지고, 크리퍼는 남습니다
		if sunny and m.kind != Mob.Kind.CREEPER:
			m.ignite(randf() * 5.0)
		if m.global_position.distance_to(player.global_position) > 80.0:
			m.queue_free()


func _try_spawn() -> void:
	if get_tree().get_node_count_in_group("mobs") >= MAX_MOBS:
		return
	for attempt in 12:
		var a := randf() * TAU
		var d := randf_range(12.0, 26.0)
		var x := floori(player.global_position.x + cos(a) * d)
		var z := floori(player.global_position.z + sin(a) * d)
		if x < 2 or z < 2 or x >= World.SIZE_X - 2 or z >= World.SIZE_Z - 2:
			continue
		var top: int = world.top_y(x, z)
		var b: int = world.get_block(Vector3i(x, top, z))
		if top < World.SEA_LEVEL or b == World.LEAVES or b == World.LOG:
			continue
		var mob := Mob.new()
		mob.kind = randi() % 3
		mob.world = world
		add_child(mob)
		mob.global_position = Vector3(x + 0.5, top + 1.05, z + 0.5)
		return


# ---------------------------------------------------------------- HUD

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Apple SD Gothic Neo", "Malgun Gothic", "Noto Sans CJK KR", "sans-serif"])
	var theme := Theme.new()
	theme.default_font = font
	theme.default_font_size = 16
	theme.set_color("font_outline_color", "Label", Color(0, 0, 0, 0.8))
	theme.set_constant("outline_size", "Label", 4)
	root.theme = theme
	layer.add_child(root)

	var cross := Label.new()
	cross.text = "+"
	cross.add_theme_font_size_override("font_size", 30)
	cross.grow_horizontal = Control.GROW_DIRECTION_BOTH
	cross.grow_vertical = Control.GROW_DIRECTION_BOTH
	cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	root.add_child(cross)

	var help := Label.new()
	help.text = "WASD 이동 · Space 점프 · Shift 달리기 · 마우스 시점\n1 기관총(좌클릭 꾹: 연사) · 2~8 블록(좌클릭 부수기 · 우클릭 놓기) · 휠 선택 · V 1인칭/3인칭 · Esc 마우스 해제\nT 시간 빨리 감기 · N 낮/밤 바로 전환 · F 고기 먹기(하트 +2)"
	help.position = Vector2(16, 12)
	root.add_child(help)

	clock_label = Label.new()
	clock_label.add_theme_font_size_override("font_size", 20)
	clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	clock_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	clock_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_KEEP_SIZE, 16)
	root.add_child(clock_label)

	meat_label = Label.new()
	meat_label.text = "고기 0"
	meat_label.add_theme_font_size_override("font_size", 24)
	meat_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.68))
	meat_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	meat_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_KEEP_SIZE, 16)
	root.add_child(meat_label)

	# 맞았을 때 화면이 빨갛게 번쩍
	damage_flash = ColorRect.new()
	damage_flash.color = Color(0.8, 0.0, 0.0, 0.0)
	damage_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	damage_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(damage_flash)

	# 죽었을 때 화면
	death_screen = ColorRect.new()
	death_screen.color = Color(0.45, 0.0, 0.0, 0.5)
	death_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	death_screen.visible = false
	root.add_child(death_screen)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	death_screen.add_child(box)
	var title := Label.new()
	title.text = "죽었습니다!"
	title.add_theme_font_size_override("font_size", 56)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	death_countdown = Label.new()
	death_countdown.add_theme_font_size_override("font_size", 22)
	death_countdown.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(death_countdown)

	slot_style = StyleBoxFlat.new()
	slot_style.bg_color = Color(0, 0, 0, 0.58)
	slot_style.set_border_width_all(2)
	slot_style.border_color = Color(0.3, 0.3, 0.3, 0.8)
	slot_style.set_content_margin_all(3)
	slot_style_selected = slot_style.duplicate()
	slot_style_selected.border_color = Color(1, 1, 1)
	slot_style_selected.bg_color = Color(0.18, 0.18, 0.18, 0.78)

	# 아래쪽: 하트 줄 + 핫바
	var bottom := VBoxContainer.new()
	bottom.add_theme_constant_override("separation", 6)
	bottom.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_KEEP_SIZE, 16)
	root.add_child(bottom)
	var heart_row := HBoxContainer.new()
	heart_row.add_theme_constant_override("separation", 2)
	bottom.add_child(heart_row)
	for key in ["full", "half", "empty"]:
		heart_textures[key] = _make_heart_texture(key)
	for i in int(player.MAX_HEALTH / 2):
		var h := TextureRect.new()
		h.texture = heart_textures["full"]
		h.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		h.custom_minimum_size = Vector2(27, 24)
		h.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		heart_row.add_child(h)
		hearts.append(h)
	_make_item_icons()
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 4)
	bottom.add_child(bar)
	for i in player.hotbar.size():
		var slot := PanelContainer.new()
		slot.custom_minimum_size = Vector2(60, 66)
		slot.tooltip_text = "%d  %s" % [i + 1, player.item_name(i)]

		# 아이콘 + 숫자 + 이름으로 구성된 칸
		var content := Control.new()
		content.custom_minimum_size = Vector2(54, 60)
		slot.add_child(content)

		var icon := TextureRect.new()
		icon.texture = item_icons.get(player.hotbar[i])
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.set_anchors_preset(Control.PRESET_FULL_RECT)
		icon.offset_left = 2
		icon.offset_top = 13
		icon.offset_right = -2
		icon.offset_bottom = -15
		content.add_child(icon)

		var number := Label.new()
		number.text = str(i + 1)
		number.add_theme_font_size_override("font_size", 13)
		number.add_theme_color_override("font_color", Color(1.0, 0.9, 0.45))
		number.position = Vector2(4, 0)
		content.add_child(number)

		var caption := Label.new()
		caption.text = player.item_name(i)
		caption.add_theme_font_size_override("font_size", 11)
		caption.add_theme_color_override("font_color", Color(1, 1, 1, 0.88))
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		caption.offset_top = -15
		content.add_child(caption)

		bar.add_child(slot)
		hotbar_slots.append(slot)


func _on_selection_changed(index: int) -> void:
	for i in hotbar_slots.size():
		hotbar_slots[i].add_theme_stylebox_override("panel", slot_style_selected if i == index else slot_style)


func _on_meat_changed(count: int) -> void:
	meat_label.text = "고기 %d" % count
	# 주울 때 살짝 커졌다 돌아오는 효과
	meat_label.pivot_offset = meat_label.size * 0.5
	meat_label.scale = Vector2.ONE * 1.3
	create_tween().tween_property(meat_label, "scale", Vector2.ONE, 0.2)


# ---------------------------------------------------------------- 핫바 아이콘

## 핫바에 쓰일 아이콘을 모두 만듭니다. 블록은 실제 월드 텍스처로 큐브를 그립니다.
func _make_item_icons() -> void:
	item_icons.clear()
	item_icons[Player.GUN] = _make_gun_icon()
	for block in [World.GRASS, World.DIRT, World.STONE, World.SAND,
			World.LOG, World.LEAVES, World.PLANKS]:
		item_icons[block] = _make_block_icon(block)


func _tile_image(tile: int) -> Image:
	return world.atlas.get_region(Rect2i(tile * World.TILE_PX, 0, World.TILE_PX, World.TILE_PX))


## 아이소메트릭 큐브 아이콘 (위/왼쪽/오른쪽 면에 실제 블록 텍스처 사용)
func _make_block_icon(block: int) -> Texture2D:
	var top_img := _tile_image(world._tile_for(block, 0))
	var side_img := _tile_image(world._tile_for(block, 2))
	var size := 32
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	# 위쪽 다이아몬드와 아래쪽으로 이어지는 두 면의 꼭짓점
	var top := Vector2(16, 1.5)
	var right := Vector2(30.5, 10.25)
	var middle := Vector2(16, 19)
	var left := Vector2(1.5, 10.25)
	var left_down := Vector2(1.5, 21.75)
	var bottom := Vector2(16, 30.5)
	for y in size:
		for x in size:
			var p := Vector2(x + 0.5, y + 0.5)
			var uv = _face_uv(p, top, right - top, left - top)
			if uv != null:
				var tuv: Vector2 = uv
				var c := _sample_tile(top_img, tuv)
				img.set_pixel(x, y, c.darkened(0.18) if _face_edge(tuv) else c)
				continue
			uv = _face_uv(p, left, middle - left, left_down - left)
			if uv != null:
				var luv: Vector2 = uv
				var c := _sample_tile(side_img, luv)
				img.set_pixel(x, y, c.darkened(0.3) if _face_edge(luv) else c.darkened(0.12))
				continue
			uv = _face_uv(p, middle, right - middle, bottom - middle)
			if uv != null:
				var ruv: Vector2 = uv
				var c := _sample_tile(side_img, ruv)
				img.set_pixel(x, y, c.darkened(0.42) if _face_edge(ruv) else c.darkened(0.3))
	return ImageTexture.create_from_image(_outline_image(img, Color(0.03, 0.03, 0.04)))


## 평행사변형 안의 점을 (u, v) 로 변환합니다. 밖이면 null.
func _face_uv(p: Vector2, origin: Vector2, e1: Vector2, e2: Vector2) -> Variant:
	var det := e1.x * e2.y - e1.y * e2.x
	if absf(det) < 0.0001:
		return null
	var d := p - origin
	var u := (d.x * e2.y - d.y * e2.x) / det
	var v := (e1.x * d.y - e1.y * d.x) / det
	if u < 0.0 or u > 1.0 or v < 0.0 or v > 1.0:
		return null
	return Vector2(u, v)


func _face_edge(uv: Vector2) -> bool:
	var m := 0.06
	return uv.x < m or uv.x > 1.0 - m or uv.y < m or uv.y > 1.0 - m


func _sample_tile(img: Image, uv: Vector2) -> Color:
	var last := World.TILE_PX - 1
	var x := clampi(int(uv.x * last), 0, last)
	var y := clampi(int(uv.y * last), 0, last)
	return img.get_pixel(x, y)


## 픽셀 아트 기관총 아이콘
func _make_gun_icon() -> Texture2D:
	var img := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var metal := Color(0.48, 0.5, 0.55)
	var dark := Color(0.16, 0.16, 0.18)
	var stock := Color(0.55, 0.35, 0.18)
	var olive := Color(0.34, 0.38, 0.18)
	_fill_rect(img, Rect2i(18, 10, 12, 1), dark)             # 총열 위
	_fill_rect(img, Rect2i(18, 11, 12, 3), metal)            # 총열
	_fill_rect(img, Rect2i(13, 10, 8, 6), dark.lightened(0.1)) # 냉각 덮개
	_fill_rect(img, Rect2i(13, 11, 8, 1), metal)
	_fill_rect(img, Rect2i(7, 12, 13, 5), dark)              # 몸통
	_fill_rect(img, Rect2i(1, 14, 7, 5), stock)              # 개머리판
	_fill_rect(img, Rect2i(1, 14, 7, 1), stock.lightened(0.18))
	_fill_rect(img, Rect2i(9, 17, 4, 6), Color(0.12, 0.12, 0.13)) # 손잡이
	_fill_rect(img, Rect2i(14, 17, 5, 5), olive)             # 탄창
	_fill_rect(img, Rect2i(16, 6, 2, 5), dark)               # 가늠쇠
	_fill_rect(img, Rect2i(26, 8, 2, 3), dark)               # 가늠쇠
	_fill_rect(img, Rect2i(29, 12, 2, 2), Color(1.0, 0.84, 0.35)) # 총구 화염
	return ImageTexture.create_from_image(_outline_image(img, Color(0.02, 0.02, 0.03)))


func _fill_rect(img: Image, rect: Rect2i, color: Color) -> void:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
				img.set_pixel(x, y, color)


## 실루엣 바깥 한 픽셀을 어둡게 둘러 아이콘이 배경과 구분되게 합니다.
func _outline_image(img: Image, color: Color) -> Image:
	var out := img.duplicate()
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.0:
				continue
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var q: Vector2i = Vector2i(x, y) + d
				if q.x >= 0 and q.y >= 0 and q.x < img.get_width() and q.y < img.get_height() \
						and img.get_pixelv(q).a > 0.0:
					out.set_pixel(x, y, color)
					break
	return out


## 픽셀 하트 (7x6)
func _make_heart_texture(kind: String) -> ImageTexture:
	var rows := [".##.##.", "#######", "#######", ".#####.", "..###..", "...#..."]
	var img := Image.create_empty(9, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var red := Color(0.9, 0.1, 0.12)
	var empty := Color(0.18, 0.12, 0.12, 0.85)
	for y in rows.size():
		for x in 7:
			if rows[y][x] != "#":
				continue
			var filled := kind == "full" or (kind == "half" and x <= 3)
			var c := red if filled else empty
			if filled and x == 1 and y == 1:
				c = Color(1.0, 0.75, 0.75) # 반짝이
			img.set_pixel(x + 1, y + 1, c)
	# 검은 테두리
	var outlined := img.duplicate()
	for y in 8:
		for x in 9:
			if img.get_pixel(x, y).a > 0.0:
				continue
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var q: Vector2i = Vector2i(x, y) + d
				if q.x >= 0 and q.y >= 0 and q.x < 9 and q.y < 8 and img.get_pixelv(q).a > 0.0:
					outlined.set_pixel(x, y, Color(0.05, 0.02, 0.02))
					break
	return ImageTexture.create_from_image(outlined)


func _on_health_changed(health: float, max_health: float) -> void:
	for i in hearts.size():
		var hp := health - i * 2.0
		hearts[i].texture = heart_textures["full" if hp >= 2.0 else ("half" if hp >= 1.0 else "empty")]


func _on_player_hurt() -> void:
	damage_flash.color.a = 0.35
	create_tween().tween_property(damage_flash, "color:a", 0.0, 0.35)
