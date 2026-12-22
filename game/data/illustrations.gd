extends RefCounted
## v4.5 §3: the science illustrations (spec 2026-12-05-exolens-v4.5-design.md).
## Each picture is a Blender render, res://assets/illustrations/<id>.jpg (1024×640), with
## res://assets/illustrations/<id>.json beside it: {"size": [w, h], "anchors": {key: [x, y]}}, the
## points the labels point at, 0..1 from the top-left. Words are never baked into a picture: the game
## draws the labels over it, in the words of the chosen level (ALL[id]["labels"][key][level]).
## ALL: the labels of each picture; FOR_CONCEPT: concept card -> picture; FOR_NOTE: science note -> concept card.

const DIR := "res://assets/illustrations/"

## id -> {"title": String, "labels": {anchor key: {"elementary": String, "middle": String, "high": String}}}
const ALL := {
	"water_cycle": {"title": "물의 여행", "labels": {
		"sea": {"elementary": "바다", "middle": "바다", "high": "해양"},
		"evaporation": {"elementary": "물이 수증기가 돼요", "middle": "증발", "high": "증발(잠열 흡수)"},
		"cloud": {"elementary": "작은 물방울이 모여요", "middle": "응결 → 구름", "high": "응결(잠열 방출)"},
		"rain": {"elementary": "비가 내려요", "middle": "강수", "high": "강수"},
		"river": {"elementary": "강이 바다로 흘러요", "middle": "유출(강)", "high": "지표 유출"},
		"mountain": {"elementary": "강이 시작되는 산", "middle": "산 · 상류", "high": "지형성 강수"},
	}},
	"strata_fossils": {"title": "지층과 화석", "labels": {
		"layer_old": {"elementary": "먼저 쌓인 아래층", "middle": "오래된 지층", "high": "하부층(오래됨)"},
		"layer_new": {"elementary": "나중에 쌓인 위층", "middle": "새로운 지층", "high": "상부층(젊음)"},
		"fossil": {"elementary": "옛 생물의 흔적", "middle": "화석", "high": "표준·시상 화석"},
		"cliff": {"elementary": "깎여 드러난 절벽", "middle": "지층이 드러난 절벽", "high": "노두(절벽)"},
	}},
	"rocks_minerals": {"title": "돌과 광물", "labels": {
		"crystal": {"elementary": "반짝이는 수정", "middle": "석영(수정)", "high": "석영 SiO₂ 결정"},
		"sulfur": {"elementary": "노란 황", "middle": "황(화산 둘레)", "high": "자연황 침전"},
		"basalt": {"elementary": "용암이 식은 돌", "middle": "현무암(화성암)", "high": "현무암(세립질)"},
		"sandstone": {"elementary": "모래가 굳은 돌", "middle": "사암(퇴적암)", "high": "사암(쇄설성 퇴적암)"},
	}},
	"food_chain": {"title": "먹이 사슬", "labels": {
		"sun": {"elementary": "햇빛", "middle": "태양(에너지의 시작)", "high": "태양 에너지 유입"},
		"plant": {"elementary": "햇빛으로 양분을 만들어요", "middle": "생산자", "high": "생산자(1영양 단계)"},
		"grazer": {"elementary": "식물을 먹어요", "middle": "1차 소비자", "high": "1차 소비자(초식)"},
		"hunter": {"elementary": "초식 동물을 먹어요", "middle": "2차 소비자", "high": "2차 소비자(육식)"},
		"decomposer": {"elementary": "죽은 생물을 흙으로", "middle": "분해자", "high": "분해자(물질 순환)"},
	}},
	"animal_life_cycle": {"title": "나비의 한살이", "labels": {
		"egg": {"elementary": "알", "middle": "알", "high": "알(배 발생)"},
		"larva": {"elementary": "애벌레가 잎을 먹어요", "middle": "애벌레(유충)", "high": "유충(섭식·생장)"},
		"pupa": {"elementary": "번데기 속에서 변해요", "middle": "번데기", "high": "번데기(조직 재편)"},
		"adult": {"elementary": "날개 달린 어른벌레", "middle": "어른벌레(성충)", "high": "성충(번식)"},
	}},
	"plant_growth": {"title": "식물이 자라는 데 필요한 것", "labels": {
		"light": {"elementary": "햇빛을 받아요", "middle": "빛", "high": "빛(광합성 에너지)"},
		"water": {"elementary": "물을 줘요", "middle": "물", "high": "물(물관으로 이동)"},
		"air": {"elementary": "공기도 필요해요", "middle": "공기(이산화탄소)", "high": "CO₂ 흡수(기공)"},
		"soil": {"elementary": "흙 속의 양분", "middle": "흙(무기 양분)", "high": "토양(N·P·K)"},
		"leaf": {"elementary": "잎이 양분을 만들어요", "middle": "잎(광합성)", "high": "잎(광합성·증산)"},
		"root": {"elementary": "뿌리가 물을 빨아요", "middle": "뿌리(물 흡수)", "high": "뿌리털(흡수)"},
	}},
	"solar_system": {"title": "별과 행성의 가족", "labels": {
		"star": {"elementary": "스스로 빛나는 별", "middle": "항성", "high": "항성(핵융합)"},
		"rocky_planet": {"elementary": "땅이 단단한 행성", "middle": "암석 행성", "high": "암석 행성(규산염)"},
		"gas_giant": {"elementary": "아주 큰 가스 행성", "middle": "가스 행성", "high": "거대 가스 행성(H·He)"},
		"orbit": {"elementary": "행성이 도는 길", "middle": "궤도(공전)", "high": "궤도(T² = k·a³)"},
		"moon": {"elementary": "행성 둘레를 도는 위성", "middle": "위성", "high": "위성(조석 가열)"},
	}},
	"day_night": {"title": "낮과 밤", "labels": {
		"sun": {"elementary": "해(별)", "middle": "항성(빛)", "high": "항성 복사"},
		"day_side": {"elementary": "해를 보는 쪽은 낮", "middle": "낮인 쪽", "high": "낮 반구"},
		"night_side": {"elementary": "반대쪽은 밤", "middle": "밤인 쪽", "high": "밤 반구"},
		"axis": {"elementary": "팽이처럼 도는 축", "middle": "자전축", "high": "자전축(항성일)"},
	}},
	"seasons": {"title": "계절이 생기는 까닭", "labels": {
		"sun": {"elementary": "해", "middle": "태양", "high": "태양 복사"},
		"tilt": {"elementary": "비스듬히 기운 축", "middle": "자전축 기울기 23.5°", "high": "자전축 경사 23.5°"},
		"summer_side": {"elementary": "해가 높아 더운 여름", "middle": "여름(남중 고도 높음)", "high": "여름 반구(sin h 큼)"},
		"winter_side": {"elementary": "해가 낮아 추운 겨울", "middle": "겨울(남중 고도 낮음)", "high": "겨울 반구(sin h 작음)"},
		"orbit": {"elementary": "해 둘레를 도는 길", "middle": "공전 궤도", "high": "공전 궤도면"},
	}},
	"shadow_sun": {"title": "해의 높이와 그림자", "labels": {
		"sun_high": {"elementary": "한낮: 해가 높아요", "middle": "태양 고도 높음(정오)", "high": "높은 고도 h"},
		"sun_low": {"elementary": "아침·저녁: 해가 낮아요", "middle": "태양 고도 낮음", "high": "낮은 고도 h"},
		"shadow_short": {"elementary": "짧은 그림자", "middle": "짧은 그림자", "high": "짧은 그림자(고도 큼)"},
		"shadow_long": {"elementary": "긴 그림자", "middle": "긴 그림자", "high": "긴 그림자(고도 작음)"},
	}},
	"light_reflection": {"title": "빛의 반사", "labels": {
		"light_source": {"elementary": "빛이 나오는 곳", "middle": "광원", "high": "광원"},
		"mirror": {"elementary": "매끄러운 거울", "middle": "거울(반사면)", "high": "평면거울(법선)"},
		"ray_in": {"elementary": "들어오는 빛", "middle": "입사광", "high": "입사광(입사각)"},
		"ray_out": {"elementary": "튕겨 나가는 빛", "middle": "반사광", "high": "반사광(반사각)"},
		"moon": {"elementary": "햇빛을 받아 빛나는 달", "middle": "달(반사광으로 빛남)", "high": "달(알베도 약 0.12)"},
	}},
	"acid_base": {"title": "산성과 염기성", "labels": {
		"acid": {"elementary": "식초 같은 산성", "middle": "산성(pH < 7)", "high": "산성: [H⁺] 많음"},
		"neutral": {"elementary": "물 같은 중성", "middle": "중성(pH 7)", "high": "중성 pH 7(25°C)"},
		"base": {"elementary": "비눗물 같은 염기성", "middle": "염기성(pH > 7)", "high": "염기성: [OH⁻] 많음"},
		"litmus": {"elementary": "색이 바뀌는 종이", "middle": "리트머스 종이", "high": "지시약(리트머스)"},
	}},
	"camouflage": {"title": "보호색과 경고색", "labels": {
		"hidden_animal": {"elementary": "주변 색과 닮아 숨어요", "middle": "보호색(위장)", "high": "위장(배경 맞추기)"},
		"visible_animal": {"elementary": "화려한 색으로 알려요", "middle": "경고색", "high": "경고색(정직한 신호)"},
		"background": {"elementary": "동물이 숨는 배경", "middle": "배경", "high": "배경(시각 대비)"},
	}},
	"fire_needs": {"title": "불이 붙는 세 조건", "labels": {
		"fuel": {"elementary": "탈 물질(나무)", "middle": "탈 물질(연료)", "high": "연료(환원제)"},
		"oxygen": {"elementary": "공기 속 산소", "middle": "산소", "high": "산소(산화제)"},
		"heat": {"elementary": "뜨거운 열", "middle": "발화점 이상의 온도", "high": "활성화 에너지(열)"},
		"flame": {"elementary": "불꽃이 타올라요", "middle": "연소(빛과 열)", "high": "연소(발열 산화)"},
	}},
	"breathing": {"title": "숨쉬기", "labels": {
		"nose": {"elementary": "코로 숨을 쉬어요", "middle": "코(공기의 입구)", "high": "기도(코·기관)"},
		"lungs": {"elementary": "공기가 드나드는 폐", "middle": "폐(폐포)", "high": "폐포(기체 교환)"},
		"oxygen_in": {"elementary": "산소가 들어가요", "middle": "산소 들어감", "high": "O₂ → 혈액"},
		"co2_out": {"elementary": "이산화탄소가 나가요", "middle": "이산화탄소 나감", "high": "CO₂ → 폐포"},
		"tank": {"elementary": "산소통", "middle": "산소통(산소 공급)", "high": "산소 공급 장치"},
	}},
	"habitats": {"title": "사는 곳에 맞춘 몸", "labels": {
		"desert_animal": {"elementary": "사막: 물을 아껴요", "middle": "사막 동물(물 절약)", "high": "사막 적응(열 방출)"},
		"ice_animal": {"elementary": "얼음 땅: 몸이 따뜻해요", "middle": "극지 동물(열 보존)", "high": "극지 적응(베르그만)"},
		"water_animal": {"elementary": "물속: 헤엄을 잘 쳐요", "middle": "수중 동물(유선형)", "high": "수중 적응(유선형)"},
		"fur": {"elementary": "두꺼운 털", "middle": "털과 지방층(단열)", "high": "단열(털·지방)"},
		"fins": {"elementary": "헤엄치는 지느러미", "middle": "지느러미", "high": "지느러미(추진·균형)"},
	}},
	"gravity": {"title": "행성마다 다른 무게", "labels": {
		"scale_light": {"elementary": "저울 눈금이 작아요", "middle": "가벼운 무게(약한 g)", "high": "W = mg (g 작음)"},
		"scale_heavy": {"elementary": "저울 눈금이 커요", "middle": "무거운 무게(강한 g)", "high": "W = mg (g 큼)"},
		"small_planet": {"elementary": "작고 가벼운 행성", "middle": "작은 행성(질량 작음)", "high": "작은 M → 작은 g"},
		"big_planet": {"elementary": "크고 무거운 행성", "middle": "큰 행성(질량 큼)", "high": "g = GM/r²"},
	}},
	"atmosphere": {"title": "행성을 감싼 대기", "labels": {
		"air_layer": {"elementary": "행성을 감싼 공기", "middle": "대기층", "high": "대기(공기 기둥)"},
		"planet": {"elementary": "행성", "middle": "행성 표면", "high": "지표(기압 최대)"},
		"space": {"elementary": "공기가 없는 우주", "middle": "우주(거의 진공)", "high": "우주(거의 진공)"},
		"gas": {"elementary": "공기를 이루는 기체", "middle": "대기 성분(기체)", "high": "기체 조성(N₂·O₂)"},
	}},
	"radiation": {"title": "방사선과 차폐", "labels": {
		"star": {"elementary": "빛나는 별", "middle": "별(방사선 근원)", "high": "항성(전리 방사선)"},
		"shield_rock": {"elementary": "바위 뒤는 안전해요", "middle": "차폐(두꺼운 암석)", "high": "차폐(지수 감쇠)"},
		"explorer": {"elementary": "숨은 탐사대원", "middle": "탐사대원(차폐 뒤)", "high": "피폭 줄이기"},
		"rays": {"elementary": "보이지 않는 센 에너지", "middle": "방사선", "high": "방사선(거리² 반비례)"},
	}},
	"states_of_matter": {"title": "물의 세 가지 상태", "labels": {
		"ice": {"elementary": "단단한 얼음(고체)", "middle": "고체", "high": "고체(분자 고정)"},
		"water": {"elementary": "흐르는 물(액체)", "middle": "액체", "high": "액체(분자 이동)"},
		"vapor": {"elementary": "보이지 않는 수증기", "middle": "기체(수증기)", "high": "기체(분자 자유)"},
		"steam": {"elementary": "하얀 김(작은 물방울)", "middle": "김(식어서 생긴 물방울)", "high": "김(응결한 물방울)"},   # v4.8.1: what one sees is no gas
		"heat": {"elementary": "열을 받아요", "middle": "가열(열에너지)", "high": "잠열 흡수"},
	}},
	"tides": {"title": "밀물과 썰물", "labels": {
		"moon": {"elementary": "끌어당기는 달", "middle": "달(조석력)", "high": "위성(M/d³)"},
		"bulge": {"elementary": "부풀어 오른 바닷물", "middle": "조석 부풂", "high": "조석 팽대부"},
		"low_tide": {"elementary": "물이 빠진 썰물", "middle": "간조(썰물)", "high": "간조"},
		"high_tide": {"elementary": "물이 찬 밀물", "middle": "만조(밀물)", "high": "만조"},
	}},
	"photosynthesis": {"title": "광합성", "labels": {
		"sun": {"elementary": "햇빛", "middle": "빛에너지", "high": "빛(명반응)"},
		"leaf": {"elementary": "양분을 만드는 잎", "middle": "잎(엽록체)", "high": "엽록체"},
		"co2": {"elementary": "이산화탄소가 들어가요", "middle": "이산화탄소", "high": "6CO₂"},
		"water": {"elementary": "뿌리에서 온 물", "middle": "물", "high": "6H₂O"},
		"oxygen": {"elementary": "산소가 나와요", "middle": "산소", "high": "6O₂(물에서 나옴)"},
		"sugar": {"elementary": "양분(당)이 생겨요", "middle": "포도당(양분)", "high": "C₆H₁₂O₆"},
	}},
	"classification": {"title": "생물 분류", "labels": {
		"group_legs": {"elementary": "다리가 있는 무리", "middle": "다리로 걷는 무리", "high": "형질: 다리"},
		"group_wings": {"elementary": "날개가 있는 무리", "middle": "날개로 나는 무리", "high": "형질: 날개"},
		"group_plants": {"elementary": "양분을 만드는 무리", "middle": "식물(생산자)", "high": "독립 영양 생물"},
		"tree": {"elementary": "나뭇가지처럼 나눠요", "middle": "분류 단계", "high": "계통수(공통 조상)"},
	}},
	"volcanoes": {"title": "화산의 속", "labels": {
		"magma": {"elementary": "땅속의 뜨거운 마그마", "middle": "마그마", "high": "마그마(규산염 용융체)"},
		"vent": {"elementary": "마그마가 나오는 구멍", "middle": "분화구", "high": "화도·분화구"},
		"lava": {"elementary": "흘러내리는 용암", "middle": "용암", "high": "용암류"},
		"ash": {"elementary": "솟구치는 화산재", "middle": "화산재·가스", "high": "화산재·SO₂"},
		"crust": {"elementary": "단단한 땅껍질", "middle": "지각", "high": "지각(판)"},
	}},
	"star_life": {"title": "별의 일생", "labels": {
		"red_dwarf": {"elementary": "작고 붉은 별: 오래 살아요", "middle": "적색왜성", "high": "적색왜성(수조 년)"},
		"sun_like": {"elementary": "해와 비슷한 별", "middle": "태양 같은 별", "high": "주계열성(G형)"},
		"giant": {"elementary": "크게 부푼 늙은 별", "middle": "거성", "high": "적색 거성"},
		"pulsar": {"elementary": "빛을 돌리는 펄서", "middle": "펄서(중성자별)", "high": "펄서(자전하는 빔)"},
	}},
	"planet_sky": {"title": "달의 모양 변화", "labels": {
		"moon_full": {"elementary": "둥근 보름달", "middle": "보름달", "high": "망(위상각 0°)"},
		"moon_half": {"elementary": "반쪽만 밝은 반달", "middle": "반달(상현·하현)", "high": "상현·하현(90°)"},
		"moon_new": {"elementary": "달이 안 보여요", "middle": "삭(안 보임)", "high": "삭(위상각 180°)"},
		"sunlight": {"elementary": "해에서 오는 빛", "middle": "햇빛 방향", "high": "태양광 입사 방향"},
	}},
	"magnetism": {"title": "자기장과 오로라", "labels": {
		"compass": {"elementary": "극을 가리키는 나침반", "middle": "나침반", "high": "자침(자기력선 방향)"},
		"field_lines": {"elementary": "보이지 않는 자석의 힘", "middle": "자기력선", "high": "자기장(쌍극자)"},
		"aurora": {"elementary": "하늘이 빛나는 오로라", "middle": "오로라", "high": "오로라(원자 들뜸)"},
		"pole": {"elementary": "극지방", "middle": "자기극", "high": "자기극"},
	}},
	"sound": {"title": "소리의 전달", "labels": {
		"source": {"elementary": "떨리는 물체", "middle": "음원(진동)", "high": "음원"},
		"waves": {"elementary": "공기를 타고 퍼지는 떨림", "middle": "음파", "high": "종파(압력 변화)"},
		"ear": {"elementary": "소리를 듣는 귀", "middle": "귀(고막)", "high": "고막(20~20,000 Hz)"},
		"no_air": {"elementary": "공기가 없으면 조용해요", "middle": "진공(소리 없음)", "high": "진공(매질 없음)"},
	}},
	"weather": {"title": "날씨가 생기는 까닭", "labels": {
		"cloud": {"elementary": "물방울이 모인 구름", "middle": "구름(응결)", "high": "구름(이슬점 도달)"},
		"wind": {"elementary": "공기가 움직여요", "middle": "바람(고기압→저기압)", "high": "기압 경도력"},
		"rain": {"elementary": "비가 내려요", "middle": "강수", "high": "강수"},
		"sun": {"elementary": "땅을 데우는 해", "middle": "태양 복사", "high": "차등 가열"},
	}},
	"electricity": {"title": "정전기와 방전", "labels": {
		"crystal": {"elementary": "흔들면 전기가 나는 수정", "middle": "압전 결정(석영)", "high": "압전 효과"},
		"spark": {"elementary": "번쩍 튀는 불꽃", "middle": "방전", "high": "절연 파괴(방전)"},
		"charge": {"elementary": "쌓인 전기", "middle": "정전기(전하)", "high": "전하 분리"},
	}},
	"rocket": {"title": "로켓이 나는 원리", "labels": {
		"thrust": {"elementary": "위로 미는 힘", "middle": "추력", "high": "추력 F"},
		"exhaust": {"elementary": "아래로 뿜는 가스", "middle": "분사 가스(작용)", "high": "작용·반작용"},
		"gravity_pull": {"elementary": "아래로 당기는 중력", "middle": "중력(무게)", "high": "무게 mg"},
	}},
	"bioluminescence": {"title": "스스로 빛나는 생물", "labels": {
		"glow_organ": {"elementary": "빛을 내는 기관", "middle": "발광 기관", "high": "발광 기관(루시페린)"},
		"light": {"elementary": "스스로 내는 빛", "middle": "생물발광", "high": "차가운 빛(청록)"},
		"deep_sea": {"elementary": "햇빛이 없는 깊은 바다", "middle": "심해(빛 없음)", "high": "무광층"},
	}},
	"ocean_life": {"title": "물속의 생명", "labels": {
		"gills": {"elementary": "물속 산소를 마시는 아가미", "middle": "아가미", "high": "아가미(역류 교환)"},
		"buoyancy": {"elementary": "물이 몸을 떠받쳐요", "middle": "부력", "high": "부력 ρVg"},
		"pressure": {"elementary": "깊을수록 세게 눌러요", "middle": "수압(10 m에 1기압)", "high": "P = P₀ + ρgh"},
		"deep_glow": {"elementary": "스스로 파란빛을 내요", "middle": "심해 발광", "high": "청색광(투과 최대)"},
	}},
	"earth_hazards": {"title": "지진·해일·운석", "labels": {
		"quake": {"elementary": "땅이 흔들리는 지진", "middle": "지진(P파·S파)", "high": "진원·지진파"},
		"tsunami": {"elementary": "몰려오는 큰 파도", "middle": "쓰나미(해일)", "high": "천해파 v = √(gh)"},
		"meteor": {"elementary": "하늘에서 떨어진 운석", "middle": "운석", "high": "유성체 → 운석"},
	}},
}

