extends RefCounted
## v4.7 §H (spec 2026-12-06): cosmic horrors in animal and plant form on the early planets — Aether (★1),
## Verdant, Solaris (★2) and Mnemosyne (★2), one new hostile species on each. Ten species:
##   BASE      two rooted plants on new Blender archetypes (tools/blender/gen_v47_horror_plants.py), full
##             entries like the v4.4 horrors in species.gd ALL: eye_bloom (behaviour "heed": eyes on stalks
##             that turn after the explorer and shut up close) and maw_pitcher ("snap", hostile: pods that
##             gape as the warning and lunge about a metre as the bite; rooted, never chasing).
##   VARIANTS  eight variants as species_v46.gd's are: "base" (a v4.4 horror in species.gd ALL or one of
##             BASE) gives the model, movement, behaviour, hostility, science note and values; the entry
##             overrides the planet, zone, size (scale_mult), speed (speed_mult), colours and texts.
## Species.all() builds them (Species.build_v47) and puts each right after its planet's last species.
## A horror's aggression is tempered by the stars of the map it is met on (data/temper.gd), so the
## Aether hare bites at a third of its Abyssia strength.

const BASE := [
	{"id": "tide_eyebloom", "added": "v4.7", "horror": "heed", "note": "plant_tracking", "planet": "aether", "zone": "shore",
		"name": "물가눈망울꽃", "latin": "Oculiflora litoralis", "biome": "바다 연안 바위틈", "wavelength": "490nm", "biochem": "탄소 80%/규소 20%",
		"value_cr": 340, "value_sp": 240, "max_hp": 70, "color": "#67e8f9", "hide": "#9fb3a6", "dna": "GXA-TTC-X5G-CAX-TGC",
		"desc": "바닷가 바위틈에 뿌리내린 풀. 꽃봉오리가 달려야 할 줄기 끝마다 눈꺼풀 달린 눈알이 하나씩 붙어 있다.",
		"deep_note": "다가가는 탐사자를 줄기 끝의 눈들이 하나씩 차례로 돌아보며 따라온다. 몇 걸음 앞까지 가거나 스캐너를 비추면 눈꺼풀을 꼭 닫고 줄기를 움츠린다. 해바라기가 해를 따라 돌고 미모사가 건드리면 잎을 접는 것과 닮았다.",
		"archetype": "eye_bloom", "move": "static", "aggressive": false, "scale": 1.0, "max": 4},
	{"id": "vine_maw", "added": "v4.7", "horror": "snap", "note": "carnivorous_plant", "planet": "verdant", "zone": "basin",
		"name": "덩굴아가리풀", "latin": "Faucicarpa venatrix", "biome": "정글 분지 습지", "wavelength": "560nm", "biochem": "탄소 82%/질소 18%",
		"value_cr": 400, "value_sp": 270, "max_hp": 110, "color": "#bef264", "hide": "#6f7f63", "dna": "FCX-AGT-X2C-TGA-CXA",
		"desc": "사람 키만 한 주머니 셋이 덩굴 잎 사이로 솟은 풀. 주머니 입구는 창백한 돌기로 빙 둘러싸여 있고 안쪽이 은은하게 빛난다.",
		"deep_note": "뿌리를 내려 한 걸음도 움직이지 못한다. 영역에 들어서면 주머니가 이쪽으로 기울며 입을 벌리고 빛낸다. 주머니가 뒤로 젖혀지면 곧 한 걸음 거리까지 덥석 문다. 팔 길이 밖으로 물러나면 닿지 않는다.",
		"archetype": "maw_pitcher", "move": "static", "aggressive": true, "attack": "bite", "territory": 7.0, "scale": 1.0, "max": 2},
]

