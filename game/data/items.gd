extends RefCounted
## Shop items (Victor's workshop). resist: damage channel the item reduces to 35%.
## Damage channels: heat, cold, radiation, acid, gas, electric, push.

const RESIST_FACTOR := 0.35

const SHOP := [
	{"id": "o2_tank_2", "name": "고압 산소통 Mk.II", "cost_cr": 300, "cost_sp": 0, "cat": "gear", "desc": "산소 소모 40% 감소. 산소가 희박한 행성의 필수품.", "resist": ""},
	{"id": "quantum_scan", "name": "양자 스캐너 칩", "cost_cr": 280, "cost_sp": 120, "cat": "gear", "desc": "스캔 속도 +60%, 스캔 거리 증가.", "resist": ""},
	{"id": "stasis_amp", "name": "강화 포획 코어", "cost_cr": 350, "cost_sp": 100, "cat": "gear", "desc": "포획 속도 +60%.", "resist": ""},
	{"id": "plasma_core", "name": "고출력 레이저", "cost_cr": 400, "cost_sp": 120, "cat": "gear", "desc": "레이저 위력 2배. 메탄 거품 점화에도 쓸 수 있다.", "resist": ""},
	{"id": "jet_boots", "name": "제트 부츠", "cost_cr": 450, "cost_sp": 140, "cat": "gear", "desc": "이동 +30%, 점프 강화, 물살에 덜 밀린다.", "resist": "push"},
	{"id": "heat_coat", "name": "내열 코팅", "cost_cr": 380, "cost_sp": 120, "cat": "resist", "desc": "용암·화산탄·열기 피해 65% 감소.", "resist": "heat"},
	{"id": "cold_heater", "name": "보온 히터", "cost_cr": 380, "cost_sp": 120, "cat": "resist", "desc": "액체 메탄·극저온 피해 65% 감소.", "resist": "cold"},
	{"id": "rad_shield", "name": "방사선 차폐막", "cost_cr": 420, "cost_sp": 160, "cat": "resist", "desc": "플레어·방사선 피해 65% 감소.", "resist": "radiation"},
	{"id": "acid_seal", "name": "내산성 실링", "cost_cr": 360, "cost_sp": 110, "cat": "resist", "desc": "황산 개울·산성비 피해 65% 감소.", "resist": "acid"},
	{"id": "gas_filter", "name": "다중 가스 필터", "cost_cr": 340, "cost_sp": 100, "cat": "resist", "desc": "유독가스·CO₂·포자 피해 65% 감소.", "resist": "gas"},
	{"id": "insulated_suit", "name": "절연 슈트 라이너", "cost_cr": 320, "cost_sp": 100, "cat": "resist", "desc": "방전·플라즈마 피해 65% 감소.", "resist": "electric"},
	{"id": "pod_shield", "name": "탐사정 차폐 확장", "cost_cr": 300, "cost_sp": 80, "cat": "pod", "desc": "탐사정 대피 반경 8 m → 16 m.", "resist": ""},
	{"id": "rocket_suit", "name": "로켓 슈트", "cost_cr": 520, "cost_sp": 180, "cat": "gear", "desc": "공중에서 점프를 누르고 있으면 분사. 추력은 어디서나 같아 중력이 센 행성에선 덜 뜬다.", "resist": ""},
	{"id": "warp_mk2", "name": "워프 드라이브 Mk.II", "cost_cr": 420, "cost_sp": 150, "cat": "pod", "desc": "행성 간 이동 시간 단축.", "resist": ""},
	{"id": "exp_radar", "name": "AI 레이더망", "cost_cr": 380, "cost_sp": 220, "cat": "pod", "desc": "레이더 범위 2배, 재해 예고가 더 일찍 온다.", "resist": ""},
]

static func by_id(id: String) -> Dictionary:
	for it in SHOP:
		if it["id"] == id:
			return it
	return {}

static func resist_item_for(channel: String) -> String:
	for it in SHOP:
		if it["resist"] == channel:
			return it["id"]
	return ""

## Blender-rendered 256x256 icon (tools/blender/render_icons.py). Tools use "tool_<name>".
static func icon_path(id: String) -> String:
	return "res://assets/icons/%s.png" % id
