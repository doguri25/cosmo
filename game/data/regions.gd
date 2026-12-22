extends RefCounted
## Regions (v4 spec §7): every wild planet has three maps, Nova Terra two. The first region is
## always "main", the planet's map (world_layout.json); the others are baked by
## tools/terrain/make_regions.py into game/data/region_layout.json and
## assets/terrain/<planet>__<region>_*. A region key is "<planet>:<region>".
##
## Per region (all optional except id/name/desc):
##   hazards        hazard ids of the planet enabled here (the main region has them all)
##   disasters      v4 disaster kinds (hazards.gd "disaster": eruption | quake | tsunami | meteor)
##                  enabled here; with no "hazards" list every other planet hazard applies
##   species        the creatures here (planet species, region variants, colossi)
##   species_extra  creatures added to the planet's own list (the Lyra worlds)
##   weather_weights / sky / ground   merged over the planet's data (planet_view)
##   light          every weather of the planet in this region: sun / ambient multipliers, sky and
##                  fog tinted toward "tint" by "tint_amt", "temp" °C added (a night side, a caldera)
##   props          PropsScatter count multipliers per model
##   speciality     the region log's local product: {name, desc}
##   layout         a summary of the baked map; seed/rot/amp/water_level must match
##                  make_regions.py (test_regions_v4.gd checks it), "mix" describes the terrain
## Caves and cores stay in "main"; the other regions keep a region log (지역 탐사 기록) instead.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Hazards = preload("res://data/hazards.gd")

const MAIN := "main"
const LOG_SP := 120          # region log complete: every region creature + the speciality
const SPECIALITY_SP := 40    # speciality sample scanned