const VARIANTS := [
	# ---------------------------------------------------------------- 아에테르-IX (★1)
	{"id": "mist_eyehorn", "base": "eyehorn_deer", "planet": "aether", "zone": "plains", "scale_mult": 0.9, "color": "#bae6fd", "hide": "#b8bec4",
		"wavelength": "475nm", "max": 4,
		"name": "안개눈뿔사슴", "latin": "Oculicornis nebulosa", "biome": "안개 낀 수정 평원",
		"desc": "새벽 안개 속을 걷는, 털빛이 안개처럼 희뿌연 눈뿔사슴. 뿔 끝의 눈들이 안개 너머로 희미하게 빛난다.",
		"deep_note": "안개 속에서는 빛이 작은 물방울에 부딪혀 사방으로 흩어져 멀리 보이지 않는다. 그래도 한번 알아챈 탐사자는 목이 돌아갈 수 없을 만큼 고개를 돌려 끝까지 바라본다."},
	{"id": "reed_hare", "base": "knee_hare", "planet": "aether", "zone": "plains", "scale_mult": 0.85, "speed_mult": 0.9, "color": "#a5f3fc", "hide": "#b5ad8f",
		"wavelength": "500nm", "max": 2,
		"name": "갈대겹무릎토끼", "latin": "Lepusculus arundinis", "biome": "평원 갈대밭",
		"desc": "갈대밭에 섞여 서 있는 겹무릎토끼. 마디가 많은 가는 다리가 갈대 줄기와 똑같이 생겼다.",
		"deep_note": "가만히 서 있으면 마디진 다리가 갈대와 구별되지 않는다. 쳐다보는 동안에는 얼어붙고, 등을 돌리면 딸깍거리며 다가온다. 눈을 떼지 말고 물러나라."},
	# ---------------------------------------------------------------- 베르단트-III (★2)
	{"id": "moss_hart", "base": "hollow_hart", "planet": "verdant", "zone": "basin", "color": "#86efac", "hide": "#8f9a86",
		"wavelength": "520nm", "max": 4,
		"name": "이끼빈갈비사슴", "latin": "Costavacua muscosa", "biome": "정글 분지 이끼 숲",
		"desc": "텅 빈 갈비뼈마다 이끼가 두껍게 덮인 빈갈비사슴. 가슴 속 빛이 이끼 틈으로 초록빛으로 새어 나온다.",
		"deep_note": "이끼는 뿌리 없이 몸 겉으로 물을 빨아들여, 축축한 곳이면 바위든 뼈든 가리지 않고 자란다. 무리는 한 몸처럼 같은 박자로 걷고 가슴 빛도 함께 뛴다."},
	{"id": "leaf_strider", "base": "echo_strider", "planet": "verdant", "zone": "plains", "color": "#a3e635", "hide": "#a9ae94",
		"wavelength": "545nm", "max": 3,
		"name": "잎메아리걸음새", "latin": "Echopes frondosus", "biome": "정글 가장자리 풀밭",
		"desc": "머리 양옆의 귀 깔때기가 넓은 잎처럼 생긴 메아리걸음새. 풀숲에 서 있으면 커다란 풀 한 포기 같다.",
		"deep_note": "탐사자가 걸으면 몇 걸음 뒤에서 똑같은 발소리를 내며 따라오고, 멈추면 함께 멈춘다. 넓은 귀 깔때기는 작은 소리를 모아 귓속으로 보내는 나팔 구실을 한다."},
	# ---------------------------------------------------------------- 솔라리스-V (★2)
	{"id": "sun_eyebloom", "base": "tide_eyebloom", "planet": "solaris", "zone": "basin", "scale_mult": 0.9, "color": "#fdba74", "hide": "#c2b49c",
		"wavelength": "600nm", "max": 4,
		"name": "볕눈망울꽃", "latin": "Oculiflora aprica", "biome": "사막 분지 바위 그늘",
		"desc": "사막 분지의 바위 그늘에 자라는 눈망울꽃. 눈꺼풀이 두꺼운 가죽 같아서 닫으면 눈알이 모래빛 주머니처럼 보인다.",
		"deep_note": "다가가는 탐사자를 눈들이 차례로 돌아보고, 너무 가까이 가면 눈꺼풀을 꼭 닫는다. 사막 식물도 한낮에는 잎을 접거나 숨구멍을 닫아 몸의 물이 날아가지 않게 지킨다."},
	{"id": "dune_hound", "base": "rift_hound", "planet": "solaris", "zone": "plains", "scale_mult": 0.95, "color": "#fb923c", "hide": "#b0a48e",
		"wavelength": "590nm", "max": 2,
		"name": "모래갈래얼굴개", "latin": "Bifaciocanis arenaria", "biome": "모래 언덕 평원",
		"desc": "모래 언덕 사이를 도는, 털빛이 모래와 같은 갈래얼굴개. 얼굴이 갈라지면 안쪽에서 주황빛이 번진다.",
		"deep_note": "몸빛이 모래와 같아 움직이기 전에는 눈에 잘 띄지 않는다(보호색). 갈라진 틈으로 빛이 새면 경고다. 얼굴이 열리기 시작할 때 물러나라."},
	{"id": "heat_hart", "base": "hollow_hart", "planet": "solaris", "zone": "basin", "scale_mult": 0.9, "color": "#fde68a", "hide": "#bfb4a3",
		"wavelength": "575nm", "max": 4,
		"name": "아지랑이빈갈비사슴", "latin": "Costavacua aestuans", "biome": "사막 분지 아지랑이 속",
		"desc": "한낮의 아지랑이 속을 무리 지어 걷는 빈갈비사슴. 멀리서 보면 무리 전체가 일렁이며 녹아내리는 것 같다.",
		"deep_note": "달궈진 땅 바로 위의 뜨거운 공기를 지나며 빛이 휘어서, 먼 풍경이 일렁여 보인다(아지랑이). 무리는 그 속에서도 한 박자도 어긋나지 않고 함께 걷는다."},
	# ---------------------------------------------------------------- 므네모시네-II (★2)
	{"id": "relic_maw", "base": "vine_maw", "planet": "mnemosyne", "zone": "ruins", "scale_mult": 1.1, "color": "#fcd34d", "hide": "#9c8f7a",
		"wavelength": "580nm", "max": 2,
		"name": "유적아가리풀", "latin": "Faucicarpa ruderalis", "biome": "설계자 유적 돌틈",
		"desc": "설계자 유적의 무너진 돌 틈에 뿌리내린 큰 아가리주머니풀. 주머니 겉이 돌먼지를 뒤집어써 유적의 일부처럼 보인다.",
		"deep_note": "돌 틈의 흙에는 양분이 적어서, 주머니로 붙잡은 작은 생물에게서 질소를 얻는다. 주머니가 이쪽으로 기울며 입을 벌리면 경고다. 팔 길이 밖으로 물러나라."},
]
