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
## "source": "star" marks a flare from the planet's own star: it cannot reach the night side.
##
## Natural disasters (v4 §4, scripts/hazards/disasters/): an event with an optional "disaster"
## field gets a module that shows science precursors in its warning and its own effects. The
## common fields stay as above (id, name, planet, kind="event", scope, dmg, suit, o2, warn_sec,
## active_sec, period_sec, note_id, warn_text). Any planet works from these fields alone:
##   "disaster": "eruption" — "flow_len": m the lava may run; optional "vent": [x, z] (default:
##       the layout's volcano = crater with negative depth, else its highest peak) and
##       "crater_r" with a given vent. Warning: ground bulge, volcanic gas, micro-tremors
##       ("warn_shake"); active: ash column, ash fall (visibility, suit wear outside shelter, the
##       ground turns to ash), a downhill lava flow (64×64 cells) that burns; bombs come from the
##       event's own strikes ("scope": "strikes", "arc": true).
##   "disaster": "quake" — "magnitude": 0..1 (shaking), "rocks": boulders shaken loose from
##       slopes above the explorer. The warning lasts the P–S gap of a random epicentre (its
##       banner gives seconds and km); active = S wave: cracks, rockfall, cave mouth blocked.
##       May also use "scope": "strikes" for marked falling rocks (Abyssia's tidal quake).
##   "disaster": "tsunami" — "flood_h": m above the sea that floods; "from_deg": bearing of the
##       open sea (0 = north / -z, clockwise; default: toward the layout's ocean). Warning: the
##       sea draws back; active: a wave wall runs in, then the sea stands flood_h higher (push,
##       burst damage below that height, "dmg": "push"); only height is shelter.
##   "disaster": "meteor" — "strike_every", "strike_radius", "crater_r" (optional "strike_warn",
##       default 2.5 s); it falls as marked strikes whatever its scope ("strikes" is clearest).
##       Warning: far fireballs with delayed sonic booms; each strike is a fireball on a slanted
##       path; impact: flash, shockwave shove (3 × strike_radius), a new crater, debris, boom.
## Disaster events with "scope": "global" carry suit/o2 0: their damage comes from the module.

