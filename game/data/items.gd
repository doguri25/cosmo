extends RefCounted
## Victor's workshop (spec v4.6 §I). Gear is bought at Lv1 and upgraded one level at a time up to Lv5;
## its effect follows a five-value table ("levels": Lv1..Lv5, "none": without it or broken). A gear
## item with more than one effect keeps the others in "sub" (the same shape). Gear wears with use:
## "wear" = [% at Lv1, per how many units of its use] — a scan, a capture, a warp, a landing, a hard
## landing and an analysis are one unit each; the others count seconds, metres or points of damage.
## Lv5 wears 0.7 × Lv1 (linear between), the mechanic 0.75 ×. At 0 % the gear is broken: its effect
## is off until it is repaired. resist: the damage channel the item cuts (its "levels" are the share
## left; the jet boots keep theirs in sub "resist").
## Damage channels: heat, cold, radiation, acid, gas, electric, push.
## Consumables have no level and no wear: up to CONSUMABLE_MAX of each, bought at the hub, used anywhere.

const LEVEL_MAX := 5
const UPGRADE_MULT := [1.0, 1.6, 2.5, 4.0]   # the price of Lv2..Lv5, × the Lv1 price
const REPAIR_RATE := 0.003                   # repair: missing % × money spent up to the level × this
const WEAR_LOW := 20.0                       # a notice when the durability falls under this
const WEAR_LV5 := 0.7                        # Lv5 wears this much of Lv1 (linear between)
const CONSUMABLE_MAX := 5
const RESIST := [0.8, 0.65, 0.5, 0.35, 0.28]   # the six resist suits: the damage left, Lv1..Lv5