## concept card id (data/education.gd CONCEPTS) -> illustration id
const FOR_CONCEPT := {
	"water_cycle": "water_cycle",
	"strata_fossils": "strata_fossils",
	"rocks_minerals": "rocks_minerals",
	"food_chain": "food_chain",
	"animal_life_cycle": "animal_life_cycle",
	"plant_growth": "plant_growth",
	"solar_system": "solar_system",
	"day_night": "day_night",
	"seasons": "seasons",
	"shadow_sun": "shadow_sun",
	"light_reflection": "light_reflection",
	"acid_base": "acid_base",
	"camouflage": "camouflage",
	"fire_needs": "fire_needs",
	"breathing": "breathing",
	"habitats": "habitats",
	"gravity": "gravity",
	"atmosphere": "atmosphere",
	"radiation": "radiation",
	"states_of_matter": "states_of_matter",
	"tides": "tides",
	"photosynthesis": "photosynthesis",
	"classification": "classification",
	"volcanoes": "volcanoes",
	"star_life": "star_life",
	"planet_sky": "planet_sky",
	"magnetism": "magnetism",
	"sound": "sound",
	"weather": "weather",
	"electricity": "electricity",
	"rocket": "rocket",
	"bioluminescence": "bioluminescence",
	"ocean_life": "ocean_life",
	"earth_hazards": "earth_hazards",
	"ocean_tides": "tides",
	"archaeology_base6": "strata_fossils",
	"strange_animals": "camouflage",
}