const REGIONS := {
	"novaterra": [
		{"id": "main", "name": "도시와 시장", "desc": "인류의 거점 도시와 시장 거리. 정비소·분석소·임무 게시판이 있다."},
		{"id": "outskirts", "name": "외곽 개척지", "desc": "도시 밖 개척민의 밭과 호숫가. 노바 테라의 토착 생물이 처음 기록되는 곳이다.",
			"hazards": [], "species": ["frontier_lantern", "frontier_hopper", "lakeside_lantern", "furrow_hopper"],
			"weather_weights": {"clear": 0.5, "rain": 0.25, "dust": 0.15, "spore": 0.1},
			"props": {"alien_tree_jungle": 1.6, "rock_b": 1.4},
			"speciality": {"name": "개척지 토종 씨앗", "desc": "외곽 밭에서 처음 싹을 틔운 노바 테라 토종 작물의 씨앗."},
			"layout": {"seed": 17, "rot": 40, "amp": 22, "water_level": -2.4, "mix": "완만한 들판 · 큰 호수 · 구석의 작은 바다"}},
	],
	"aether": [
		{"id": "main", "name": "수정 협곡", "desc": "발광 바다와 수정 협곡 사이로 조석 역류강이 흐르는 첫 착륙지."},
		{"id": "tidal", "name": "조석 평원", "desc": "거대한 행성이 끌어당기는 바다가 하루 두 번 드나드는 넓은 갯벌 평원.",
			"hazards": ["tidal_surge"], "disasters": ["tsunami"],
			"species": ["lumina_mycelia", "helio_lotus", "aether_drifter", "tide_mycelia"],
			"weather_weights": {"clear": 0.4, "rain": 0.25, "dust": 0.3, "spore": 0.05},
			"props": {"alien_tree_mushroom": 0.4, "crystal_cluster": 0.4, "rock_a": 1.3},
			"speciality": {"name": "발광 갯벌 소금", "desc": "썰물 뒤 갯벌에 남는 푸른빛 소금 결정. 발광 플랑크톤이 섞여 있다."},
			"layout": {"seed": 1101, "rot": 30, "amp": 12, "water_level": -1.4, "mix": "넓은 갯벌 · 큰 바다 · 낮은 언덕"}},
		{"id": "highland", "name": "폭풍 고원", "desc": "번개가 수정 기둥을 두드리는 높은 고원. 바람이 거세다.",
			"hazards": ["crystal_discharge"], "disasters": [],
			"species": ["crysta_medusa", "volt_mantis", "nebula_spire", "storm_medusa"],
			"weather_weights": {"clear": 0.25, "rain": 0.3, "dust": 0.1, "spore": 0.35},
			"props": {"rock_b": 1.6, "crystal_cluster": 1.3},
			"speciality": {"name": "폭풍 수정 조각", "desc": "번개를 맞고 갈라진 압전 수정. 아직도 미세한 전류가 흐른다."},
			"layout": {"seed": 1102, "rot": 110, "amp": 40, "water_level": -3.0, "mix": "높은 산등성이 · 깊은 강 골짜기 · 수정 방전 지대"}},
	],
	"verdant": [
		{"id": "main", "name": "거목 정글", "desc": "거목이 하늘을 가리는 산소 짙은 정글."},
		{"id": "swamp", "name": "흑수 늪지", "desc": "검은 물이 고인 낮은 늪지. 뇌우가 잦고 거목은 드물다.",
			"hazards": ["lightning"], "disasters": [],
			"species": ["verda_titan", "canopy_glider", "bog_beetle"],
			"weather_weights": {"clear": 0.2, "rain": 0.4, "dust": 0.1, "spore": 0.3},
			"ground": {"low": "#0f3b22", "mid": "#173f26"},
			"props": {"alien_tree_jungle": 0.3, "alien_tree_mushroom": 1.6},
			"speciality": {"name": "흑수 이탄", "desc": "늪 바닥에 수천 년 쌓인 이탄. 식물의 탄소를 땅속에 가둔다."},
			"layout": {"seed": 2201, "rot": 160, "amp": 10, "water_level": 3.6, "mix": "얕은 흑수 웅덩이 · 낮은 둔덕 · 큰 호수"}},
		{"id": "canopy", "name": "포자 고지", "desc": "포자 구름이 흐르는 높은 숲. 버섯 거목이 많다.",
			"hazards": ["spore_fog"], "disasters": [],
			"species": ["verda_titan", "emerald_beetle", "spore_glider"],
			"weather_weights": {"clear": 0.25, "rain": 0.15, "dust": 0.45, "spore": 0.15},
			"props": {"alien_tree_jungle": 1.2, "alien_tree_mushroom": 1.8},
			"speciality": {"name": "포자 꿀", "desc": "포자 구름을 먹는 곤충이 모은 끈적한 발광 꿀."},
			"layout": {"seed": 2202, "rot": 250, "amp": 36, "water_level": -2.6, "mix": "높은 숲 언덕 · 깊은 골짜기 · 버섯 거목"}},
	],
	"solaris": [
		{"id": "main", "name": "쌍성 사막", "desc": "두 해가 내리쬐는 사막과 마른 와디."},
		{"id": "dunes", "name": "노래하는 사구", "desc": "바람이 불면 사구가 낮게 우는 모래 바다. 유사를 조심하라.",
			"hazards": ["sandstorm", "quicksand", "solar_flare"], "disasters": [],
			"species": ["dune_stalker", "solar_prism", "singing_stalker"],
			"weather_weights": {"clear": 0.35, "rain": 0.15, "dust": 0.45, "spore": 0.05},
			"props": {"cactus_prism": 0.5, "rock_b": 0.7},
			"speciality": {"name": "노래 모래", "desc": "밟으면 낮게 우는 둥근 모래알. 알갱이 크기가 고르면 사구가 소리를 낸다."},
			"layout": {"seed": 3301, "rot": 200, "amp": 18, "water_level": -7.5, "mix": "물결무늬 사구 · 마른 해안 · 유사 지대"}},
		{"id": "salt", "name": "소금 평원", "desc": "말라붙은 염호가 끝없이 펼쳐진 하얀 평원. 숨을 곳이 적다.",
			"hazards": ["solar_flare", "flash_flood"], "disasters": [],
			"species": ["solar_prism", "salt_prism"],
			"weather_weights": {"clear": 0.65, "rain": 0.15, "dust": 0.15, "spore": 0.05},
			"ground": {"low": "#cfc7b4", "mid": "#e2dccd", "high": "#c9b89a", "sand": "#efe9dc"},
			"props": {"cactus_prism": 0.2, "rock_b": 0.5, "rock_c": 0.4},
			"speciality": {"name": "쌍성 소금 결정", "desc": "두 해가 말린 염호 바닥의 육각 소금 결정."},
			"layout": {"seed": 3302, "rot": 300, "amp": 7, "water_level": -3.2, "mix": "평평한 소금 평원 · 넓은 염호 · 낮은 산"}},
	],
	"pyro": [
		{"id": "main", "name": "용암 계곡", "desc": "용암 바다와 용암 강이 흐르는 화산 계곡."},
		{"id": "caldera", "name": "칼데라", "desc": "거대한 화산 분화구 가장자리. 분기공 가스와 화산탄이 쏟아진다.",
			"hazards": ["fumarole", "volcanic_bombs"], "disasters": ["eruption"],
			"species": ["pyro_tubeworm", "ember_drake", "basalt_carapace", "caldera_tubeworm"],
			"weather_weights": {"clear": 0.3, "rain": 0.15, "dust": 0.35, "spore": 0.2},
			"props": {"obsidian_pillar": 1.4}, "light": {"temp": 15.0, "tint": "#ff5a1f", "tint_amt": 0.12},
			"speciality": {"name": "칼데라 황 결정", "desc": "분기공 가장자리에 자라는 노란 황 결정."},
			"layout": {"seed": 4401, "rot": 70, "amp": 30, "water_level": -3.0, "mix": "거대한 화산 원뿔 · 분기공 · 용암 호수"}},
		{"id": "ashfield", "name": "화산재 들판", "desc": "잿빛 화산재가 쌓인 들판과 황산 온천.",
			"hazards": ["acid_pool", "acid_rain"], "disasters": [],
			"species": ["magma_ooze", "obsidian_coral", "basalt_carapace", "ash_ooze"],
			"weather_weights": {"clear": 0.3, "rain": 0.35, "dust": 0.25, "spore": 0.1},
			"ground": {"low": "#3a3633", "mid": "#57504b", "high": "#77706a", "sand": "#6b625a"},
			"props": {"obsidian_pillar": 0.4, "rock_a": 1.4},
			"speciality": {"name": "화산 유리 구슬", "desc": "화산재 속에서 굳은 작은 유리 구슬. 날아간 용암 방울이 식은 것이다."},
			"layout": {"seed": 4402, "rot": 340, "amp": 16, "water_level": -2.6, "mix": "잿빛 평원 · 용암 해안 · 작은 화산"}},
	],
	"glacies": [
		{"id": "main", "name": "빙하 협곡", "desc": "메탄 바다와 빙하 협곡, 간헐천이 있는 얼음 세계."},
		{"id": "icefall", "name": "빙폭 지대", "desc": "빙하가 절벽으로 쏟아지는 고지. 크레바스와 유성우를 조심하라.",
			"hazards": ["crevasse", "micrometeorites"], "disasters": ["meteor"],
			"species": ["cryo_scarab", "aurora_manta", "icefall_scarab"],
			"weather_weights": {"clear": 0.25, "rain": 0.25, "dust": 0.35, "spore": 0.15},
			"props": {"ice_spire": 1.8}, "light": {"temp": -9.0},
			"speciality": {"name": "빙하 기포 얼음", "desc": "수만 년 전 공기가 갇힌 푸른 빙하 얼음."},
			"layout": {"seed": 5501, "rot": 20, "amp": 42, "water_level": -3.0, "mix": "높은 빙하 산 · 크레바스 · 깊은 골짜기"}},
		{"id": "aurora", "name": "오로라 설원", "desc": "오로라가 춤추는 낮은 설원과 얼어붙은 호수.",
			"hazards": ["geyser", "thin_ice", "magnetic_storm"], "disasters": [],
			"species": ["aurora_manta", "frost_lotus", "spore_lantern", "aurora_dancer"],
			"weather_weights": {"clear": 0.5, "rain": 0.15, "dust": 0.1, "spore": 0.25},
			"sky": {"aurora_amt": 1.3},
			"speciality": {"name": "오로라 이끼", "desc": "극광이 비치는 설원에서만 자라는 발광 이끼."},
			"layout": {"seed": 5502, "rot": 210, "amp": 12, "water_level": -2.0, "mix": "평평한 설원 · 얼어붙은 호수 · 간헐천"}},
	],
	"architect": [
		{"id": "main", "name": "격자 평원", "desc": "설계자의 격자 위성이 떠 있는 보레아스의 관문 행성."},
		{"id": "spire", "name": "첨탑 숲", "desc": "설계자의 돌기둥이 숲처럼 솟은 고지. 방사선 폭발이 잦다.",
			"hazards": ["gravity_anomaly", "radiation_burst"], "disasters": [],
			"species": ["crysta_medusa", "nebula_spire", "glyph_moth", "lattice_worm", "spire_sentinel"],
			"props": {"monolith": 4.0, "crystal_cluster": 1.4},
			"speciality": {"name": "공명 첨탑 파편", "desc": "두드리면 6진법 박자로 울리는 첨탑 조각."},
			"layout": {"seed": 6601, "rot": 300, "amp": 34, "water_level": -2.5, "mix": "돌기둥 고지 · 산등성이 · 중력 이상 지대"}},
		{"id": "rift", "name": "중력 균열", "desc": "땅이 갈라진 자리마다 중력이 뒤틀리는 분지. 운석이 떨어진다.",
			"hazards": ["gravity_anomaly", "meteor_architect"], "disasters": ["meteor"],
			"species": ["void_jelly", "prism_jelly", "crystal_bloom", "aurora_manta", "rift_jelly"],
			"speciality": {"name": "중력 렌즈석", "desc": "균열 가장자리에서 빛을 휘게 하는 무거운 돌."},
			"layout": {"seed": 6602, "rot": 130, "amp": 26, "water_level": -2.8, "mix": "분지 · 충돌구 · 중력 이상 지대 다섯 곳"}},
	],
	"mnemosyne": [
		{"id": "main", "name": "매몰 신전 협곡", "desc": "모래에 묻힌 설계자 신전과 오벨리스크의 협곡."},
		{"id": "tideflat", "name": "조석 갯벌", "desc": "거대한 달이 바다를 끌어당겨 드러난 갯벌과 옛 수로.",
			"hazards": ["moon_tide", "ground_collapse"], "disasters": ["tsunami"],
			"species": ["tide_lily", "sand_scarab", "mudflat_scarab"],
			"weather_weights": {"clear": 0.35, "rain": 0.35, "dust": 0.1, "spore": 0.2},
			"speciality": {"name": "조석 진주", "desc": "달 조석이 굴린 모래알에 층층이 쌓인 진주."},
			"layout": {"seed": 7701, "rot": 150, "amp": 10, "water_level": -1.6, "mix": "넓은 갯벌 · 큰 바다 · 설계자 수로"}},
		{"id": "mesa", "name": "벽화 고원", "desc": "벽화가 줄지어 선 사암 고원과 별 관측소.",
			"hazards": ["static_storm", "ground_collapse"], "disasters": ["quake"],
			"species": ["glyph_moth", "sentinel_golem", "sand_scarab", "mural_moth"],
			"weather_weights": {"clear": 0.4, "rain": 0.1, "dust": 0.35, "spore": 0.15},
			"speciality": {"name": "벽화 안료", "desc": "설계자 벽화에 쓰인 붉은 산화철 안료."},
			"layout": {"seed": 7702, "rot": 60, "amp": 33, "water_level": -3.2, "mix": "사암 고원 · 사구 · 벽화 다섯 점과 관측소"}},
	],
	"abyssia": [
		{"id": "main", "name": "박명 평원", "desc": "블랙홀 빛 아래 거신이 걷는 박명의 평원."},
		{"id": "ossuary", "name": "거신의 무덤", "desc": "거신의 늑골 화석이 무덤처럼 흩어진 분지.",
			"hazards": ["infrasound", "tidal_quake"], "disasters": ["quake"],
			"species": ["leviathan", "oculus_bloom", "horizon_strider", "bone_oculus"],
			"props": {"rib_fossil": 2.5, "alien_tree_mushroom": 0.5},
			"speciality": {"name": "거신의 뼛조각", "desc": "거신 화석에서 떨어진, 속이 벌집처럼 빈 뼛조각."},
			"layout": {"seed": 8801, "rot": 250, "amp": 24, "water_level": -2.6, "mix": "분지 · 늑골 화석 여덟 점 · 큰 호수"}},
		{"id": "shore", "name": "흑수 해안", "desc": "검은 바다가 밀려오는 해안. 공허 해파리가 떠다닌다.",
			"hazards": ["infrasound"], "disasters": [],
			"species": ["void_jelly", "pulse_tree", "shore_pulse"],
			"weather_weights": {"clear": 0.3, "rain": 0.35, "dust": 0.15, "spore": 0.2},
			"speciality": {"name": "흑수 진주", "desc": "흑수 바다의 조개가 강착원반 빛을 머금어 만든 검은 진주."},
			"layout": {"seed": 8802, "rot": 90, "amp": 20, "water_level": -1.8, "mix": "긴 해안 · 넓은 흑수 바다 · 여울"}},
	],
	"terminus": [
		{"id": "main", "name": "경계 협곡", "desc": "낮과 밤 사이 노을 지대의 협곡."},
		{"id": "dayside", "name": "낮 쪽 사막", "desc": "붉은 해가 머리 위에 멈춘 그을린 사막.",
			"hazards": ["red_dwarf_flare", "meltwater_flood"], "disasters": [],
			"species": ["ember_moss", "dusk_crawler", "scorch_crawler"],
			"weather_weights": {"clear": 0.5, "rain": 0.05, "dust": 0.3, "spore": 0.15},
			"sky": {"sun_elev": 30}, "light": {"sun": 1.15, "temp": 24.0, "tint": "#ff8a3d", "tint_amt": 0.15},
			"props": {"ice_spire": 0.0, "rock_b": 1.3},
			"speciality": {"name": "그을린 유리", "desc": "낮 쪽 열기에 모래가 녹아 생긴 붉은 유리."},
			"layout": {"seed": 9901, "rot": 270, "amp": 20, "water_level": -8.0, "mix": "그을린 사구 · 마른 와디 · 작은 빙수호"}},
		{"id": "nightside", "name": "밤 쪽 빙원", "desc": "해가 지평선 아래에 머무는 얼음 벌판. 경계풍이 분다.",
			"hazards": ["terminator_wind"], "disasters": [],
			"species": ["frost_ray", "dusk_crawler", "night_ray"],
			"weather_weights": {"clear": 0.35, "rain": 0.35, "dust": 0.2, "spore": 0.1},
			"sky": {"sun_elev": 3}, "light": {"sun": 0.45, "ambient": 0.7, "temp": -28.0, "tint": "#1e3a5f", "tint_amt": 0.55},
			"props": {"ice_spire": 2.0, "rock_b": 0.6},
			"speciality": {"name": "밤 쪽 서리꽃", "desc": "영원한 밤에 자라는 얼음 결정 꽃."},
			"layout": {"seed": 9902, "rot": 20, "amp": 26, "water_level": -2.6, "mix": "얼음 벌판 · 얼어붙은 호수 · 낮은 산"}},
	],
	"lumen": [
		{"id": "main", "name": "떠 있는 섬", "desc": "수정 섬이 공중에 떠 있는 펄서 행성."},
		{"id": "crystal", "name": "수정 숲", "desc": "키 큰 수정 기둥이 숲을 이룬 분지. 중력 이상 지대가 있다.",
			"hazards": ["gravity_anomaly_lumen"], "disasters": [],
			"species": ["crystal_bloom", "lattice_worm", "prism_jelly", "crystal_thicket"],
			"props": {"crystal_cluster": 2.0, "ice_spire": 1.5},
			"speciality": {"name": "광자 수정", "desc": "빛을 가두었다가 천천히 내보내는 수정."},
			"layout": {"seed": 10101, "rot": 0, "amp": 18, "water_level": -2.5, "mix": "수정 숲 분지 · 큰 호수 · 떠 있는 섬 다섯"}},
		{"id": "pulsar", "name": "펄서 관측지", "desc": "펄서 빛줄기가 하늘을 쓸고 지나가는 고지와 별 관측소.",
			"hazards": ["pulsar_burst"], "disasters": [],
			"species": ["prism_jelly", "halo_drake", "pulsar_drake"],
			"weather_weights": {"clear": 0.4, "rain": 0.1, "dust": 0.15, "spore": 0.35},
			"speciality": {"name": "펄서 시계석", "desc": "펄서 빛줄기에 맞춰 깜빡이는 돌. 설계자의 시계였을지도 모른다."},
			"layout": {"seed": 10102, "rot": 180, "amp": 36, "water_level": -3.0, "mix": "높은 고지 · 별 관측소 · 떠 있는 섬 여섯"}},
	],
	# Lyra (planet data and main maps come with the Lyra worlds): every non-disaster hazard of the
	# planet applies, disasters by kind; the planet's creatures plus the region's own
	"thalassia": [
		{"id": "main", "name": "군도 해협", "desc": "군도 사이로 해협 급류가 흐르는 바다 세계."},
		{"id": "reef", "name": "산호 초원", "desc": "얕은 바다 위로 낮은 섬과 산호 초원이 이어진다.",
			"disasters": ["tsunami"], "species_extra": ["reef_lantern"],
			"speciality": {"name": "산호 등불", "desc": "빛을 내는 산호 가지. 밤바다의 표지가 된다."},
			"layout": {"seed": 11101, "rot": 60, "amp": 15, "water_level": 9.5, "mix": "얕은 바다 · 낮은 섬 · 산호 초원"}},
		{"id": "abyss", "name": "심연 해안", "desc": "깊은 바다가 절벽에 부딪히는 해안. 심연의 합창자가 노래한다.",
			"disasters": ["tsunami", "quake"], "species_extra": ["abyss_medusa", "tide_chorister"],
			"speciality": {"name": "심해 노랫돌", "desc": "심연의 합창자가 노래할 때 함께 떨리는 돌."},
			"layout": {"seed": 11102, "rot": 230, "amp": 34, "water_level": 1.5, "mix": "가파른 해안 · 넓은 심해 · 높은 곶"}},
	],
	"meteora": [
		{"id": "main", "name": "충돌구 평원", "desc": "고리 파편이 만든 충돌구 평원."},
		{"id": "ring", "name": "고리 낙하지", "desc": "부서진 고리 조각이 쏟아져 새 충돌구가 생기는 곳.",
			"disasters": ["meteor"], "species_extra": ["ring_scarab", "eye_cluster"],
			"speciality": {"name": "고리 운석 파편", "desc": "부서진 고리에서 떨어진 철-니켈 운석 조각."},
			"layout": {"seed": 12101, "rot": 90, "amp": 18, "water_level": -4.0, "mix": "새 충돌구 열둘 · 분지 · 작은 호수"}},
		{"id": "vents", "name": "화산 분화구", "desc": "충돌로 깨어난 화산들이 연기를 뿜는 고지.",
			"disasters": ["eruption", "quake"], "species_extra": ["vent_tubeworm"],
			"speciality": {"name": "분화구 감람석", "desc": "분화구 용암에서 나온 초록빛 감람석."},
			"layout": {"seed": 12102, "rot": 330, "amp": 28, "water_level": -3.5, "mix": "화산 셋 · 산등성이 · 깊은 골짜기"}},
	],
	"nyx": [
		{"id": "main", "name": "맥동하는 땅", "desc": "어스름 속에서 땅이 맥동하는 리라 관문 행성."},
		{"id": "strider", "name": "보행자의 길", "desc": "지평선 보행자가 지나간 자리. 바늘 같은 바위산이 늘어서 있다.",
			# (no sea here: the planet's list without the animals of the black sea)
			"species": ["dusk_lamp", "ground_maw", "veil_walker", "sanctum_hound", "murk_spitter"],
			"disasters": ["quake"], "species_extra": ["dusk_oculus", "horizon_strider"],
			"speciality": {"name": "보행자 발자국 흙", "desc": "지평선 보행자가 밟아 단단히 다져진 흙."},
			"layout": {"seed": 13101, "rot": 140, "amp": 44, "water_level": -3.5, "mix": "바늘 바위산 · 높은 산등성이 · 깊은 강"}},
		{"id": "sanctum", "name": "리라 성소 입구", "desc": "리라 성소로 이어지는 설계자 유적과 벽화.",
			"disasters": [], "species_extra": ["sanctum_sentinel", "eye_cluster"],
			"speciality": {"name": "리라 신호석", "desc": "성소 입구에서 희미하게 맥동하는 신호석."},
			"layout": {"seed": 13102, "rot": 280, "amp": 22, "water_level": -2.6, "mix": "분지 · 설계자 유적 · 큰 호수"}},
	],
}