## "show": the effect text, one entry per part: [sub key ("" = main), kind, format]. kind: "dec" (1 − v)
## in %, "inc" (v − 1) in %, "mul" the value as a multiplier, "num" the value as it is.
const SHOP := [
	{"id": "o2_tank_2", "name": "고압 산소통 Mk.II", "cost_cr": 540, "cost_sp": 0, "cat": "gear", "resist": "",
		"desc": "산소 소모를 줄인다. 산소가 희박한 행성의 필수품.",
		"levels": [0.9, 0.8, 0.7, 0.6, 0.55], "none": 1.0, "show": [["", "dec", "산소 소모 −%s%%"]],
		"wear": [1.0, 30.0], "wear_text": "산소가 줄어드는 행성에서 30초마다 1%"},
	{"id": "quantum_scan", "name": "양자 스캐너 칩", "cost_cr": 500, "cost_sp": 220, "cat": "gear", "resist": "",
		"desc": "스캔 속도를 올린다. 스캔 거리는 광역 스캔 렌즈가 맡는다.",
		"levels": [1.15, 1.3, 1.45, 1.6, 1.75], "none": 1.0, "show": [["", "inc", "스캔 속도 +%s%%"]],
		"wear": [2.0, 1.0], "wear_text": "스캔을 끝낼 때마다 2%"},
	{"id": "stasis_amp", "name": "강화 포획 코어", "cost_cr": 630, "cost_sp": 180, "cat": "gear", "resist": "",
		"desc": "포획 속도를 올린다.",
		"levels": [1.15, 1.3, 1.45, 1.6, 1.75], "none": 1.0, "show": [["", "inc", "포획 속도 +%s%%"]],
		"wear": [3.0, 1.0], "wear_text": "포획할 때마다 3%"},
	{"id": "plasma_core", "name": "고출력 레이저", "cost_cr": 720, "cost_sp": 220, "cat": "gear", "resist": "",
		"desc": "레이저 위력을 높인다 — 위험한 생물을 더 빨리 제압한다.",
		"levels": [1.25, 1.5, 1.75, 2.0, 2.3], "none": 1.0, "show": [["", "mul", "레이저 위력 ×%s"]],
		"wear": [1.0, 3.0], "wear_text": "쏘는 3초마다 1%"},
	{"id": "jet_boots", "name": "제트 부츠", "cost_cr": 810, "cost_sp": 250, "cat": "gear", "resist": "push",
		"desc": "더 빨리 걷고 더 높이 뛴다. 물살과 충격파에 덜 밀린다.",
		"levels": [1.08, 1.15, 1.22, 1.3, 1.35], "none": 1.0,
		"sub": {"jump": {"levels": [1.06, 1.12, 1.18, 1.25, 1.3], "none": 1.0},
			"resist": {"levels": RESIST, "none": 1.0},
			"current": {"levels": [0.9, 0.8, 0.7, 0.6, 0.55], "none": 1.0}},
		"show": [["", "inc", "이동 +%s%%"], ["jump", "mul", "점프 ×%s"], ["resist", "dec", "밀림 −%s%%"]],
		"wear": [1.0, 150.0], "wear_text": "150 m 걸을 때마다 1%"},
	{"id": "heat_coat", "name": "내열 코팅", "cost_cr": 680, "cost_sp": 220, "cat": "resist", "resist": "heat",
		"desc": "용암·화산탄·열기 피해를 줄인다.",
		"levels": RESIST, "none": 1.0, "show": [["", "dec", "열 피해 −%s%%"]],
		"wear": [1.0, 2.0], "wear_text": "피해를 막는 2초마다 1%"},
	{"id": "cold_heater", "name": "보온 히터", "cost_cr": 680, "cost_sp": 220, "cat": "resist", "resist": "cold",
		"desc": "액체 메탄·극저온 피해를 줄인다.",
		"levels": RESIST, "none": 1.0, "show": [["", "dec", "냉기 피해 −%s%%"]],
		"wear": [1.0, 2.0], "wear_text": "피해를 막는 2초마다 1%"},
	{"id": "rad_shield", "name": "방사선 차폐막", "cost_cr": 760, "cost_sp": 290, "cat": "resist", "resist": "radiation",
		"desc": "플레어·방사선 피해를 줄인다.",
		"levels": RESIST, "none": 1.0, "show": [["", "dec", "방사선 피해 −%s%%"]],
		"wear": [1.0, 2.0], "wear_text": "피해를 막는 2초마다 1%"},
	{"id": "acid_seal", "name": "내산성 실링", "cost_cr": 650, "cost_sp": 200, "cat": "resist", "resist": "acid",
		"desc": "황산 개울·산성비 피해를 줄인다.",
		"levels": RESIST, "none": 1.0, "show": [["", "dec", "산 피해 −%s%%"]],
		"wear": [1.0, 2.0], "wear_text": "피해를 막는 2초마다 1%"},
	{"id": "gas_filter", "name": "다중 가스 필터", "cost_cr": 610, "cost_sp": 180, "cat": "resist", "resist": "gas",
		"desc": "유독가스·CO₂·포자 피해를 줄인다.",
		"levels": RESIST, "none": 1.0, "show": [["", "dec", "가스 피해 −%s%%"]],
		"wear": [1.0, 2.0], "wear_text": "피해를 막는 2초마다 1%"},
	{"id": "insulated_suit", "name": "절연 슈트 라이너", "cost_cr": 580, "cost_sp": 180, "cat": "resist", "resist": "electric",
		"desc": "방전·플라즈마 피해를 줄인다.",
		"levels": RESIST, "none": 1.0, "show": [["", "dec", "전기 피해 −%s%%"]],
		"wear": [1.0, 2.0], "wear_text": "피해를 막는 2초마다 1%"},
	{"id": "armor_plate", "name": "복합 장갑판", "cost_cr": 720, "cost_sp": 220, "cat": "resist", "resist": "",
		"desc": "슈트에 덧대는 판. 어떤 피해든 슈트가 받는 양을 줄인다.",
		"levels": [0.94, 0.88, 0.82, 0.76, 0.7], "none": 1.0, "show": [["", "dec", "모든 슈트 피해 −%s%%"]],
		"wear": [1.0, 8.0], "wear_text": "막은 피해 8마다 1%"},
	{"id": "pod_shield", "name": "탐사정 차폐 확장", "cost_cr": 540, "cost_sp": 140, "cat": "pod", "resist": "",
		"desc": "탐사정의 차폐막을 넓혀 더 멀리서도 대피할 수 있다(기본 8 m).",
		"levels": [10.0, 12.0, 14.0, 16.0, 18.0], "none": 8.0, "show": [["", "num", "대피 반경 %s m"]],
		"wear": [4.0, 1.0], "wear_text": "재해 중에 대피할 때마다 4%"},
	{"id": "rocket_suit", "name": "로켓 슈트", "cost_cr": 940, "cost_sp": 320, "cat": "gear", "resist": "",
		"desc": "공중에서 점프를 누르고 있으면 분사. 추력은 어디서나 같아 중력이 센 행성에선 덜 뜬다.",
		"levels": [0.6, 0.75, 0.9, 1.0, 1.15], "none": 0.0, "show": [["", "mul", "추력 ×%s"]],
		"wear": [1.0, 2.0], "wear_text": "분사 2초마다 1%"},
	{"id": "warp_mk2", "name": "워프 드라이브 Mk.II", "cost_cr": 760, "cost_sp": 270, "cat": "pod", "resist": "",
		"desc": "행성 간 이동 시간을 줄인다.",
		"levels": [0.9, 0.8, 0.7, 0.6, 0.55], "none": 1.0, "show": [["", "dec", "워프 시간 −%s%%"]],
		"wear": [5.0, 1.0], "wear_text": "워프마다 5%"},
	{"id": "exp_radar", "name": "AI 레이더망", "cost_cr": 680, "cost_sp": 400, "cat": "pod", "resist": "",
		"desc": "레이더 범위가 넓어지고 재해 예고가 더 일찍 온다.",
		"levels": [1.25, 1.5, 1.75, 2.0, 2.25], "none": 1.0, "show": [["", "mul", "레이더 범위 ×%s"]],
		"wear": [2.0, 1.0], "wear_text": "행성에 착륙할 때마다 2%"},
	{"id": "nano_mend", "name": "나노 수선젤", "cost_cr": 760, "cost_sp": 260, "cat": "gear", "resist": "",
		"desc": "피해 없이 5초가 지나면 슈트의 찢어진 곳을 스스로 메운다.",
		"levels": [0.2, 0.35, 0.5, 0.7, 0.9], "none": 0.0, "show": [["", "num", "슈트를 초당 %s%%씩 회복"]],
		"wear": [1.0, 5.0], "wear_text": "슈트를 5% 회복할 때마다 1%"},
	{"id": "shock_legs", "name": "낙하 완충기", "cost_cr": 600, "cost_sp": 180, "cat": "gear", "resist": "",
		"desc": "다리에 다는 완충 장치. 더 높은 곳에서 떨어져도 다치지 않는다(기본 15 m/s).",
		"levels": [17.0, 19.0, 21.0, 23.0, 26.0], "none": 15.0,
		"sub": {"fall": {"levels": [0.85, 0.7, 0.55, 0.4, 0.3], "none": 1.0}},
		"show": [["", "num", "안전 낙하 %s m/s"], ["fall", "dec", "낙하 피해 −%s%%"]],
		"wear": [3.0, 1.0], "wear_text": "세게 착지할 때마다 3%"},
	{"id": "dive_kit", "name": "잠수 호흡기", "cost_cr": 580, "cost_sp": 170, "cat": "gear", "resist": "",
		"desc": "머리가 물에 잠겼을 때 산소를 아끼고 더 빨리 헤엄친다.",
		"levels": [0.9, 0.8, 0.7, 0.6, 0.5], "none": 1.0,
		"sub": {"swim": {"levels": [1.05, 1.1, 1.15, 1.2, 1.25], "none": 1.0}},
		"show": [["", "dec", "물속 산소 소모 −%s%%"], ["swim", "inc", "헤엄 +%s%%"]],
		"wear": [1.0, 20.0], "wear_text": "물속 20초마다 1%"},
	{"id": "scan_lens", "name": "광역 스캔 렌즈", "cost_cr": 560, "cost_sp": 200, "cat": "gear", "resist": "",
		"desc": "스캐너가 더 먼 생물까지 닿는다(기본 30 m).",
		"levels": [33.0, 36.0, 39.0, 42.0, 45.0], "none": 30.0, "show": [["", "num", "스캔 거리 %s m"]],
		"wear": [1.0, 1.0], "wear_text": "스캔을 끝낼 때마다 1%"},
	{"id": "capture_coil", "name": "포획 사거리 코일", "cost_cr": 600, "cost_sp": 180, "cat": "gear", "resist": "",
		"desc": "포획기가 더 먼 생물까지 닿는다(기본 16 m).",
		"levels": [18.0, 20.0, 22.0, 24.0, 26.0], "none": 16.0, "show": [["", "num", "포획 거리 %s m"]],
		"wear": [2.0, 1.0], "wear_text": "포획할 때마다 2%"},
	{"id": "field_analyzer", "name": "현장 분석기", "cost_cr": 740, "cost_sp": 240, "cat": "pod", "resist": "",
		"desc": "표본 분석소의 장비를 보강해 분석 보상이 늘어난다.",
		"levels": [1.05, 1.1, 1.15, 1.2, 1.25], "none": 1.0, "show": [["", "inc", "분석 보상 +%s%%"]],
		"wear": [2.0, 1.0], "wear_text": "표본 하나를 분석할 때마다 2%(한 번에 최대 20%)"},
]