## science note id (data/science_notes.gd) -> the concept card whose picture explains it (the HUD banner's "자세히")
const FOR_NOTE := {
	"crystal_discharge": "electricity",
	"tidal_surge": "tides",
	"lightning_fire": "fire_needs",
	"spore_fog": "breathing",
	"solar_flare": "radiation",
	"sandstorm": "weather",
	"fumarole": "volcanoes",
	"acid": "acid_base",
	"volcanic_bombs": "volcanoes",
	"acid_rain": "acid_base",
	"cryo_geyser": "volcanoes",
	"thin_ice": "states_of_matter",
	"magnetic_storm": "magnetism",
	"micrometeorites": "atmosphere",
	"gravity_anomaly": "gravity",
	"radiation": "radiation",
	"co2_pool": "breathing",
	"lava_tube": "volcanoes",
	"icicles": "states_of_matter",
	"river_tidal": "tides",
	"river_blackwater": "food_chain",
	"methane_bubble": "fire_needs",
	"river_flashflood": "water_cycle",
	"river_lava": "volcanoes",
	"river_methane": "states_of_matter",
	"river_plasma": "states_of_matter",
	"static_storm": "electricity",
	"infrasound": "sound",
	"tidal_quake": "tides",
	"red_dwarf_flare": "radiation",
	"terminator_wind": "weather",
	"pulsar_burst": "star_life",
	"tidal_lock": "day_night",
	"low_gravity": "gravity",
	"day_night": "day_night",
	"solstice": "seasons",
	"bioluminescence": "bioluminescence",
	"giant_tides": "ocean_tides",
	"intertidal_life": "ocean_tides",
	"low_gravity_flight": "gravity",
	"impact_volcanism": "volcanoes",
	"buoyancy": "ocean_life",
	"plate_volcano": "volcanoes",
	"ps_waves": "earth_hazards",
	"tsunami_recede": "earth_hazards",
	"meteor_terms": "earth_hazards",
	"gills_oxygen": "ocean_life",
	"water_pressure": "ocean_life",
	"deep_glow": "ocean_life",
	"synchrony": "bioluminescence",
	"freezing": "camouflage",
	"deimatic": "camouflage",
	"ultra_black": "camouflage",
	"mimicry": "sound",
	"plant_tracking": "plant_growth",      # v4.7: plants move ...
	"carnivorous_plant": "plant_growth",   # ... and feed
}