## Region-only creatures (v4 §7: at least one per region): variants of an existing species
## ("base" gives the model, movement and stats), living only in their region. They join the codex
## once their planet exists (the Lyra ones arrive with the Lyra worlds).
const VARIANTS := [
	{"id": "frontier_lantern", "base": "spore_lantern", "region": "novaterra:outskirts", "zone": "basin", "max": 30, "name": "개척지 등불버섯", "latin": "Luciferis colonia",
		"biome": "외곽 개척지 밭", "color": "#fde68a", "desc": "개척지 밭 가장자리에 자라는 토착 발광 버섯.", "deep_note": "밤마다 일정하게 빛나서 개척민이 밤길 표지로 쓴다."},
	{"id": "frontier_hopper", "base": "sand_scarab", "region": "novaterra:outskirts", "zone": "plains", "max": 30, "name": "들판 뜀벌레", "latin": "Saltator terrae",
		"biome": "외곽 들판", "color": "#86efac", "desc": "풀숲에서 튀어 오르는 초록 갑충.", "deep_note": "뒷다리 근육에 탄성 단백질이 있어 몸길이의 40배를 뛴다."},
	# v4.6 §C: Nova Terra has no species of its own, so its outskirts get two more region creatures
	# (the same two models as above: no new draw on this map)
	{"id": "lakeside_lantern", "base": "spore_lantern", "added": "v4.6", "region": "novaterra:outskirts", "zone": "shore", "max": 30, "scale_mult": 0.8,
		"name": "호숫가 등불버섯", "latin": "Luciferis ripicola", "biome": "외곽 호숫가", "color": "#a5f3fc", "wavelength": "485nm",
		"desc": "호숫가 젖은 흙에 줄지어 자라는 푸른 등불버섯.",
		"deep_note": "버섯은 껍질이 없어 몸의 물이 쉽게 날아간다. 그래서 물가처럼 늘 축축한 곳에 모여 자란다."},
	{"id": "furrow_hopper", "base": "sand_scarab", "added": "v4.6", "region": "novaterra:outskirts", "zone": "basin", "max": 30, "scale_mult": 0.8, "speed_mult": 1.2,
		"name": "밭고랑 뜀벌레", "latin": "Saltator sulci", "biome": "외곽 밭고랑", "color": "#facc15", "wavelength": "575nm",
		"desc": "밭을 가는 개척민 뒤를 따라다니며 갈아엎은 흙에서 씨앗과 애벌레를 주워 먹는 노란 갑충.",
		"deep_note": "흙을 갈아엎으면 땅속 먹이가 드러난다. 지구의 갈매기와 백로도 쟁기나 트랙터 뒤를 따라다니며 먹이를 줍는다."},
	{"id": "tide_mycelia", "base": "lumina_mycelia", "region": "aether:tidal", "zone": "shore", "name": "갯벌 루미나 버섯", "latin": "Mycelium luminosa litoralis",
		"biome": "조석 갯벌", "color": "#67e8f9", "desc": "썰물 때 드러나는 갯벌에 퍼지는 루미나 버섯의 변종.", "deep_note": "소금기를 견디려고 갓이 두껍고, 밀물에 잠기면 빛을 끈다."},
	{"id": "storm_medusa", "base": "crysta_medusa", "region": "aether:highland", "zone": "plains", "name": "폭풍 수정해파리", "latin": "Medusa silicea procellae",
		"biome": "폭풍 고원 상공", "color": "#c4b5fd", "desc": "고원의 거센 바람을 타는 크리스탈 해파리 변종.", "deep_note": "촉수가 짧고 몸이 납작해 강풍에도 찢기지 않는다."},
	{"id": "bog_beetle", "base": "emerald_beetle", "region": "verdant:swamp", "zone": "basin", "name": "흑수 늪딱정벌레", "latin": "Scarabaeus paludis",
		"biome": "흑수 늪지", "color": "#14b8a6", "desc": "늪의 진흙을 헤치며 사는 검푸른 갑충.", "deep_note": "넓적한 다리에 기름진 털이 있어 물 위를 걸을 수 있다(표면장력)."},
	{"id": "spore_glider", "base": "canopy_glider", "region": "verdant:canopy", "zone": "plains", "name": "포자 활공익수", "latin": "Pteroverda sporifera",
		"biome": "포자 고지 상공", "color": "#d9f99d", "desc": "짙은 포자 구름 속을 나는 활공익수 변종.", "deep_note": "콧구멍을 닫는 덮개가 있어 포자 안개 속에서도 숨을 쉰다."},
	{"id": "singing_stalker", "base": "dune_stalker", "region": "solaris:dunes", "zone": "plains", "name": "노래 사구 전갈수", "latin": "Scorpius cantans",
		"biome": "노래하는 사구", "color": "#fbbf24", "desc": "사구가 우는 소리에 맞춰 사냥하는 전갈수.", "deep_note": "다리의 감각털로 모래 진동을 읽어 먹이의 위치를 안다."},
	{"id": "salt_prism", "base": "solar_prism", "region": "solaris:salt", "zone": "plains", "name": "소금 결정선인장", "latin": "Prismacactus salinus",
		"biome": "소금 평원", "color": "#f5f5f4", "desc": "염분을 결정으로 쌓아 몸을 지키는 하얀 선인장.", "deep_note": "몸 밖에 쌓인 소금 결정이 햇빛을 반사해 열을 막는다."},
	{"id": "caldera_tubeworm", "base": "pyro_tubeworm", "region": "pyro:caldera", "zone": "volcano", "name": "칼데라 열수관벌레", "latin": "Thermotubus calderae",
		"biome": "칼데라 분기공", "color": "#facc15", "desc": "칼데라 분기공 둘레에 무리 지은 노란 관벌레.", "deep_note": "몸속 세균이 황화수소를 분해해 양분을 만든다(화학합성)."},
	{"id": "ash_ooze", "base": "magma_ooze", "region": "pyro:ashfield", "zone": "plains", "name": "화산재 점액체", "latin": "Pyroplasma cinereum",
		"biome": "화산재 들판", "color": "#a8a29e", "desc": "화산재를 뒤집어쓰고 숨는 잿빛 점액체.", "deep_note": "몸에 붙은 재가 산성비를 막는 보호막이 된다."},
	{"id": "icefall_scarab", "base": "cryo_scarab", "region": "glacies:icefall", "zone": "plains", "name": "빙폭 수정벌레", "latin": "Cryocarabus cataractae",
		"biome": "빙폭 지대", "color": "#bae6fd", "desc": "빙하 절벽을 기어오르는 크라이오 수정벌레 변종.", "deep_note": "발끝의 얼음 갈고리로 수직 빙벽에 붙는다."},
	{"id": "aurora_dancer", "base": "aurora_manta", "region": "glacies:aurora", "zone": "plains", "name": "극광 춤가오리", "latin": "Auroravela saltans",
		"biome": "오로라 설원 상공", "color": "#5eead4", "desc": "오로라 아래에서 무리 지어 도는 가오리.", "deep_note": "오로라가 강해지는 자기폭풍 때 가장 활발하다."},
	{"id": "spire_sentinel", "base": "sentinel_golem", "region": "architect:spire", "zone": "plains", "name": "첨탑 파수꾼", "latin": "Custos turris",
		"biome": "첨탑 숲", "color": "#c084fc", "desc": "첨탑 사이를 순찰하는 설계자의 돌 파수꾼.", "deep_note": "방사선 폭발 때 첨탑에서 에너지를 받아 움직인다."},
	{"id": "rift_jelly", "base": "prism_jelly", "region": "architect:rift", "zone": "canyon", "name": "균열 부유해파리", "latin": "Medusa gravitatis",
		"biome": "중력 균열 상공", "color": "#a78bfa", "desc": "중력이 약한 균열 위에서 떠올랐다 가라앉는 해파리.", "deep_note": "중력이 바뀌는 곳을 따라 움직여 힘을 거의 쓰지 않는다."},
	{"id": "mudflat_scarab", "base": "sand_scarab", "region": "mnemosyne:tideflat", "zone": "shore", "name": "갯벌 풍뎅이", "latin": "Scarabaeus limosus",
		"biome": "조석 갯벌", "color": "#92400e", "desc": "갯벌 진흙을 굴려 둥지를 짓는 풍뎅이.", "deep_note": "밀물이 오기 전에 높은 곳으로 옮겨 간다 — 조석을 몸으로 안다."},
	{"id": "mural_moth", "base": "glyph_moth", "region": "mnemosyne:mesa", "zone": "plains", "name": "벽화 나방", "latin": "Glyphalepis pictor",
		"biome": "벽화 고원 상공", "color": "#f97316", "desc": "벽화 안료 가루를 날개에 묻히고 다니는 나방.", "deep_note": "날개의 붉은빛은 산화철 가루다. 벽화 둘레에 알을 낳는다."},
	{"id": "bone_oculus", "base": "oculus_bloom", "region": "abyssia:ossuary", "zone": "plains", "name": "뼈눈꽃", "latin": "Oculiflora ossium",
		"biome": "거신의 무덤", "color": "#fda4af", "desc": "거신의 뼈 틈에서 자라는 눈꽃.", "deep_note": "뼈의 인을 양분으로 쓰고, 렌즈 조직으로 강착원반 빛을 모은다."},
	{"id": "shore_pulse", "base": "pulse_tree", "region": "abyssia:shore", "zone": "shore", "name": "흑수 맥동산호", "latin": "Arbor pulsans maritima",
		"biome": "흑수 해안", "color": "#e879f9", "desc": "파도에 맞춰 부풀었다 줄어드는 해안의 맥동나무.", "deep_note": "파도의 압력을 펌프처럼 써서 바닷물 속 양분을 빨아들인다."},
	{"id": "scorch_crawler", "base": "dusk_crawler", "region": "terminus:dayside", "zone": "plains", "name": "그을린 갑각충", "latin": "Crepusculum ustum",
		"biome": "낮 쪽 사막", "color": "#dc2626", "desc": "등껍질에 반사 비늘이 생긴 노을 갑각충 변종.", "deep_note": "반사 비늘이 붉은 햇빛의 열을 되돌려 몸을 식힌다."},
	{"id": "night_ray", "base": "frost_ray", "region": "terminus:nightside", "zone": "plains", "name": "밤 쪽 서리가오리", "latin": "Glacirai nocturna",
		"biome": "밤 쪽 빙원 상공", "color": "#e0f2fe", "desc": "영원한 밤의 빙원을 떠도는 하얀 가오리.", "deep_note": "경계풍이 실어 오는 낮 쪽의 따뜻한 공기를 타고 난다."},
	{"id": "crystal_thicket", "base": "crystal_bloom", "region": "lumen:crystal", "zone": "plains", "name": "수정 숲 기둥초", "latin": "Cactus crystallinus altus",
		"biome": "수정 숲", "color": "#a5f3fc", "desc": "수정 숲을 이루는 키 큰 수정 식물.", "deep_note": "저중력이라 가는 수정 줄기가 수십 미터까지 자란다.", "scale": 2.3},
	{"id": "pulsar_drake", "base": "halo_drake", "region": "lumen:pulsar", "zone": "plains", "aggressive": false, "name": "펄서 비룡", "latin": "Halodraco pulsaris",
		"biome": "펄서 관측지 상공", "color": "#bfdbfe", "desc": "펄서 빛줄기가 지나갈 때만 날아오르는 비룡.", "deep_note": "규칙적인 펄서 빛을 시계처럼 써서 사냥 시간을 맞춘다."},
	{"id": "reef_lantern", "base": "helio_lotus", "region": "thalassia:reef", "name": "산호 등불꽃", "latin": "Helioflora corallina",
		"biome": "산호 초원 수면", "color": "#fb7185", "desc": "산호 초원 수면에 떠서 빛을 내는 꽃.", "deep_note": "밤에 빛을 내 작은 물고기를 모으고, 그 배설물을 양분으로 쓴다."},
	{"id": "abyss_medusa", "base": "crysta_medusa", "region": "thalassia:abyss", "zone": "shore", "name": "심연 빛해파리", "latin": "Medusa abyssalis",
		"biome": "심연 해안 상공", "color": "#38bdf8", "desc": "심해에서 떠올라 해안 절벽을 떠도는 해파리.", "deep_note": "몸속 기체 주머니를 부풀려 바다와 하늘을 오간다."},
	{"id": "ring_scarab", "base": "cryo_scarab", "region": "meteora:ring", "zone": "plains", "name": "고리 파편벌레", "latin": "Carabus anuli",
		"biome": "고리 낙하지", "color": "#a3a3a3", "desc": "갓 떨어진 운석 조각을 갉아 먹는 갑충.", "deep_note": "운석의 철과 니켈을 껍질에 쌓아 단단하게 만든다."},
	{"id": "vent_tubeworm", "base": "pyro_tubeworm", "region": "meteora:vents", "zone": "volcano", "name": "분화구 관벌레", "latin": "Thermotubus meteorae",
		"biome": "화산 분화구", "color": "#4ade80", "desc": "분화구 열수에 사는 초록빛 관벌레.", "deep_note": "충돌로 깨어난 화산의 열과 황으로 살아간다."},
	{"id": "dusk_oculus", "base": "oculus_bloom", "region": "nyx:strider", "zone": "plains", "name": "어스름 눈꽃", "latin": "Oculiflora crepuscularis",
		"biome": "보행자의 길", "color": "#a78bfa", "desc": "지평선 보행자가 지나간 쪽으로 꽃 머리를 돌리는 눈꽃.", "deep_note": "땅의 진동을 느끼는 뿌리가 있어 거대한 발걸음을 미리 안다."},
	{"id": "sanctum_sentinel", "base": "sentinel_golem", "region": "nyx:sanctum", "zone": "plains", "name": "성소 수호석", "latin": "Custos lyrae",
		"biome": "리라 성소 입구", "color": "#818cf8", "desc": "리라 성소 입구를 지키는 설계자의 돌 수호자.", "deep_note": "리라 신호에 맞춰 몸의 문양이 맥동한다."},
]

