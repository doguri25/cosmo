extends Node
## Sound player (autoload "Audio"): one-shot SFX pool, looping scan tone, planet ambience,
## intro music. Reacts to Events so most systems don't need to call it directly.

const SFX := ["ui_click", "scan_loop", "scan_done", "capture", "laser", "hit", "warn_siren", "alarm_low_o2",
	"step", "jump", "splash", "geyser", "thunder", "warp", "core_get"]

var muted := false
var _pool: Array[AudioStreamPlayer] = []
var _amb: AudioStreamPlayer
var _music: AudioStreamPlayer
var _scan: AudioStreamPlayer
var _rocket: AudioStreamPlayer
var _alarm_cd := 0.0

func _ready() -> void:
	for i in 8:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool.append(p)
	_amb = AudioStreamPlayer.new()
	_amb.volume_db = -10.0
	add_child(_amb)
	_music = AudioStreamPlayer.new()
	_music.volume_db = -6.0
	add_child(_music)
	_scan = AudioStreamPlayer.new()
	_scan.volume_db = -14.0
	_scan.stream = _load("scan_loop")
	add_child(_scan)
	_rocket = AudioStreamPlayer.new()
	_rocket.volume_db = -12.0
	_rocket.stream = _load("rocket_loop")
	if _rocket.stream is AudioStreamOggVorbis:
		_rocket.stream.loop = true
	add_child(_rocket)
	Events.hazard_warning.connect(func(_id, _s, _t): play("warn_siren", -6.0))
	Events.screen_flash.connect(func(_c, s): if s >= 0.35: play("hit", -4.0))
	Events.planet_loaded.connect(ambience)
	GameState.died.connect(func(_c): play("alarm_low_o2"))

func _load(name: String) -> AudioStream:
	var path := "res://assets/audio/%s.ogg" % name
	return load(path) if ResourceLoader.exists(path) else null

func play(name: String, db: float = 0.0) -> void:
	if muted:
		return
	var s := _load(name)
	if s == null:
		return
	for p in _pool:
		if not p.playing:
			p.stream = s
			p.volume_db = db
			p.play()
			return

func ambience(planet_id: String) -> void:
	_music.stop()
	var s := _load("amb_" + planet_id)
	if s is AudioStreamOggVorbis:
		s.loop = true
	_amb.stream = s
	if not muted and s:
		_amb.play()

func music_intro() -> void:
	_amb.stop()
	_music.stream = _load("music_intro")
	if not muted and _music.stream:
		_music.play()

func stop_all() -> void:
	_amb.stop()
	_music.stop()
	_scan.stop()
	_rocket.stop()

func scanning(on: bool) -> void:
	if on and not _scan.playing and not muted:
		_scan.play()
	elif not on and _scan.playing:
		_scan.stop()

func rocket(on: bool) -> void:
	if on and not _rocket.playing and not muted and _rocket.stream:
		_rocket.play()
	elif not on and _rocket.playing:
		_rocket.stop()

func set_muted(m: bool) -> void:
	muted = m
	if m:
		stop_all()

func _process(dt: float) -> void:
	_alarm_cd -= dt
	if GameState.oxygen < 25.0 and GameState.oxygen > 0.0 and _alarm_cd <= 0.0 and not GameState.dead:
		_alarm_cd = 3.0
		play("alarm_low_o2", -8.0)
