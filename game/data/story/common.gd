extends RefCounted
## Story mode (spec v4 §9): the cast, the six protagonists, the shared main thread (the
## Architects' signals) and the shared-interface ids the story may name before that content
## lands (plan v4 "공유 인터페이스"). Each role adds its scenes in data/story/<role_id>.gd.
##
## A node: {id, act (0 prologue, 1 Boreas, 2 Corvus, 3 Lyra), kind ("scene" | "mission"),
## title, after: [node ids, or "@act<N>" = every required role scene of act N], when: condition
## (scenes: when it plays; missions: when it is offered), lines: [[speaker, text], ...],
## choices: [{text, set: {var: delta}, reply: [[speaker, text]], reward}], reward: {cr, sp, pay,
## item}, optional: true (never blocks the ending)}. Missions add goal (condition), goal_text,
## done_lines. Speakers: "me" (the protagonist), an NPCS id, or an id from the role's SPEAKERS.
## A line may carry a third element, a condition on story variables, e.g. {"var": "trust_hana",
## "ge": 1}, and is skipped when it does not hold. Text may use {me}, {final_planet} and
## {final_sanctum} (the last gate of the Starway, read from the sector data).
## In main scenes the line ["*", ""] marks where the role's REACT lines go.
## Conditions: see scripts/story/story_cond.gd.

const ACTS := ["프롤로그 · 노바 테라", "1막 · 보레아스", "2막 · 코르비스", "3막 · 리라", "결말"]
const ACT_KICKERS := ["PROLOGUE", "ACT 1", "ACT 2", "ACT 3", "ENDING"]

## Supporting cast. Portraits: res://assets/portraits/npc_<id>.png (made by the character task);
## "portrait": false = no picture planned, the dialogue draws the coloured circle.
const NPCS := {
	"victor": {"name": "빅터 정비장", "title": "노바 테라 정비소", "mono": "빅", "color": "#f59e0b"},
	"hana": {"name": "하나", "title": "여우족 상인", "mono": "하", "color": "#fb923c"},
	"archivist": {"name": "아키비스트", "title": "설계자 기록 구조체", "mono": "A", "color": "#a78bfa"},
	"lyra_analyst": {"name": "리안", "title": "리라 신호 분석관", "mono": "리", "color": "#38bdf8"},
	"elena": {"name": "엘레나 국장", "title": "노바 테라 탐사국", "mono": "엘", "color": "#34d399", "portrait": false},
	"lens": {"name": "렌즈(LENS)", "title": "탐사 보조 AI", "mono": "L", "color": "#38e0f8", "portrait": false},
	"voice": {"name": "설계자의 목소리", "title": "성소의 기록", "mono": "◆", "color": "#fde68a", "portrait": false},
}

## The six protagonists = the six roles (portrait res://assets/portraits/<role_id>.png).
const HEROES := {
	"researcher": {"name": "서윤하", "age": 29, "title": "생물학자", "mono": "윤하", "color": "#34d399",
		"motive": "설계자가 행성마다 심은 생명을 이어, 생명의 계통수를 완성하고 싶다.",
		"voice": "또박또박한 존댓말. 관찰한 것을 가설로 정리하고, 신기한 생물 앞에서는 말이 빨라진다."},
	"commercial": {"name": "바레크 오", "age": 41, "title": "상인", "mono": "바레크", "color": "#fbbf24",
		"motive": "빚 5,000 CR을 갚고 압류된 자기 배 '물수리호'를 되찾고 싶다.",
		"voice": "넉살 좋은 반말과 농담, 흥정하는 말투. 숫자와 장사 속담을 자주 쓰지만 속은 정직하다."},
	"explorer": {"name": "미르 안", "age": 17, "title": "개척자", "mono": "미르", "color": "#38bdf8",
		"motive": "10년 전 신호를 따라 떠났다가 연락이 끊긴 첫 탐사대, 부모님의 흔적을 찾는다.",
		"voice": "짧고 힘찬 말. 친구와 렌즈에게는 반말, 어른에게는 존댓말. 겁보다 호기심이 먼저다."},
	"engineer": {"name": "도하 킴", "age": 35, "title": "정비사", "mono": "도하", "color": "#f97316",
		"motive": "폐선 예정인 마흔 살 배 아르카디아호를 끝까지 살려 내고 싶다.",
		"voice": "건조하고 실용적인 존댓말. 무엇이든 원리와 부품으로 설명하고, 농담도 기계 비유다."},
	"mercenary": {"name": "카야 렌", "age": 32, "title": "경호원", "mono": "카야", "color": "#f43f5e",
		"motive": "3년 전 호송 임무에서 동료 주노를 지키지 못했다는 마음의 빚을 갚고 싶다.",
		"voice": "짧고 단호한 말투. 보고하듯 말하지만, 겁먹은 동료에게는 낮고 다정해진다."},
	"archaeologist": {"name": "이오 바스", "age": 58, "title": "고고학자", "mono": "이오", "color": "#a78bfa",
		"motive": "평생 연구한 설계자의 문자를 끝까지 해독하고 싶다.",
		"voice": "느긋한 하게체와 '허허' 웃음. 옛말과 학문 이야기를 즐기고, 젊은 사람을 자네라 부른다."},
}