# ------------------------------------------------------------------ lookups
static func key(pid: String, rid: String) -> String:
	return "%s:%s" % [pid, rid]

## File stem of a region's baked map: the planet id for "main", "<planet>__<region>" otherwise.
static func stem(pid: String, rid: String) -> String:
	return pid if rid == MAIN else "%s__%s" % [pid, rid]

## Run-seed key of a map (props, creatures, ruins, time): the planet id for "main" (as before
## regions), "<planet>:<region>" otherwise.
static func seed_key(pid: String, rid: String) -> String:
	return pid if rid == MAIN else key(pid, rid)

## The regions of a planet, "main" first; a planet with no entry has just its main map.
static func list(pid: String) -> Array:
	if REGIONS.has(pid):
		return REGIONS[pid]
	return [{"id": MAIN, "name": "주 착륙지", "desc": ""}] if Planets.ALL.has(pid) else []

static func ids(pid: String) -> Array:
	return list(pid).map(func(r): return r["id"])

static func get_region(pid: String, rid: String) -> Dictionary:
	for r in list(pid):
		if r["id"] == rid:
			return r
	return {}

static func has_region(pid: String, rid: String) -> bool:
	return Planets.ALL.has(pid) and not get_region(pid, rid).is_empty()

static func name_of(pid: String, rid: String) -> String:
	return get_region(pid, rid).get("name", "")