## Tests and screenshots read their placeholder pictures (<id>.jpg + <id>.json) from here instead of DIR.
static var override_dir := ""

## False on the web build, which runs without threads: there a "threaded" load runs on the game's own
## frame, so nothing is warmed ahead and a picture card loads its picture when it opens.
static var threads := OS.has_feature("threads") or not OS.has_feature("web")

const KEEP := 4                      # full pictures kept loaded (1024×640 each); older ones are let go
const THUMB := Vector2i(256, 160)    # the small copy for grids and banners

static var _textures := {}           # id -> Texture2D, the last KEEP pictures used
static var _order: Array = []        # ids, least recently used first
static var _thumbs := {}             # id -> Texture2D (small)
static var _anchors := {}            # id -> {key: Vector2}

## The illustration of a concept card, or "" when it has none.
static func for_concept(concept_id: String) -> String:
	return FOR_CONCEPT.get(concept_id, "")

## The concept card a science note opens with its "자세히", or "" when none fits. A field card shows on
## the HUD as the note "card:<concept id>" and opens its own card.
static func concept_for_note(note_id: String) -> String:
	if note_id.begins_with("card:"):
		var c := note_id.substr(5)
		return c if FOR_CONCEPT.has(c) else ""
	return FOR_NOTE.get(note_id, "")