const CONSUMABLES := [
	{"id": "repair_kit", "name": "현장 수리 키트", "cost_cr": 220, "cost_sp": 0, "desc": "가장 많이 닳은 장비 하나의 내구도 +50% ÷ 레벨(Lv1 50%, Lv5 10%). 고장 난 장비도 다시 움직인다."},
	{"id": "o2_capsule", "name": "비상 산소 캡슐", "cost_cr": 120, "cost_sp": 0, "desc": "산소 +40."},
	{"id": "suit_patch", "name": "슈트 패치", "cost_cr": 140, "cost_sp": 0, "desc": "슈트 +30."},
]

static func by_id(id: String) -> Dictionary:
	for it in SHOP:
		if it["id"] == id:
			return it
	return {}

## v4.6 review: what a repair kit mends on an item of level `lv` — 50 % ÷ the level, so a kit is worth
## about its price at any level and the workshop's repair keeps its point.
static func kit_amount(lv: int) -> float:
	return 50.0 / float(clampi(lv, 1, LEVEL_MAX))

static func consumable(id: String) -> Dictionary:
	for c in CONSUMABLES:
		if c["id"] == id:
			return c
	return {}

static func is_consumable(id: String) -> bool:
	return not consumable(id).is_empty()

static func resist_item_for(channel: String) -> String:
	if channel == "":
		return ""
	for it in SHOP:
		if it["resist"] == channel:
			return it["id"]
	return ""