## "아에테르-IX · 조석 평원"
static func full_name(pid: String, rid: String) -> String:
	return "%s · %s" % [Planets.get_planet(pid).get("name", pid), name_of(pid, rid)]

## The region a world node shows ("main" for worlds without regions, e.g. test worlds).
static func region_of(w: Object) -> String:
	var r = w.get("region_id") if w != null else null
	return r if r is String and r != "" else MAIN

## The planet's data as seen in a region: weather weights, sky and ground merged over it.
static func planet_view(pid: String, rid: String) -> Dictionary:
	var p: Dictionary = Planets.get_planet(pid)
	var r := get_region(pid, rid)
	if rid == MAIN or r.is_empty():
		return p
	var out: Dictionary = p.duplicate(true)
	if r.has("weather_weights"):
		out["weather_weights"] = r["weather_weights"].duplicate()
	for k in ["sky", "ground"]:
		if r.has(k):
			var d: Dictionary = out.get(k, {}).duplicate(true)
			d.merge(r[k], true)
			out[k] = d
	if r.has("light"):
		var l: Dictionary = r["light"]
		var tint := Color(l.get("tint", "#ffffff"))
		var amt := float(l.get("tint_amt", 0.0))
		for wk in out.get("weather", {}):
			var w: Dictionary = out["weather"][wk]
			w["sun"] = float(w["sun"]) * float(l.get("sun", 1.0))
			w["ambient"] = float(w["ambient"]) * float(l.get("ambient", 1.0))
			w["temp"] = float(w["temp"]) + float(l.get("temp", 0.0))
			for ck in ["sky_top", "sky_mid", "sky_bot", "fog"]:
				if w.has(ck):
					w[ck] = Color(w[ck]).lerp(tint, amt).to_html(false)
	return out