## Ids other v4 tasks add (plan v4 shared interface). A story condition may name them before
## they exist: it stays dormant until the data has them, then the reachability check covers it.
const INTERFACE := {
	"planet": ["thalassia", "meteora", "nyx"],
	"sector": ["lyra"],
	"species": ["horizon_strider", "tide_chorister", "eye_cluster"],
	"colossus": ["horizon_strider", "tide_chorister", "eye_cluster"],
	"disaster": ["eruption", "quake", "tsunami", "meteor"],
	"region": ["novaterra:main", "novaterra:outskirts",
		"aether:main", "aether:tidal", "aether:highland", "verdant:main", "verdant:swamp", "verdant:canopy",
		"solaris:main", "solaris:dunes", "solaris:salt", "pyro:main", "pyro:caldera", "pyro:ashfield",
		"glacies:main", "glacies:icefall", "glacies:aurora", "architect:main", "architect:spire", "architect:rift",
		"mnemosyne:main", "mnemosyne:tideflat", "mnemosyne:mesa", "abyssia:main", "abyssia:ossuary", "abyssia:shore",
		"terminus:main", "terminus:dayside", "terminus:nightside", "lumen:main", "lumen:crystal", "lumen:pulsar",
		"thalassia:main", "thalassia:reef", "thalassia:abyss", "meteora:main", "meteora:ring", "meteora:vents",
		"nyx:main", "nyx:strider", "nyx:sanctum"],
}