static func path(id: String) -> String:
	return (override_dir if override_dir != "" else DIR) + id + ".jpg"

## True when the picture's file is there (it may still be loading).
static func has_picture(id: String) -> bool:
	if id == "":
		return false
	if override_dir != "":
		return FileAccess.file_exists(path(id))
	return ResourceLoader.exists(path(id))

## The picture (cached), or null when the file is missing. Waits for a load warm() started.
static func texture(id: String) -> Texture2D:
	if not has_picture(id):
		return null
	if _textures.has(id):
		_touch(id)
		return _textures[id]
	var p := path(id)
	var t: Texture2D = null
	if override_dir != "":
		var img := Image.load_from_file(p)
		t = ImageTexture.create_from_image(img) if img != null and not img.is_empty() else null
	elif ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		t = ResourceLoader.load_threaded_get(p) as Texture2D
	else:
		t = load(p) as Texture2D
	if t != null:
		_textures[id] = t
		_touch(id)
		while _order.size() > KEEP:
			_textures.erase(_order.pop_front())
	return t

## The picture if it is loaded, else null — and it starts loading on a thread. Never waits (a card polls it
## each frame, so opening one never stalls the game).
static func ready_texture(id: String) -> Texture2D:
	if not has_picture(id):
		return null
	if _textures.has(id) or override_dir != "" or not threads:   # placeholders are small; no threads: now
		return texture(id)
	match ResourceLoader.load_threaded_get_status(path(id)):
		ResourceLoader.THREAD_LOAD_LOADED:
			return texture(id)
		ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			warm(id)
	return null