## Creatures of a region: the planet's own list in "main" (unchanged), else the region's list
## (ids that do not exist yet — colossi, Lyra creatures before their worlds — are skipped). v4.6 §C:
## a listed species brings its v4.6 variants along (right after it), so every region doubles too.
static func species_for(pid: String, rid: String) -> Array:
	var r := get_region(pid, rid)
	if rid == MAIN or r.is_empty():
		return Species.for_planet(pid)
	var out := []
	var seen := {}
	var src: Array = r["species"] if r.has("species") else Species.for_planet(pid).map(func(s): return s["id"])
	for id in src + r.get("species_extra", []):
		var s := Species.by_id(id)
		if s.is_empty() or seen.has(id):
			continue
		seen[id] = true
		out.append(s)
		for n in Species.v46_of(String(id)):
			if not seen.has(n["id"]):
				seen[n["id"]] = true
				out.append(n)
	return out

## Hazards of a region: all of the planet's in "main"; else the listed ids plus the planet's v4
## disasters of the listed kinds (a region without a list keeps every non-disaster hazard).
## Hazards bound to zones (kind "zone", scope "zones") need zones of their type on the region map.
static func hazards_for(pid: String, rid: String) -> Array:
	var all := Hazards.for_planet(pid)
	var r := get_region(pid, rid)
	if rid == MAIN or r.is_empty():
		return all
	var kinds: Array = r.get("disasters", [])
	var zone_types: Array = Layout.get_region(pid, rid).get("hazard_zones", []).map(func(z): return z["type"])
	return all.filter(func(h):
		if (h["kind"] == "zone" or h.get("scope", "") == "zones") and not zone_types.has(h["id"]):
			return false
		var dk: String = h.get("disaster", "")
		if dk != "":
			return kinds.has(dk) or (r.has("hazards") and r["hazards"].has(h["id"]))
		return r["hazards"].has(h["id"]) if r.has("hazards") else true)