## The shared main thread. Role files add reactions (REACT) at the "*" line.
const MAIN := [
	{"id": "main_p_arrival", "act": 0, "kind": "scene", "title": "별길의 신호", "after": [], "when": {"at": "novaterra"},
		"lines": [
			["elena", "아르카디아호 탐사대에 온 걸 환영해. 나는 노바 테라 탐사국의 엘레나 국장이야."],
			["elena", "2094년에 도착한 신호, '생명을 지켜 다오'. 그 신호가 가리킨 별과 별 사이의 길, '별길'을 이제 우리가 따라가."],
			["lens", "탐사 보조 AI 렌즈(LENS)입니다. 신호는 사라진 문명 '설계자'가 남긴 것으로 보입니다. 탐사 내내 함께하겠습니다."],
			["*", ""],
			["elena", "먼저 빅터 정비장을 찾아가. 장비 없이는 한 걸음도 못 나가니까."],
		],
		"choices": [
			{"text": "설계자에 대해 더 알려 주세요.", "reply": [["lens", "설계자는 행성마다 생명을 심고, 동굴 깊은 곳에 봉인 코어를 남겼습니다. 코어를 모으면 다음 관문이 열립니다."]]},
			{"text": "바로 출발하겠습니다.", "reply": [["elena", "좋아, 그 기세로 가자. 렌즈가 길을 알려 줄 거야."]]},
		]},
	{"id": "main_p_depart", "act": 0, "kind": "scene", "title": "첫 출항", "after": ["main_p_arrival", "@act0"], "when": {"chapter": "ch1_ready"},
		"lines": [
			["victor", "탐사정은 정비를 마쳤네. 갈 행성은 터미널의 워프에서 고르게. 마을에서는 어디서나 떠날 수 있네."],
			["victor", "처음이라면 아에테르-IX가 무난하지. 숨 쉴 수 있는 공기에 중력도 조금 약하거든."],
			["*", ""],
			["lens", "봉인 코어는 각 행성 동굴 깊은 곳에 있습니다. 생물을 스캔하면 도감과 과학 점수가 쌓입니다."],
		]},
	{"id": "main_1_core", "act": 1, "kind": "scene", "title": "코어 속의 기록", "after": ["main_p_depart"], "when": {"cores": 1},
		"lines": [
			["lens", "첫 봉인 코어를 해독했습니다. 네 종류의 기호가 긴 사슬로 이어져 있습니다. 생물의 DNA와 같은 구조입니다."],
			["elena", "설계자가 행성마다 생명을 심고 그 설계도를 코어에 남긴 거라면… 이 성계 전체가 거대한 보관소야."],
			["*", ""],
			["lens", "다른 코어들과 공명하고 있습니다. 성계의 코어를 모두 모으면 관문 좌표가 완성됩니다."],
		]},
	{"id": "main_1_gate", "act": 1, "kind": "scene", "title": "아키비스트의 깨어남", "after": ["main_1_core"], "when": {"gate": "boreas"},
		"lines": [
			["voice", "…생명을 기록하고 지켜 낸 이여. 첫 관문이 열렸다."],
			["archivist", "기록 관리자, 깨어남. 나는 아키비스트. 설계자가 남긴 보관소의 목록을 지키는 자다."],
			["archivist", "별길은 코르비스로 이어진다. 나는 너희 배의 터미널에 머물며 기록을 돕겠다."],
			["*", ""],
		],
		"choices": [
			{"text": "반가워요, 아키비스트.", "set": {"bond_archivist": 1}, "reply": [["archivist", "반가움. 우리 말로는 '다시 만남'과 같은 단어다."]]},
			{"text": "당신은 누가 만들었죠?", "reply": [["archivist", "설계자. 그들은 떠났고 나는 남았다. 기다리는 것도 기록의 일이다."]]},
		]},
	{"id": "main_2_corvus", "act": 2, "kind": "scene", "title": "옛 시대의 성계", "after": ["main_1_gate"], "when": {"visited_in": "corvus"},
		"lines": [
			["archivist", "코르비스. 우리의 옛 시대가 잠든 곳이다. 므네모시네에 가장 오래된 기록이 있다."],
			["lens", "이 성계에는 블랙홀 곁의 행성과, 한쪽 면만 해를 보는 행성이 있습니다. 환경이 극단적입니다."],
			["*", ""],
		]},
	{"id": "main_2_gate", "act": 2, "kind": "scene", "title": "세 번째 신호", "after": ["main_2_corvus"], "when": {"gate": "corvus"},
		"lines": [
			["lyra_analyst", "들려요? 저는 리안, 리라 신호 분석관이에요! 루멘 성소가 열리자 세 번째 신호가 들어왔어요."],
			["lyra_analyst", "그런데 이상해요. 이번 신호는 좌표가 아니라… 누군가를 부르는 소리 같아요."],
			["archivist", "리라. 우리가 마지막으로 머문 곳이다."],
			["*", ""],
		]},
	{"id": "main_3_lyra", "act": 3, "kind": "scene", "title": "리라 도착", "after": ["main_2_gate"], "when": {"visited_in": "lyra"},
		"lines": [
			["lyra_analyst", "리라 도착 확인! 신호가 나오는 곳을 찾았어요. {final_planet}, 그리고 그 땅 아래의 {final_sanctum}!"],
			["archivist", "이곳에는 거대한 것들이 깨어 있다. 그들은 적이 아니다. 너무 커서 다르게 보일 뿐이다."],
			["lens", "거대 생물 근처에서는 지진과 해일, 장비 잡음이 생길 수 있습니다. 멀리서 관찰하세요."],
			["*", ""],
		]},
	{"id": "main_3_sanctum", "act": 3, "kind": "scene", "title": "마지막 기록", "after": ["main_3_lyra"], "when": {"final_gate": true},
		"lines": [
			["lens", "{final_sanctum}의 봉인 코어 해독 완료. 설계자의 마지막 기록을 재생합니다."],
			["voice", "건너온 이여. 우리의 별은 오래전에 식어 갔다. 우리는 죽어 가는 세계들의 생명을 모아 새 세계에 심었다."],
			["voice", "'생명을 지켜 다오.' 너희가 받은 신호는 그 부탁이었다."],
			["voice", "그리고 물러났다. 정원사가 늘 곁에 있으면, 나무는 정원사의 모양으로 자라기 때문이다."],
			["voice", "별길은 다리다. 울타리가 아니다. 다리를 건너온 너희에게 이 기록을 맡긴다."],
			["archivist", "보관소의 문이 모두 열렸다. 이제 이 기록의 다음 줄은 너희가 쓴다."],
			["*", ""],
		]},
]

const CREDITS := [
	["EXO-LENS ARCADIA", "설계자의 별길"],
	["이야기", "여섯 주인공의 별길"],
	["기획 · 프로그래밍 · 아트 · 사운드", "EXO-LENS 제작팀"],
	["엔진", "Godot Engine"],
	["글꼴", "Pretendard · Russo One · Chakra Petch (SIL OFL)"],
	["고마운 분들", "밤하늘을 보며 질문하는 모든 학생과 선생님"],
	["그리고", "별길을 끝까지 걸어 준 탐사대원, 바로 당신"],
]
