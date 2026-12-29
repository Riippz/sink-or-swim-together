class_name SfxBus
extends Node
## Lightweight procedural placeholder SFX bus using AudioStreamGenerator.
## Generates short synth/noise cues at runtime with per-cue cooldowns (no external audio files).

const MIX_RATE: float = 22050.0
const POOL_SIZE: int = 4

const COOLDOWNS_MSEC: Dictionary = {
	"leak_spawn": 250,
	"repair_tick": 180,
	"repair_complete": 250,
	"bilge_pump": 350,
	"torpedo_fire": 250,
	"hull_breach": 500,
}

@export var master_volume_db: float = -8.0

var _players: Array[AudioStreamPlayer] = []
var _next_player_idx: int = 0
var _last_played_msec: Dictionary = {}


## Safe static helper to trigger a cue from any node currently inside the SceneTree.
static func play(tree: SceneTree, cue_name: String) -> void:
	if tree == null:
		return
	var bus := tree.get_first_node_in_group("sfx_bus") as SfxBus
	if bus and bus.is_inside_tree():
		bus.play_cue(cue_name)


func _ready() -> void:
	add_to_group("sfx_bus")
	for i in range(POOL_SIZE):
		var player := AudioStreamPlayer.new()
		var gen := AudioStreamGenerator.new()
		gen.mix_rate = MIX_RATE
		gen.buffer_length = 0.36
		player.stream = gen
		player.volume_db = master_volume_db
		add_child(player)
		_players.append(player)


func play_cue(cue_name: String) -> void:
	if not is_inside_tree() or _players.is_empty():
		return

	var now_msec: int = Time.get_ticks_msec()
	var cooldown: int = int(COOLDOWNS_MSEC.get(cue_name, 150))
	var last_msec: int = int(_last_played_msec.get(cue_name, -99999))
	if now_msec - last_msec < cooldown:
		return
	_last_played_msec[cue_name] = now_msec

	var frames := _synthesize_cue(cue_name)
	if frames.is_empty():
		return

	var player := _players[_next_player_idx]
	_next_player_idx = (_next_player_idx + 1) % _players.size()

	player.stop()
	player.play()
	var playback := player.get_stream_playback() as AudioStreamGeneratorPlayback
	if playback:
		playback.clear_buffer()
		var count: int = mini(frames.size(), playback.get_frames_available())
		if count > 0:
			if count < frames.size():
				frames.resize(count)
			playback.push_buffer(frames)


func _synthesize_cue(cue_name: String) -> PackedVector2Array:
	match cue_name:
		"leak_spawn":
			return _gen_leak_spawn()
		"repair_tick":
			return _gen_repair_tick()
		"repair_complete":
			return _gen_repair_complete()
		"bilge_pump":
			return _gen_bilge_pump()
		"torpedo_fire":
			return _gen_torpedo_fire()
		"hull_breach":
			return _gen_hull_breach()
		_:
			return PackedVector2Array()


func _gen_leak_spawn() -> PackedVector2Array:
	# Low metallic hull impact + brief water hiss burst.
	var duration: float = 0.24
	var n: int = int(MIX_RATE * duration)
	var buf := PackedVector2Array()
	buf.resize(n)
	var phase: float = 0.0
	for i in range(n):
		var t: float = float(i) / MIX_RATE
		var env: float = exp(-t * 14.0)
		var freq: float = lerpf(150.0, 52.0, clampf(t / 0.14, 0.0, 1.0))
		phase += TAU * freq / MIX_RATE
		var thud: float = sin(phase) * env * 0.65
		var hiss: float = randf_range(-1.0, 1.0) * exp(-t * 10.0) * 0.25
		var s: float = clampf(thud + hiss, -1.0, 1.0)
		buf[i] = Vector2(s, s)
	return buf


func _gen_repair_tick() -> PackedVector2Array:
	# Crisp metallic wrench clink.
	var duration: float = 0.06
	var n: int = int(MIX_RATE * duration)
	var buf := PackedVector2Array()
	buf.resize(n)
	for i in range(n):
		var t: float = float(i) / MIX_RATE
		var env: float = exp(-t * 55.0)
		var s: float = (sin(TAU * 920.0 * t) * 0.5 + sin(TAU * 1680.0 * t) * 0.35) * env
		buf[i] = Vector2(s, s)
	return buf


func _gen_repair_complete() -> PackedVector2Array:
	# Clean two-note ascending confirmation chime.
	var duration: float = 0.22
	var n: int = int(MIX_RATE * duration)
	var buf := PackedVector2Array()
	buf.resize(n)
	for i in range(n):
		var t: float = float(i) / MIX_RATE
		var freq: float = 523.25 if t < 0.09 else 783.99
		var local_t: float = t if t < 0.09 else (t - 0.09)
		var env: float = exp(-local_t * 16.0)
		var s: float = sin(TAU * freq * t) * env * 0.55
		buf[i] = Vector2(s, s)
	return buf


func _gen_bilge_pump() -> PackedVector2Array:
	# Mechanical low-to-mid motor spin-up hum.
	var duration: float = 0.28
	var n: int = int(MIX_RATE * duration)
	var buf := PackedVector2Array()
	buf.resize(n)
	var phase: float = 0.0
	for i in range(n):
		var t: float = float(i) / MIX_RATE
		var progress: float = t / duration
		var env: float = sin(PI * progress) * 0.55
		var freq: float = lerpf(85.0, 210.0, progress)
		phase += TAU * freq / MIX_RATE
		var s: float = (sin(phase) * 0.7 + sin(phase * 2.0) * 0.3) * env
		buf[i] = Vector2(s, s)
	return buf


func _gen_torpedo_fire() -> PackedVector2Array:
	# Pressurized pneumatic launch whoosh + deep sub-bass punch.
	var duration: float = 0.30
	var n: int = int(MIX_RATE * duration)
	var buf := PackedVector2Array()
	buf.resize(n)
	var phase: float = 0.0
	for i in range(n):
		var t: float = float(i) / MIX_RATE
		var freq: float = lerpf(180.0, 42.0, clampf(t / 0.22, 0.0, 1.0))
		phase += TAU * freq / MIX_RATE
		var punch: float = sin(phase) * exp(-t * 11.0) * 0.7
		var whoosh: float = randf_range(-1.0, 1.0) * exp(-t * 8.0) * 0.38
		var s: float = clampf(punch + whoosh, -1.0, 1.0)
		buf[i] = Vector2(s, s)
	return buf


func _gen_hull_breach() -> PackedVector2Array:
	# Deep alarm klaxon drop on Game Over.
	var duration: float = 0.32
	var n: int = int(MIX_RATE * duration)
	var buf := PackedVector2Array()
	buf.resize(n)
	var phase: float = 0.0
	for i in range(n):
		var t: float = float(i) / MIX_RATE
		var freq: float = lerpf(240.0, 95.0, t / duration)
		phase += TAU * freq / MIX_RATE
		var env: float = (1.0 - t / duration) * 0.65
		var s: float = signf(sin(phase)) * 0.45 * env + sin(phase * 0.5) * 0.55 * env
		buf[i] = Vector2(s, s)
	return buf