## Creatures that live in one region only (variants plus any listed creature found nowhere else
## on the planet).
static func exclusive_species(pid: String, rid: String) -> Array:
	var mine := species_for(pid, rid).map(func(s): return s["id"])
	var others := {}
	for other in ids(pid):
		if other != rid:
			for s in species_for(pid, other):
				others[s["id"]] = true
	return mine.filter(func(id): return not others.has(id))

# ------------------------------------------------------------------ variants
## A region variant as a full species entry (base species + overrides), or {} (also while its
## planet does not exist yet).
static func variant(id: String) -> Dictionary:
	for v in VARIANTS:
		if v["id"] == id and Planets.ALL.has(String(v["region"]).get_slice(":", 0)):
			return _build(v)
	return {}

static func _build(v: Dictionary) -> Dictionary:
	var base: Dictionary = {}
	for s in Species.ALL:
		if s["id"] == v["base"]:
			base = s
	if base.is_empty():
		return {}
	var out: Dictionary = base.duplicate(true)
	out.erase("note")   # science notes stay with the original species
	for k in v:
		if k != "base" and k != "scale_mult":
			out[k] = v[k]
	if v.has("scale_mult"):   # v4.6: the size against the base, as for the v4.6 species (species.gd build_v46)
		out["scale"] = snappedf(float(base.get("scale", 1.0)) * float(v["scale_mult"]), 0.01)
	out["planet"] = String(v["region"]).get_slice(":", 0)
	out["variant_of"] = v["base"]
	out["value_cr"] = int(round(float(base["value_cr"]) * 1.15))
	out["value_sp"] = int(round(float(base["value_sp"]) * 1.2))
	out["dna"] = String(base["dna"]).left(-3) + "R" + str(VARIANTS.find(v) % 10) + "V"
	return out

static var _variants: Array = []

## Variants whose planet exists (they join the codex with it). Built once (the HUD asks often).
static func variants() -> Array:
	if not _variants.is_empty():
		return _variants
	var out := []
	for v in VARIANTS:
		if Planets.ALL.has(String(v["region"]).get_slice(":", 0)):
			var s := _build(v)
			if not s.is_empty():
				out.append(s)
	_variants = out
	return out

# ------------------------------------------------------------------ region log (지역 탐사 기록)
## Progress of a region's log: creatures of the region recorded, speciality scanned, reward paid.
## (GameState is looked up at run time: it preloads this file.)
static func log_progress(pid: String, rid: String) -> Dictionary:
	var gs: Node = (Engine.get_main_loop() as SceneTree).root.get_node("GameState")
	var sp := species_for(pid, rid)
	var found := sp.filter(func(s): return gs.discovered.has(s["id"])).size()
	var k := key(pid, rid)
	return {"found": found, "total": sp.size(), "speciality": gs.seen_notes.has("speciality:" + k),
		"done": gs.seen_notes.has("region_log:" + k)}