## The effect of a gear item at a level (0 = without it): a part ("" the main one, else a "sub" key).
static func value(id: String, lv: int, part: String = "") -> float:
	var it := by_id(id)
	if it.is_empty():
		return 0.0
	var tab: Dictionary = it if part == "" else it.get("sub", {}).get(part, {})
	if tab.is_empty():
		return 0.0
	if lv <= 0:
		return float(tab["none"])
	return float(tab["levels"][clampi(lv, 1, LEVEL_MAX) - 1])

## How fast a level wears: 1.0 at Lv1 down to WEAR_LV5 at Lv5.
static func wear_level_factor(lv: int) -> float:
	return lerpf(1.0, WEAR_LV5, float(clampi(lv, 1, LEVEL_MAX) - 1) / float(LEVEL_MAX - 1))

## The price of reaching a level (Lv1 = buying), before the role's discount.
static func level_cost(id: String, lv: int) -> Vector2i:
	var it := by_id(id)
	if it.is_empty() or lv < 1 or lv > LEVEL_MAX:
		return Vector2i.ZERO
	var m: float = 1.0 if lv == 1 else float(UPGRADE_MULT[lv - 2])
	return Vector2i(int(round(int(it["cost_cr"]) * m)), int(round(int(it["cost_sp"]) * m)))

## Money spent on a gear item up to a level (buying and every upgrade), before the discount.
static func spent(id: String, lv: int) -> Vector2i:
	var out := Vector2i.ZERO
	for l in range(1, clampi(lv, 0, LEVEL_MAX) + 1):
		out += level_cost(id, l)
	return out

## What the item does at a level, as the shop card shows it ("산소 소모 −40%"); "" for an unknown id.
static func effect_text(id: String, lv: int) -> String:
	var it := by_id(id)
	if it.is_empty():
		return ""
	var parts := []
	for s in it["show"]:
		var v := value(id, lv, s[0])
		var n := 0.0
		match s[1]:
			"dec": n = (1.0 - v) * 100.0
			"inc": n = (v - 1.0) * 100.0
			_: n = v
		parts.append(String(s[2]) % _num(n if s[1] in ["mul", "num"] else round(n)))
	return ", ".join(parts)

## A number as the card shows it: no ".0", at most two decimals.
static func _num(n: float) -> String:
	var r := snappedf(n, 0.01)
	if is_equal_approx(r, round(r)):
		return str(int(round(r)))
	return String.num(r, 2)

## Blender-rendered 256x256 icon (tools/blender/render_icons.py). Tools use "tool_<name>".
static func icon_path(id: String) -> String:
	return "res://assets/icons/%s.png" % id
