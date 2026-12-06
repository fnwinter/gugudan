extends RefCounted
## 음원 파일 없이 코드로 합성하는 효과음 모음.

const RATE := 22050

static var _cache := {}


static func stream(sound: String) -> AudioStreamWAV:
	if not _cache.has(sound):
		_cache[sound] = _wav(_make(sound))
	return _cache[sound]


## 한 번 재생하고 스스로 사라지는 효과음. pos 를 주면 그 위치에서 들리는 3D 소리.
static func play(parent: Node, sound: String, pos: Variant = null, volume_db := 0.0, pitch := 1.0) -> void:
	var sp: Node
	if pos == null:
		var p2 := AudioStreamPlayer.new()
		p2.stream = stream(sound)
		p2.volume_db = volume_db
		p2.pitch_scale = pitch
		sp = p2
	else:
		var p3 := AudioStreamPlayer3D.new()
		p3.stream = stream(sound)
		p3.volume_db = volume_db
		p3.pitch_scale = pitch
		p3.max_distance = 50.0
		p3.unit_size = 8.0
		sp = p3
	parent.add_child(sp)
	if pos != null:
		sp.global_position = pos
	sp.finished.connect(sp.queue_free)
	sp.play()


static func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav


static func _make(sound: String) -> PackedFloat32Array:
	var length: float = {"gunshot": 0.14, "pop": 0.09, "hurt": 0.25, "explosion": 1.2,
		"fuse": 1.4, "bow": 0.18, "hit": 0.1}.get(sound, 0.1)
	var n := int(RATE * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	var phase := 0.0
	for i in n:
		var t := float(i) / RATE
		var noise := randf_range(-1.0, 1.0)
		var v := 0.0
		match sound:
			"gunshot":
				lp = lerpf(lp, noise, 0.35)
				v = lp * exp(-t * 38.0) * 1.4 + sin(TAU * 90.0 * t) * exp(-t * 30.0) * 0.8
			"pop":
				phase += TAU * lerpf(500.0, 1300.0, t / length) / RATE
				v = sin(phase) * exp(-t * 30.0) * 0.8
			"hurt":
				# 짧은 "윽" — 내려가는 사각파
				phase += TAU * lerpf(320.0, 130.0, t / length) / RATE
				v = signf(sin(phase)) * 0.35 * exp(-t * 9.0) + noise * 0.1 * exp(-t * 20.0)
			"explosion":
				lp = lerpf(lp, noise, 0.06)
				lp2 = lerpf(lp2, lp, 0.3)
				v = lp2 * 6.0 * exp(-t * 3.5) + sin(TAU * 45.0 * t) * exp(-t * 6.0) * 0.8
			"fuse":
				# 치이이익 — 점점 커지는 쉿 소리
				lp = lerpf(lp, noise, 0.5)
				v = (noise - lp) * 0.5 * (0.2 + 0.8 * t / length)
			"bow":
				phase += TAU * lerpf(260.0, 190.0, t / length) / RATE
				v = sin(phase) * exp(-t * 18.0) * 0.6 + noise * exp(-t * 90.0) * 0.4
			"hit":
				lp = lerpf(lp, noise, 0.2)
				v = lp * exp(-t * 40.0) * 1.5
		out[i] = v * 0.9
	return out
