extends RefCounted
## Science-based hazards (spec §4.6). Every hazard telegraphs before it hurts.
## kind:  "zone"  = constant effect inside layout hazard_zones of the same id
##        "event" = cycle IDLE -> WARNING(warn_sec) -> ACTIVE(active_sec) -> COOLDOWN
## scope (events): "global" (outside shelter), "zones" (inside its zones), "strikes"
##        (random impact points near the player, each marked strike_warn sec), "river" (drives river surge)
## dmg: damage channel matched by an item's "resist" (Items.SHOP). Per-second unless "burst".
## Optional (v3): "flare" brightens the sun, "weather" sets the sky while active, "wind" (m/s) +
## "wind_dir" pushes the player outside shelter, "shake" shakes the view while active,
## "warn_shake" shakes it during the warning (a ground tremor tell). Events with scope "zones"
## only shake the view near their zones. Strikes with "arc" are thrown from the planet's volcano
## (layout crater with negative depth) on a ballistic arc instead of falling straight down.
## Strikes with "ignites" seek giant trees (alien_tree_* props) near the player and set a tree
## they hit burning for a few seconds (HazardDirector.FIRE_SEC).

const DEFS := [
	# 아에테르-IX
	{"id": "crystal_discharge", "name": "수정 압전 방전", "planet": "aether", "kind": "event", "scope": "zones", "dmg": "electric", "suit": 9.0, "o2": 0.0,
		"warn_sec": 6.0, "active_sec": 4.0, "period_sec": 28.0, "note_id": "crystal_discharge", "warn_text": "수정 기둥이 진동합니다 — 협곡에서 벗어나세요", "fx": "sparks"},
	{"id": "tidal_surge", "name": "조석 해일", "planet": "aether", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 25.0, "period_sec": 110.0, "note_id": "tidal_surge", "warn_text": "밀물 접근 — 강물이 곧 거꾸로 흐릅니다", "fx": "surge"},
	# 베르단트-III
	{"id": "lightning", "name": "낙뢰·산불", "planet": "verdant", "kind": "event", "scope": "strikes", "dmg": "electric", "suit": 30.0, "o2": 0.0, "burst": true, "ignites": true,
		"strike_warn": 2.0, "strike_every": 3.0, "strike_radius": 6.0,
		"warn_sec": 8.0, "active_sec": 30.0, "period_sec": 140.0, "note_id": "lightning_fire", "warn_text": "뇌우 접근 — 거목에서 떨어지세요", "fx": "lightning"},
	{"id": "spore_fog", "name": "포자 안개", "planet": "verdant", "kind": "event", "scope": "global", "dmg": "gas", "suit": 0.0, "o2": 1.5, "visibility": 3.0,
		"warn_sec": 8.0, "active_sec": 35.0, "period_sec": 160.0, "note_id": "spore_fog", "warn_text": "포자 구름 확산 중 — 필터가 막힐 수 있습니다", "fx": "fog"},
	# 솔라리스-V
	{"id": "solar_flare", "name": "항성 플레어", "planet": "solaris", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 3.5, "o2": 0.0, "flare": true,
		"warn_sec": 12.0, "active_sec": 18.0, "period_sec": 150.0, "note_id": "solar_flare", "warn_text": "항성 플레어 경보 — 동굴·유적·탐사정으로 대피", "fx": "flare"},
	{"id": "flash_flood", "name": "와디 돌발홍수", "planet": "solaris", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 22.0, "period_sec": 130.0, "note_id": "river_flashflood", "warn_text": "상류 뇌우 감지 — 마른 강바닥에서 즉시 벗어나세요", "fx": "surge"},
	{"id": "quicksand", "name": "유사", "planet": "solaris", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 1.2, "slow": 0.35,
		"note_id": "quicksand", "warn_text": "지반 액상화 — 점프로 빠져나오세요", "fx": "sand"},
	{"id": "sandstorm", "name": "모래폭풍", "planet": "solaris", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.0, "visibility": 4.0,
		"warn_sec": 8.0, "active_sec": 40.0, "period_sec": 210.0, "note_id": "sandstorm", "warn_text": "모래폭풍 접근 — 웨이포인트를 확인하세요", "fx": "dust"},
	# 파이로-IV
	{"id": "fumarole", "name": "유독가스 분기공", "planet": "pyro", "kind": "zone", "dmg": "gas", "suit": 2.0, "o2": 5.0,
		"note_id": "fumarole", "warn_text": "이산화황·황화수소 농도 위험", "fx": "steam"},
	{"id": "acid_pool", "name": "황산 온천", "planet": "pyro", "kind": "zone", "dmg": "acid", "suit": 8.0, "o2": 0.0,
		"note_id": "acid", "warn_text": "pH 1 강산성 — 슈트 부식 중", "fx": "steam"},
	{"id": "volcanic_bombs", "name": "화산탄", "planet": "pyro", "kind": "event", "scope": "strikes", "dmg": "heat", "suit": 35.0, "o2": 0.0, "burst": true, "arc": true,
		"strike_warn": 3.0, "strike_every": 2.5, "strike_radius": 5.0,
		"warn_sec": 6.0, "active_sec": 25.0, "period_sec": 120.0, "note_id": "volcanic_bombs", "warn_text": "화산 분화 감지 — 붉은 표시에서 벗어나세요", "fx": "bombs"},
	{"id": "acid_rain", "name": "산성비", "planet": "pyro", "kind": "event", "scope": "global", "dmg": "acid", "suit": 2.2, "o2": 0.0,
		"warn_sec": 10.0, "active_sec": 30.0, "period_sec": 170.0, "note_id": "acid_rain", "warn_text": "황산 구름 응결 — 유적·동굴 입구·탐사정으로 대피", "fx": "rain"},
	# 글라시에스-VII
	{"id": "geyser", "name": "극저온 간헐천", "planet": "glacies", "kind": "event", "scope": "zones", "dmg": "cold", "suit": 8.0, "o2": 0.0, "impulse_up": 13.0, "warn_shake": 0.06, "shake": 0.08,
		"warn_sec": 5.0, "active_sec": 4.0, "period_sec": 24.0, "note_id": "cryo_geyser", "warn_text": "지면 진동 — 간헐천 분출 임박", "fx": "geyser"},
	{"id": "crevasse", "name": "크레바스", "planet": "glacies", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0,
		"note_id": "crevasse", "warn_text": "빙하 틈 감지 — 발밑을 확인하세요", "fx": ""},
	{"id": "thin_ice", "name": "얇은 얼음", "planet": "glacies", "kind": "zone", "dmg": "cold", "suit": 12.0, "o2": 0.0, "break_after": 3.0, "slow": 0.5,
		"note_id": "thin_ice", "warn_text": "얼음에 금이 갑니다 — 멈추지 마세요", "fx": "ice"},
	{"id": "magnetic_storm", "name": "자기폭풍", "planet": "glacies", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.0, "hud_glitch": true,
		"warn_sec": 10.0, "active_sec": 30.0, "period_sec": 150.0, "note_id": "magnetic_storm", "warn_text": "자기폭풍 — 레이더·나침반이 교란됩니다", "fx": "aurora"},
	{"id": "micrometeorites", "name": "미소운석 낙하", "planet": "glacies", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 22.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.5, "strike_every": 3.5, "strike_radius": 4.0,
		"warn_sec": 8.0, "active_sec": 20.0, "period_sec": 180.0, "note_id": "micrometeorites", "warn_text": "유성우 진입 — 낙하 표시를 피하세요", "fx": "meteors"},
	# 아키텍트-0
	{"id": "gravity_anomaly", "name": "중력 이상 지대", "planet": "architect", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "gravity_min": 0.35, "gravity_max": 1.9,
		"note_id": "gravity_anomaly", "warn_text": "국소 중력 변동 — 점프에 주의", "fx": "warp"},
	{"id": "radiation_burst", "name": "방사선 폭발", "planet": "architect", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 4.5, "o2": 0.0, "flare": true,
		"warn_sec": 10.0, "active_sec": 15.0, "period_sec": 130.0, "note_id": "radiation", "warn_text": "설계자 장치 과부하 — 방사선 증가", "fx": "flare"},
	{"id": "meteor_architect", "name": "미소운석 낙하", "planet": "architect", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 22.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.5, "strike_every": 3.5, "strike_radius": 4.0,
		"warn_sec": 8.0, "active_sec": 20.0, "period_sec": 200.0, "note_id": "micrometeorites", "warn_text": "유성우 진입 — 낙하 표시를 피하세요", "fx": "meteors"},
	# 므네모시네-II
	{"id": "static_storm", "name": "정전기 먼지폭풍", "planet": "mnemosyne", "kind": "event", "scope": "global", "dmg": "electric", "suit": 1.8, "o2": 0.0, "visibility": 3.0, "hud_glitch": true, "weather": "dust",
		"warn_sec": 10.0, "active_sec": 30.0, "period_sec": 170.0, "note_id": "static_storm", "warn_text": "정전기 먼지폭풍 접근 — 유적 안으로 대피", "fx": "dust"},
	{"id": "ground_collapse", "name": "지반 붕괴", "planet": "mnemosyne", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 2.0, "slow": 0.4,
		"note_id": "ground_collapse", "warn_text": "지반이 꺼집니다 — 점프로 빠져나오세요", "fx": "sand"},
	{"id": "moon_tide", "name": "거대 달의 조석", "planet": "mnemosyne", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 30.0, "period_sec": 120.0, "note_id": "tidal_surge", "warn_text": "만조 접근 — 강물이 곧 거꾸로 흐릅니다", "fx": "surge"},
	# 아비시아
	{"id": "infrasound", "name": "초저주파 공명", "planet": "abyssia", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.6, "visibility": 1.4, "shake": 0.035,
		"warn_sec": 8.0, "active_sec": 25.0, "period_sec": 120.0, "note_id": "infrasound", "warn_text": "낮은 울림 감지 — 침착하게 호흡하세요", "fx": "fog"},
	{"id": "tidal_quake", "name": "조석 지진", "planet": "abyssia", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 18.0, "o2": 0.0, "burst": true, "shake": 0.09,
		"strike_warn": 2.5, "strike_every": 3.0, "strike_radius": 4.0,
		"warn_sec": 8.0, "active_sec": 18.0, "period_sec": 150.0, "note_id": "tidal_quake", "warn_text": "조석 지진 — 낙석 표시를 피하세요", "fx": "meteors"},
	# 테르미누스-b
	{"id": "red_dwarf_flare", "name": "적색왜성 플레어", "planet": "terminus", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 3.5, "o2": 0.0, "flare": true,
		"warn_sec": 12.0, "active_sec": 18.0, "period_sec": 120.0, "note_id": "red_dwarf_flare", "warn_text": "적색왜성 플레어 경보 — 그늘·동굴·탐사정으로", "fx": "flare"},
	{"id": "terminator_wind", "name": "경계선 강풍", "planet": "terminus", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.0, "visibility": 1.8, "weather": "dust",
		"wind": 8.0, "wind_dir": [0.0, 0.0, -1.0],
		"warn_sec": 8.0, "active_sec": 30.0, "period_sec": 160.0, "note_id": "terminator_wind", "warn_text": "경계선 강풍 — 낮 쪽에서 밤 쪽으로 몸이 밀립니다", "fx": "dust"},
	{"id": "meltwater_flood", "name": "융빙수 홍수", "planet": "terminus", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 22.0, "period_sec": 140.0, "note_id": "river_flashflood", "warn_text": "플레어가 빙상을 녹였습니다 — 강바닥에서 벗어나세요", "fx": "surge"},
	# 루멘-0
	{"id": "gravity_anomaly_lumen", "name": "중력 이상 지대", "planet": "lumen", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "gravity_min": 0.1, "gravity_max": 1.4,
		"note_id": "gravity_anomaly", "warn_text": "국소 중력 변동 — 점프에 주의", "fx": "warp"},
	{"id": "pulsar_burst", "name": "펄서 방사선 폭발", "planet": "lumen", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 5.0, "o2": 0.0, "flare": true,
		"warn_sec": 10.0, "active_sec": 14.0, "period_sec": 110.0, "note_id": "pulsar_burst", "warn_text": "펄서 빛줄기 정렬 — 방사선 폭발 임박", "fx": "flare"},
	# 동굴 (planet = "cave", theme 필드로 행성 테마 지정, "*" = 모든 동굴)
	{"id": "co2_pool", "name": "이산화탄소 고임", "planet": "cave", "theme": "*", "kind": "zone", "dmg": "gas", "suit": 0.0, "o2": 7.0,
		"note_id": "co2_pool", "warn_text": "CO₂ 농도 급상승 — 높은 곳으로 이동", "fx": "co2"},
	{"id": "cave_flood", "name": "동굴 침수", "planet": "cave", "theme": "aether", "kind": "event", "scope": "zones", "dmg": "none", "suit": 0.0, "o2": 4.0, "push": 4.0,
		"warn_sec": 10.0, "active_sec": 20.0, "period_sec": 70.0, "note_id": "tidal_surge", "warn_text": "바닷물 유입 — 높은 통로로 대피", "fx": "surge"},
	{"id": "cave_heat", "name": "용암동굴 고열", "planet": "cave", "theme": "pyro", "kind": "zone", "dmg": "heat", "suit": 4.0, "o2": 0.0,
		"note_id": "lava_tube", "warn_text": "벽면 온도 300°C — 오래 머물지 마세요", "fx": "heat"},
	{"id": "cave_gas", "name": "유독가스 주머니", "planet": "cave", "theme": "pyro", "kind": "zone", "dmg": "gas", "suit": 1.0, "o2": 4.5,
		"note_id": "fumarole", "warn_text": "황화수소 가스 주머니 — 숨을 참고 빠르게 지나가세요", "fx": "steam"},
	{"id": "icicles", "name": "고드름 낙하", "planet": "cave", "theme": "glacies", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 15.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.0, "strike_every": 4.0, "strike_radius": 3.0,
		"warn_sec": 6.0, "active_sec": 18.0, "period_sec": 60.0, "note_id": "icicles", "warn_text": "빙하 균열음 — 천장을 주시하세요", "fx": "icicles"},
	{"id": "sinkhole", "name": "싱크홀", "planet": "cave", "theme": "solaris", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 2.0, "slow": 0.4,
		"note_id": "quicksand", "warn_text": "바닥이 꺼집니다 — 점프!", "fx": "sand"},
	{"id": "cave_spores", "name": "동굴 포자", "planet": "cave", "theme": "verdant", "kind": "zone", "dmg": "gas", "suit": 0.0, "o2": 2.5, "visibility": 2.0,
		"note_id": "spore_fog", "warn_text": "포자 농도 높음", "fx": "fog"},
	{"id": "temple_collapse", "name": "신전 바닥 붕괴", "planet": "cave", "theme": "mnemosyne", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 2.0, "slow": 0.4,
		"note_id": "ground_collapse", "warn_text": "바닥이 꺼집니다 — 점프!", "fx": "sand"},
	{"id": "abyss_spores", "name": "심연 발광 포자", "planet": "cave", "theme": "abyssia", "kind": "zone", "dmg": "gas", "suit": 0.0, "o2": 2.5, "visibility": 2.0,
		"note_id": "spore_fog", "warn_text": "발광 포자 농도 높음", "fx": "fog"},
	{"id": "terminus_icicles", "name": "고드름 낙하", "planet": "cave", "theme": "terminus", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 18.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.0, "strike_every": 4.0, "strike_radius": 3.0,
		"warn_sec": 6.0, "active_sec": 18.0, "period_sec": 60.0, "note_id": "icicles", "warn_text": "빙하 균열음 — 천장을 주시하세요", "fx": "icicles"},
	{"id": "lumen_radiation", "name": "성소 방사선", "planet": "cave", "theme": "lumen", "kind": "zone", "dmg": "radiation", "suit": 3.0, "o2": 0.0,
		"note_id": "radiation", "warn_text": "결정 방사선 — 오래 머물지 마세요", "fx": "warp"},
]

static func for_planet(planet_id: String) -> Array:
	var out := []
	for h in DEFS:
		if h["planet"] == planet_id:
			out.append(h)
	return out

static func for_cave(theme: String) -> Array:
	var out := []
	for h in DEFS:
		if h["planet"] == "cave" and (h["theme"] == "*" or h["theme"] == theme):
			out.append(h)
	return out

static func by_id(id: String) -> Dictionary:
	for h in DEFS:
		if h["id"] == id:
			return h
	return {}
