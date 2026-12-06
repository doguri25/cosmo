extends RefCounted
## Six player roles (spec §2). Multipliers apply to the player's actions. wear_mult (v4.6): how fast
## the gear wears (the mechanic keeps it longer).

const ORDER := ["researcher", "commercial", "explorer", "engineer", "mercenary", "archaeologist"]

const ALL := {
	"researcher": {"id": "researcher", "title": "생물학자", "motive": "설계자가 심은 생명이 어떻게 진화했는지 밝힌다.", "bonus": "스캔 속도 +35% · 과학점수 +50%",
		"scan_mult": 1.35, "capture_mult": 1.0, "o2_mult": 1.0, "speed_mult": 1.0, "credit_mult": 1.0, "sp_mult": 1.5, "dmg_mult": 1.0, "discount": 1.0, "suit_mult": 1.0, "core_mult": 1.0, "detect_mult": 1.0, "wear_mult": 1.0},
	"commercial": {"id": "commercial", "title": "상인", "motive": "희귀 표본을 노바 테라에 팔아 큰돈을 번다.", "bonus": "포획 속도 +30% · 크레딧 ×2",
		"scan_mult": 1.0, "capture_mult": 1.3, "o2_mult": 1.0, "speed_mult": 1.0, "credit_mult": 2.0, "sp_mult": 1.0, "dmg_mult": 1.0, "discount": 1.0, "suit_mult": 1.0, "core_mult": 1.0, "detect_mult": 1.0, "wear_mult": 1.0},
	"explorer": {"id": "explorer", "title": "개척자", "motive": "아무도 가 보지 않은 땅을 가장 먼저 밟는다.", "bonus": "산소 소모 −35% · 이동 속도 +18%",
		"scan_mult": 1.0, "capture_mult": 1.0, "o2_mult": 0.65, "speed_mult": 1.18, "credit_mult": 1.15, "sp_mult": 1.15, "dmg_mult": 1.0, "discount": 1.0, "suit_mult": 1.0, "core_mult": 1.0, "detect_mult": 1.0, "wear_mult": 1.0},
	"engineer": {"id": "engineer", "title": "정비사", "motive": "장비를 고쳐 가며 가장 험한 행성까지 버틴다.", "bonus": "장비·수리 40% 할인 · 장비 마모 −25% · 슈트 피해 −25%",
		"scan_mult": 1.1, "capture_mult": 1.1, "o2_mult": 0.9, "speed_mult": 1.0, "credit_mult": 1.1, "sp_mult": 1.1, "dmg_mult": 1.0, "discount": 0.6, "suit_mult": 0.75, "core_mult": 1.0, "detect_mult": 1.0, "wear_mult": 0.75},
	"mercenary": {"id": "mercenary", "title": "경호원", "motive": "위험한 포식자로부터 탐사대를 지킨다.", "bonus": "레이저 위력 +65%",
		"scan_mult": 1.0, "capture_mult": 1.0, "o2_mult": 0.9, "speed_mult": 1.08, "credit_mult": 1.2, "sp_mult": 1.0, "dmg_mult": 1.65, "discount": 1.0, "suit_mult": 0.9, "core_mult": 1.0, "detect_mult": 1.0, "wear_mult": 1.0},
	"archaeologist": {"id": "archaeologist", "title": "고고학자", "motive": "설계자의 유적과 코어에 숨은 비밀을 푼다.", "bonus": "코어·유물 보상 +45% · 위험 감지 거리 +50%",
		"scan_mult": 1.2, "capture_mult": 1.0, "o2_mult": 0.9, "speed_mult": 1.05, "credit_mult": 1.0, "sp_mult": 1.0, "dmg_mult": 1.0, "discount": 1.0, "suit_mult": 1.0, "core_mult": 1.45, "detect_mult": 1.5, "wear_mult": 1.0},
}

static func get_role(id: String) -> Dictionary:
	return ALL.get(id, ALL["researcher"])