## Starts loading a picture on a thread (a banner shows it soon); texture() picks it up.
static func warm(id: String) -> void:
	if id == "" or not threads or _textures.has(id) or override_dir != "" or not has_picture(id):
		return
	var p := path(id)
	if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		ResourceLoader.load_threaded_request(p)

## The small copy (THUMB) for grids and banners: its own file, thumbs/<id>.jpg (made by
## tools/blender/make_illustration_thumbs.py), so it never loads the full picture or reads a texture back
## from the GPU. null when there is none.
static func thumb(id: String) -> Texture2D:
	if _thumbs.has(id):
		return _thumbs[id]
	if not has_picture(id):
		return null
	var t: Texture2D = null
	if override_dir != "":   # placeholder pictures: small files, scaled here
		var img := Image.load_from_file(path(id))
		if img != null and not img.is_empty():
			img.resize(THUMB.x, THUMB.y, Image.INTERPOLATE_BILINEAR)
			t = ImageTexture.create_from_image(img)
	elif ResourceLoader.exists(DIR + "thumbs/" + id + ".jpg"):
		t = load(DIR + "thumbs/" + id + ".jpg") as Texture2D
	if t != null:
		_thumbs[id] = t
	return t

static func clear_cache() -> void:
	_textures.clear()
	_order.clear()
	_thumbs.clear()
	_anchors.clear()

static func _touch(id: String) -> void:
	_order.erase(id)
	_order.append(id)

## The label points of a picture: {key: Vector2 (0..1)} (none without its .json).
static func anchors(id: String) -> Dictionary:
	if _anchors.has(id):
		return _anchors[id]
	var out := {}
	var p := (override_dir if override_dir != "" else DIR) + id + ".json"
	if id != "" and FileAccess.file_exists(p):
		var j = JSON.parse_string(FileAccess.get_file_as_string(p))
		if j is Dictionary and j.get("anchors") is Dictionary:
			for k in j["anchors"]:
				var a = j["anchors"][k]
				if a is Array and a.size() >= 2:
					out[k] = Vector2(clampf(float(a[0]), 0.0, 1.0), clampf(float(a[1]), 0.0, 1.0))
	_anchors[id] = out
	return out

## A label's words at a level (elementary → middle → high fallback, then the key).
static func label(id: String, key: String, level: String) -> String:
	var l: Dictionary = ALL.get(id, {}).get("labels", {}).get(key, {})
	for lv in [level, "elementary", "middle", "high"]:
		if l.has(lv):
			return l[lv]
	return key