const DEFS := [
	# 아에테르-IX
	{"id": "crystal_discharge", "name": "수정 압전 방전", "planet": "aether", "kind": "event", "scope": "zones", "dmg": "electric", "suit": 9.0, "o2": 0.0,
		"warn_sec": 6.0, "active_sec": 4.0, "period_sec": 28.0, "note_id": "crystal_discharge", "warn_text": "수정 기둥이 진동합니다 — 협곡에서 벗어나세요"},
	{"id": "tidal_surge", "name": "조석 해일", "planet": "aether", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 25.0, "period_sec": 110.0, "note_id": "tidal_surge", "warn_text": "밀물 접근 — 강물이 곧 거꾸로 흐릅니다"},
	# 베르단트-III
	{"id": "lightning", "name": "낙뢰·산불", "planet": "verdant", "kind": "event", "scope": "strikes", "dmg": "electric", "suit": 30.0, "o2": 0.0, "burst": true, "ignites": true,
		"strike_warn": 2.0, "strike_every": 3.0, "strike_radius": 6.0,
		"warn_sec": 8.0, "active_sec": 30.0, "period_sec": 140.0, "note_id": "lightning_fire", "warn_text": "뇌우 접근 — 거목에서 떨어지세요"},
	{"id": "spore_fog", "name": "포자 안개", "planet": "verdant", "kind": "event", "scope": "global", "dmg": "gas", "suit": 0.0, "o2": 1.5, "visibility": 3.0,
		"warn_sec": 8.0, "active_sec": 35.0, "period_sec": 160.0, "note_id": "spore_fog", "warn_text": "포자 구름 확산 중 — 필터가 막힐 수 있습니다"},
	# 솔라리스-V
	{"id": "solar_flare", "name": "항성 플레어", "planet": "solaris", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 3.5, "o2": 0.0, "flare": true,
		"warn_sec": 12.0, "active_sec": 18.0, "period_sec": 150.0, "note_id": "solar_flare", "source": "star", "warn_text": "항성 플레어 경보 — 동굴·유적·탐사정으로 대피"},
	{"id": "flash_flood", "name": "와디 돌발홍수", "planet": "solaris", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 22.0, "period_sec": 130.0, "note_id": "river_flashflood", "warn_text": "상류 뇌우 감지 — 마른 강바닥에서 즉시 벗어나세요"},
	{"id": "quicksand", "name": "유사", "planet": "solaris", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 1.2, "slow": 0.35,
		"note_id": "quicksand", "warn_text": "지반 액상화 — 점프로 빠져나오세요"},
	{"id": "sandstorm", "name": "모래폭풍", "planet": "solaris", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.0, "visibility": 4.0,
		"warn_sec": 8.0, "active_sec": 40.0, "period_sec": 210.0, "note_id": "sandstorm", "warn_text": "모래폭풍 접근 — 웨이포인트를 확인하세요"},
	# 파이로-IV
	{"id": "fumarole", "name": "유독가스 분기공", "planet": "pyro", "kind": "zone", "dmg": "gas", "suit": 2.0, "o2": 5.0,
		"note_id": "fumarole", "warn_text": "이산화황·황화수소 농도 위험"},
	{"id": "acid_pool", "name": "황산 온천", "planet": "pyro", "kind": "zone", "dmg": "acid", "suit": 8.0, "o2": 0.0,
		"note_id": "acid", "warn_text": "pH 1 강산성 — 슈트 부식 중"},
	{"id": "volcanic_bombs", "name": "화산 분화", "planet": "pyro", "kind": "event", "scope": "strikes", "dmg": "heat", "suit": 35.0, "o2": 0.0, "burst": true, "arc": true,
		"strike_warn": 3.0, "strike_every": 2.5, "strike_radius": 5.0, "warn_shake": 0.05,
		"disaster": "eruption", "flow_len": 280.0,
		"warn_sec": 10.0, "active_sec": 35.0, "period_sec": 170.0, "note_id": "volcanic_bombs", "warn_text": "지면 융기·화산 가스·미진 — 분화 임박! 용암류 경로 밖 고지대나 동굴로"},
	{"id": "acid_rain", "name": "산성비", "planet": "pyro", "kind": "event", "scope": "global", "dmg": "acid", "suit": 2.2, "o2": 0.0,
		"warn_sec": 10.0, "active_sec": 30.0, "period_sec": 170.0, "note_id": "acid_rain", "warn_text": "황산 구름 응결 — 유적·동굴 입구·탐사정으로 대피"},
	# 글라시에스-VII
	{"id": "geyser", "name": "극저온 간헐천", "planet": "glacies", "kind": "event", "scope": "zones", "dmg": "cold", "suit": 8.0, "o2": 0.0, "impulse_up": 13.0, "warn_shake": 0.06, "shake": 0.08,
		"warn_sec": 5.0, "active_sec": 4.0, "period_sec": 24.0, "note_id": "cryo_geyser", "warn_text": "지면 진동 — 간헐천 분출 임박"},
	{"id": "crevasse", "name": "크레바스", "planet": "glacies", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0,
		"note_id": "crevasse", "warn_text": "빙하 틈 감지 — 발밑을 확인하세요"},
	{"id": "thin_ice", "name": "얇은 얼음", "planet": "glacies", "kind": "zone", "dmg": "cold", "suit": 12.0, "o2": 0.0, "break_after": 3.0, "slow": 0.5,
		"note_id": "thin_ice", "warn_text": "얼음에 금이 갑니다 — 멈추지 마세요"},
	{"id": "magnetic_storm", "name": "자기폭풍", "planet": "glacies", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.0, "hud_glitch": true,
		"warn_sec": 10.0, "active_sec": 30.0, "period_sec": 150.0, "note_id": "magnetic_storm", "warn_text": "자기폭풍 — 레이더·나침반이 교란됩니다"},
	{"id": "micrometeorites", "name": "운석 낙하", "planet": "glacies", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 22.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.5, "strike_every": 3.5, "strike_radius": 5.0, "disaster": "meteor", "crater_r": 5.0,
		"warn_sec": 8.0, "active_sec": 20.0, "period_sec": 180.0, "note_id": "micrometeorites", "warn_text": "하늘에 화구 — 폭음은 뒤따라옵니다. 붉은 원을 피하세요"},
	# 아키텍트-0
	{"id": "gravity_anomaly", "name": "중력 이상 지대", "planet": "architect", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "gravity_min": 0.35, "gravity_max": 1.9,
		"note_id": "gravity_anomaly", "warn_text": "국소 중력 변동 — 점프에 주의"},
	{"id": "radiation_burst", "name": "방사선 폭발", "planet": "architect", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 4.5, "o2": 0.0, "flare": true,
		"warn_sec": 10.0, "active_sec": 15.0, "period_sec": 130.0, "note_id": "radiation", "warn_text": "설계자 장치 과부하 — 방사선 증가"},
	{"id": "meteor_architect", "name": "운석 낙하", "planet": "architect", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 22.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.5, "strike_every": 3.0, "strike_radius": 5.0, "disaster": "meteor", "crater_r": 5.5,
		"warn_sec": 8.0, "active_sec": 22.0, "period_sec": 200.0, "note_id": "micrometeorites", "warn_text": "하늘에 화구 — 폭음은 뒤따라옵니다. 붉은 원을 피하세요"},
	# 므네모시네-II
	{"id": "static_storm", "name": "정전기 먼지폭풍", "planet": "mnemosyne", "kind": "event", "scope": "global", "dmg": "electric", "suit": 1.8, "o2": 0.0, "visibility": 3.0, "hud_glitch": true, "weather": "dust",
		"warn_sec": 10.0, "active_sec": 30.0, "period_sec": 170.0, "note_id": "static_storm", "warn_text": "정전기 먼지폭풍 접근 — 유적 안으로 대피"},
	{"id": "ground_collapse", "name": "지반 붕괴", "planet": "mnemosyne", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 2.0, "slow": 0.4,
		"note_id": "ground_collapse", "warn_text": "지반이 꺼집니다 — 점프로 빠져나오세요"},
	{"id": "moon_tide", "name": "거대 달의 조석", "planet": "mnemosyne", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 30.0, "period_sec": 120.0, "note_id": "tidal_surge", "warn_text": "만조 접근 — 강물이 곧 거꾸로 흐릅니다"},
	# 아비시아
	{"id": "infrasound", "name": "초저주파 공명", "planet": "abyssia", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.6, "visibility": 1.4, "shake": 0.035,
		"warn_sec": 8.0, "active_sec": 25.0, "period_sec": 120.0, "note_id": "infrasound", "warn_text": "낮은 울림 감지 — 침착하게 호흡하세요"},
	{"id": "tidal_quake", "name": "조석 지진", "planet": "abyssia", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 18.0, "o2": 0.0, "burst": true, "shake": 0.09,
		"strike_warn": 2.5, "strike_every": 3.0, "strike_radius": 4.0, "disaster": "quake", "magnitude": 0.75, "rocks": 6,
		"warn_sec": 8.0, "active_sec": 18.0, "period_sec": 150.0, "note_id": "tidal_quake", "warn_text": "조석 지진 — 낙석 표시를 피하세요"},
	# 테르미누스-b
	{"id": "red_dwarf_flare", "name": "적색왜성 플레어", "planet": "terminus", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 3.5, "o2": 0.0, "flare": true,
		"warn_sec": 12.0, "active_sec": 18.0, "period_sec": 120.0, "note_id": "red_dwarf_flare", "source": "star", "warn_text": "적색왜성 플레어 경보 — 그늘·동굴·탐사정으로"},
	{"id": "terminator_wind", "name": "경계선 강풍", "planet": "terminus", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.0, "visibility": 1.8, "weather": "dust",
		"wind": 8.0, "wind_dir": [0.0, 0.0, -1.0],
		"warn_sec": 8.0, "active_sec": 30.0, "period_sec": 160.0, "note_id": "terminator_wind", "warn_text": "경계선 강풍 — 낮 쪽에서 밤 쪽으로 몸이 밀립니다"},
	{"id": "meltwater_flood", "name": "융빙수 홍수", "planet": "terminus", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"warn_sec": 15.0, "active_sec": 22.0, "period_sec": 140.0, "note_id": "river_flashflood", "warn_text": "플레어가 빙상을 녹였습니다 — 강바닥에서 벗어나세요"},
	# 루멘-0
	{"id": "gravity_anomaly_lumen", "name": "중력 이상 지대", "planet": "lumen", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "gravity_min": 0.1, "gravity_max": 1.4,
		"note_id": "gravity_anomaly", "warn_text": "국소 중력 변동 — 점프에 주의"},
	{"id": "pulsar_burst", "name": "펄서 방사선 폭발", "planet": "lumen", "kind": "event", "scope": "global", "dmg": "radiation", "suit": 5.0, "o2": 0.0, "flare": true,
		"warn_sec": 10.0, "active_sec": 14.0, "period_sec": 110.0, "note_id": "pulsar_burst", "warn_text": "펄서 빛줄기 정렬 — 방사선 폭발 임박"},
	# 동굴 (planet = "cave", theme 필드로 행성 테마 지정, "*" = 모든 동굴)
	{"id": "co2_pool", "name": "이산화탄소 고임", "planet": "cave", "theme": "*", "kind": "zone", "dmg": "gas", "suit": 0.0, "o2": 7.0,
		"note_id": "co2_pool", "warn_text": "CO₂ 농도 급상승 — 높은 곳으로 이동"},
	{"id": "cave_flood", "name": "동굴 침수", "planet": "cave", "theme": "aether", "kind": "event", "scope": "zones", "dmg": "none", "suit": 0.0, "o2": 4.0, "push": 4.0,
		"warn_sec": 10.0, "active_sec": 20.0, "period_sec": 70.0, "note_id": "tidal_surge", "warn_text": "바닷물 유입 — 높은 통로로 대피"},
	{"id": "cave_heat", "name": "용암동굴 고열", "planet": "cave", "theme": "pyro", "kind": "zone", "dmg": "heat", "suit": 4.0, "o2": 0.0,
		"note_id": "lava_tube", "warn_text": "벽면 온도 300°C — 오래 머물지 마세요"},
	{"id": "cave_gas", "name": "유독가스 주머니", "planet": "cave", "theme": "pyro", "kind": "zone", "dmg": "gas", "suit": 1.0, "o2": 4.5,
		"note_id": "fumarole", "warn_text": "황화수소 가스 주머니 — 숨을 참고 빠르게 지나가세요"},
	{"id": "icicles", "name": "고드름 낙하", "planet": "cave", "theme": "glacies", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 15.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.0, "strike_every": 4.0, "strike_radius": 3.0,
		"warn_sec": 6.0, "active_sec": 18.0, "period_sec": 60.0, "note_id": "icicles", "warn_text": "빙하 균열음 — 천장을 주시하세요"},
	{"id": "sinkhole", "name": "싱크홀", "planet": "cave", "theme": "solaris", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 2.0, "slow": 0.4,
		"note_id": "quicksand", "warn_text": "바닥이 꺼집니다 — 점프!"},
	{"id": "cave_spores", "name": "동굴 포자", "planet": "cave", "theme": "verdant", "kind": "zone", "dmg": "gas", "suit": 0.0, "o2": 2.5, "visibility": 2.0,
		"note_id": "spore_fog", "warn_text": "포자 농도 높음"},
	{"id": "temple_collapse", "name": "신전 바닥 붕괴", "planet": "cave", "theme": "mnemosyne", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 0.0, "sink": 2.0, "slow": 0.4,
		"note_id": "ground_collapse", "warn_text": "바닥이 꺼집니다 — 점프!"},
	{"id": "abyss_spores", "name": "심연 발광 포자", "planet": "cave", "theme": "abyssia", "kind": "zone", "dmg": "gas", "suit": 0.0, "o2": 2.5, "visibility": 2.0,
		"note_id": "spore_fog", "warn_text": "발광 포자 농도 높음"},
	{"id": "terminus_icicles", "name": "고드름 낙하", "planet": "cave", "theme": "terminus", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 18.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.0, "strike_every": 4.0, "strike_radius": 3.0,
		"warn_sec": 6.0, "active_sec": 18.0, "period_sec": 60.0, "note_id": "icicles", "warn_text": "빙하 균열음 — 천장을 주시하세요"},
	{"id": "lumen_radiation", "name": "성소 방사선", "planet": "cave", "theme": "lumen", "kind": "zone", "dmg": "radiation", "suit": 3.0, "o2": 0.0,
		"note_id": "radiation", "warn_text": "결정 방사선 — 오래 머물지 마세요"},
	# v4 — Lyra (spec v4 §4, §6). "disaster" is the v4 disaster kind with its flat parameters (plan: shared interfaces); the other
	# fields keep each entry valid for the v3 director (river surge, strikes with falling rocks, shake).
	# 탈라시아-V
	{"id": "tsunami_thalassia", "name": "쌍둥이 달 해일", "planet": "thalassia", "kind": "event", "scope": "river", "dmg": "push", "suit": 0.0, "o2": 0.0, "warn_shake": 0.02,
		"warn_sec": 18.0, "active_sec": 26.0, "period_sec": 190.0, "note_id": "tsunami_drawback", "warn_text": "바닷물이 멀리 빠집니다 — 해일 전조! 해발이 높은 곳으로 오르세요",
		"disaster": "tsunami", "flood_h": 6.0, "from_deg": 286.0},
	{"id": "quake_thalassia", "name": "해저 지진", "planet": "thalassia", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 16.0, "o2": 0.0, "burst": true,
		"shake": 0.08, "warn_shake": 0.03, "strike_warn": 2.5, "strike_every": 3.0, "strike_radius": 4.0,
		"warn_sec": 8.0, "active_sec": 16.0, "period_sec": 170.0, "note_id": "quake_ps_waves", "warn_text": "P파 감지 — 곧 큰 흔들림(S파)이 옵니다. 절벽 아래에서 벗어나세요",
		"disaster": "quake", "magnitude": 0.55, "rocks": 6},
	# 메테오라-III
	{"id": "meteor_meteora", "name": "고리 파편 운석", "planet": "meteora", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 24.0, "o2": 0.0, "burst": true,
		"strike_warn": 3.0, "strike_every": 3.0, "strike_radius": 5.0,
		"warn_sec": 8.0, "active_sec": 24.0, "period_sec": 120.0, "note_id": "meteor_shower", "warn_text": "하늘에 불꽃 꼬리 — 운석 낙하 표시를 피하세요",
		"disaster": "meteor", "crater_r": 6.0},
	{"id": "eruption_meteora", "name": "충돌 화산 분화", "planet": "meteora", "kind": "event", "scope": "strikes", "dmg": "heat", "suit": 30.0, "o2": 0.0, "burst": true, "arc": true,
		"warn_shake": 0.03, "strike_warn": 3.5, "strike_every": 3.0, "strike_radius": 5.0,
		"warn_sec": 10.0, "active_sec": 22.0, "period_sec": 200.0, "note_id": "impact_volcanism", "warn_text": "지면 융기·가스 분출 — 화산 분화 임박, 붉은 표시에서 벗어나세요",
		"disaster": "eruption", "flow_len": 240.0},
	{"id": "quake_meteora", "name": "충돌구 지진", "planet": "meteora", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 14.0, "o2": 0.0, "burst": true,
		"shake": 0.07, "warn_shake": 0.03, "strike_warn": 2.5, "strike_every": 3.5, "strike_radius": 4.0,
		"warn_sec": 8.0, "active_sec": 15.0, "period_sec": 180.0, "note_id": "quake_ps_waves", "warn_text": "P파 감지 — 큰 흔들림이 옵니다. 충돌구 벽에서 떨어지세요",
		"disaster": "quake", "magnitude": 0.45, "rocks": 5},
	# 닉스-0
	{"id": "quake_nyx", "name": "땅울림 지진", "planet": "nyx", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 18.0, "o2": 0.0, "burst": true,
		"shake": 0.09, "warn_shake": 0.03, "strike_warn": 2.5, "strike_every": 3.0, "strike_radius": 4.0,
		"warn_sec": 8.0, "active_sec": 16.0, "period_sec": 160.0, "note_id": "quake_ps_waves", "warn_text": "P파 감지 — 먼 곳의 거대한 걸음이 땅을 흔듭니다. 탁 트인 곳으로",
		"disaster": "quake", "magnitude": 0.6, "rocks": 6},
	{"id": "infrasound_nyx", "name": "초저주파 맥동", "planet": "nyx", "kind": "event", "scope": "global", "dmg": "none", "suit": 0.0, "o2": 0.7, "visibility": 1.5, "shake": 0.03,
		"warn_sec": 8.0, "active_sec": 24.0, "period_sec": 130.0, "note_id": "infrasound", "warn_text": "땅 밑에서 낮은 맥동이 울립니다 — 침착하게 호흡하세요"},
	{"id": "ground_heave", "name": "땅의 숨결", "planet": "nyx", "kind": "event", "scope": "zones", "dmg": "gas", "suit": 0.0, "o2": 5.0, "impulse_up": 9.0, "warn_shake": 0.06, "shake": 0.08,
		"warn_sec": 7.0, "active_sec": 6.0, "period_sec": 42.0, "note_id": "living_ground", "warn_text": "발밑의 땅이 부풀어 오릅니다 — 메탄이 터지기 전에 빛나는 땅에서 벗어나세요"},
	# 리라 동굴
	{"id": "sea_cave_surge", "name": "해식 동굴 밀물", "planet": "cave", "theme": "thalassia", "kind": "event", "scope": "zones", "dmg": "none", "suit": 0.0, "o2": 4.0, "push": 4.0,
		"warn_sec": 10.0, "active_sec": 18.0, "period_sec": 65.0, "note_id": "giant_tides", "warn_text": "밀물이 동굴로 밀려듭니다 — 높은 통로로 대피"},
	{"id": "crater_shards", "name": "충격 유리 낙하", "planet": "cave", "theme": "meteora", "kind": "event", "scope": "strikes", "dmg": "impact", "suit": 16.0, "o2": 0.0, "burst": true,
		"strike_warn": 2.0, "strike_every": 4.0, "strike_radius": 3.0,
		"warn_sec": 6.0, "active_sec": 18.0, "period_sec": 70.0, "note_id": "impact_craters", "warn_text": "천장의 충격 유리에 금이 갑니다 — 머리 위를 주시하세요"},
	{"id": "sanctum_hum", "name": "성소의 울림", "planet": "cave", "theme": "nyx", "kind": "zone", "dmg": "none", "suit": 0.0, "o2": 1.8, "visibility": 1.6,
		"note_id": "infrasound", "warn_text": "벽이 낮게 울립니다 — 숨을 고르고 지나가세요"},
	# v4 자연재해 (spec §4) — 기존 행성에 더한 지진·해일 (리라 행성 항목은 이 뒤에 덧붙인다)
	{"id": "mnemosyne_quake", "name": "지진", "planet": "mnemosyne", "kind": "event", "scope": "global", "dmg": "impact", "suit": 0.0, "o2": 0.0,
		"disaster": "quake", "magnitude": 0.55, "rocks": 5,
		"warn_sec": 6.0, "active_sec": 14.0, "period_sec": 210.0, "note_id": "ps_waves", "warn_text": "P파 감지 — 곧 S파가 옵니다. 절벽 아래를 피해 평지로"},
	{"id": "aether_tsunami", "name": "해일", "planet": "aether", "kind": "event", "scope": "global", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"disaster": "tsunami", "flood_h": 9.0, "from_deg": 232.0,
		"warn_sec": 16.0, "active_sec": 30.0, "period_sec": 260.0, "note_id": "tsunami_recede", "warn_text": "앞바다 지진 — 바닷물이 빠집니다! 높은 곳으로"},
	{"id": "mnemosyne_tsunami", "name": "해일", "planet": "mnemosyne", "kind": "event", "scope": "global", "dmg": "push", "suit": 0.0, "o2": 0.0,
		"disaster": "tsunami", "flood_h": 7.0, "from_deg": 340.0,
		"warn_sec": 16.0, "active_sec": 30.0, "period_sec": 300.0, "note_id": "tsunami_recede", "warn_text": "앞바다 지진 — 바닷물이 빠집니다! 높은 곳으로"},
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
