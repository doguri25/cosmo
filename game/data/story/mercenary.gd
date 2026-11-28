extends RefCounted
## 카야 렌 (경호원, 32) — 3년 전 호송 임무에서 동료 주노를 지키지 못했다는 마음의 빚을 갚으려 한다.
## path: + 사람과 거대 생물 모두를 지키는 생명의 수호대 / − 별길을 오가는 사람을 지키는 호송대.

const VARS := {"trust_victor": 0, "trust_hana": 0, "bond_archivist": 0, "bond_lyra": 0, "path": 0}
const SPEAKERS := {
	"juno": {"name": "주노", "title": "전직 경호원 · 외곽 개척지 선생님", "mono": "주노", "color": "#22d3ee", "portrait": false},
}

const REACT := {
	"main_p_arrival": [["me", "카야 렌. 경호 담당이다. 탐사대 전원이 무사히 돌아오는 것, 그게 내 임무다."]],
	"main_p_depart": [["me", "출동 준비 완료. 뒤는 내가 맡는다."]],
	"main_1_core": [["me", "기록이든 생명이든, 지킬 것이 늘었군."]],
	"main_1_gate": [["me", "…무기를 든 기색은 없다. 경계는 유지한다."]],
	"main_2_corvus": [["me", "환경이 거칠다. 대원 간격을 좁혀서 이동한다."]],
	"main_2_gate": [["me", "부르는 소리라면 응답하는 쪽이 위험을 감수해야 한다. 내가 앞장선다."]],
	"main_3_lyra": [["me", "싸울 상대가 아니라면, 피할 길을 찾는다. 그것도 경호다."]],
	"main_3_sanctum": [["me", "울타리가 아니라 다리… 지키는 일도 막는 게 아니라 잇는 일이었군."]],
}

const SCENES := [
	# ---------------------------------------------------------------- prologue
	{"id": "k_p1", "act": 0, "kind": "scene", "title": "출력 제한", "after": ["main_p_arrival"], "when": {"at": "novaterra"},
		"lines": [
			["victor", "카야, 레이저 출력을 또 올려 달라고? 이 이상은 위험하네."],
			["me", "위험한 건 포식자입니다. 장비는 충분할수록 좋습니다."],
			["victor", "레이저로 다 해결되진 않아. 주노 일, 아직도 마음에 두고 있나?"],
			["me", "…그 이야기는 하지 않겠습니다."],
		],
		"choices": [
			{"text": "출력은 그대로 두십시오.", "set": {"trust_victor": 1, "path": 1}, "reply": [["victor", "그래. 판단은 장비가 아니라 사람이 하는 거지."]]},
			{"text": "올려 주십시오. 다시는 늦지 않게.", "set": {"path": -1}, "reply": [["victor", "…생각해 보지. 무리하지 말게."]]},
		]},
	{"id": "k_p2", "act": 0, "kind": "scene", "title": "3년 만의 인사", "after": ["k_p1"], "when": {"at": "novaterra"},
		"lines": [
			["hana", "카야. 3년 만이네요."],
			["me", "하나. 그때 너희 호송대를 끝까지 지키지 못했다. 미안하다."],
			["hana", "당신은 모두를 살렸어요. 주노가 다친 건 모래폭풍 때문이었고요."],
			["me", "…그렇게 말해 주니 고맙다. 하지만 나는 그 자리에 없었다."],
		],
		"choices": [
			{"text": "이번엔 끝까지 곁에 있겠다.", "set": {"trust_hana": 1}, "reply": [["hana", "그 말, 이번엔 당신 자신에게도 해 줘요."]]},
			{"text": "말로는 바뀌지 않는다.", "reply": [["hana", "그럼 행동으로 보여 줘요. 다치지 말고요."]]},
		]},
	{"id": "k_pm", "act": 0, "kind": "mission", "title": "출동 준비", "after": ["k_p2"],
		"goal": {"items_n": 1}, "goal_text": "정비소에서 장비를 1개 갖추세요. 방어 장비를 추천한다.",
		"done_lines": [["me", "장비 점검 완료. 출동한다."]],
		"reward": {"sp": 30}},
	# ---------------------------------------------------------------- act 1: Boreas
	{"id": "k_1a", "act": 1, "kind": "scene", "title": "경고를 읽는 법", "after": ["main_p_depart"], "when": {"scanned_n": 1, "aggressive": true},
		"lines": [
			["me", "포식자 확인. 바로 덤비지 않는군. 먼저 몸을 크게 부풀린다."],
			["lens", "많은 동물은 싸우기 전에 몸을 크게 보이거나 소리를 내 경고합니다. 경고를 읽으면 싸움을 피할 수 있습니다."],
			["me", "싸우지 않고 지키는 것도 기술이다. 주노가 늘 하던 말이지."],
		],
		"choices": [
			{"text": "거리를 두고 돌아간다.", "set": {"path": 1}, "reply": [["lens", "좋은 판단입니다. 포식자가 경계를 풀었습니다."]]},
			{"text": "위협이 되면 제압한다.", "set": {"path": -1}, "reply": [["lens", "레이저는 마지막 수단으로 남겨 두세요."]]},
		]},
	{"id": "k_1m1", "act": 1, "kind": "mission", "title": "포식자 행동 기록", "after": ["k_1a"],
		"goal": {"scanned_n": 3, "aggressive": true}, "goal_text": "공격적인 생물 3종을 스캔해 행동을 기록하세요. 제압하지 않아도 됩니다.",
		"done_lines": [
			["me", "세 종 모두 영역 안에 들어왔을 때만 공격했다. 영역 밖으로 돌아가면 안전하다."],
			["me", "이 기록을 개척지 경비대에 보낸다."],
		],
		"reward": {"cr": 100, "sp": 120}},
	{"id": "k_1b", "act": 1, "kind": "scene", "title": "대피를 아는 것", "after": ["k_1a"], "when": {"hazards_n": 2, "survived": true},
		"lines": [
			["me", "재해 두 번. 슈트 손상 경미. 대피 경로를 미리 알아 둔 덕분이다."],
			["lens", "재해마다 안전한 곳이 다릅니다. 화산탄은 큰 바위 뒤, 플레어는 바위 그늘과 탐사정이 안전합니다."],
			["me", "재해는 적이 아니다. 피할 곳을 아는 것, 그게 경호의 절반이다."],
		],
		"choices": [
			{"text": "대피 지도를 모두에게 나눈다.", "set": {"path": 1}, "reply": [["lens", "탐사대 전원에게 대피 지도를 보냈습니다."]]},
			{"text": "대원들을 직접 훈련시킨다.", "set": {"path": -1}, "reply": [["lens", "훈련 일정을 잡았습니다."]]},
		]},
	{"id": "k_1m2", "act": 1, "kind": "mission", "title": "외곽 개척지 호송로", "after": ["k_1b"],
		"goal": {"region": "novaterra:outskirts"}, "goal_text": "노바 테라의 외곽 개척지 지역으로 가서 이주민 호송로를 점검하세요.",
		"done_lines": [
			["juno", "카야? 정말 너구나. 여기서 아이들한테 별 보는 법을 가르치고 있어."],
			["me", "주노… 다리는 괜찮나."],
			["juno", "빅터 아저씨가 만든 의족, 꽤 쓸 만해. 이제 그만 미안해해."],
		],
		"reward": {"sp": 120}},
	{"id": "k_1c", "act": 1, "kind": "scene", "title": "무기를 들지 않은 수호자", "after": ["main_1_gate"], "when": {},
		"lines": [
			["archivist", "경호하는 자여. 우리에게도 수호자가 있었다. 그들은 무기를 들지 않았다."],
			["me", "무기 없이 무엇으로 지켰습니까?"],
			["archivist", "길을 알고, 때를 알고, 먼저 물러설 줄 알았다."],
			["me", "…먼저 물러서는 것. 나에게 가장 어려운 일이군."],
		],
		"choices": [
			{"text": "배우겠습니다.", "set": {"bond_archivist": 1, "path": 1}, "reward": {"sp": 20}, "reply": [["archivist", "배우려는 수호자는 강하다."]]},
			{"text": "물러설 수 없는 때도 있습니다.", "set": {"path": -1}, "reply": [["archivist", "그때를 아는 것도 지혜다."]]},
		]},
	# ---------------------------------------------------------------- act 2: Corvus
	{"id": "k_2a", "act": 2, "kind": "scene", "title": "들리지 않는 소리", "after": ["main_2_corvus"], "when": {"hazard": "infrasound"},
		"lines": [
			["me", "가슴이 울린다. 소리는 들리지 않는데 이유 없이 불안하다."],
			["lens", "초저주파입니다. 사람이 들을 수 있는 가장 낮은 소리(약 20Hz)보다 낮아 귀로는 못 듣지만, 몸은 떨림을 느낍니다."],
			["me", "원인을 알면 두렵지 않다. 대원들에게 알려 둔다."],
		]},
	{"id": "k_2m1", "act": 2, "kind": "mission", "title": "거신 경계", "after": ["k_2a"],
		"goal": {"scanned": "leviathan"}, "goal_text": "아비시아의 심연의 거신을 스캔해 안전 거리를 기록하세요.",
		"done_lines": [
			["me", "거신은 공격하지 않는다. 쫓아오지도 않는다. 걸음 근처의 흔들리는 땅만 조심하면 된다."],
			["lens", "안전 거리 기록을 탐사대 전원에게 공유했습니다."],
		],
		"reward": {"cr": 100, "sp": 150}},
	{"id": "k_2m2", "act": 2, "kind": "mission", "title": "물이 빠지면", "after": ["k_2a"],
		"goal": {"any": [{"disaster": "tsunami", "survived": true}, {"hazard": "moon_tide", "survived": true}]},
		"goal_text": "거대한 조석이나 해일을 겪고 살아남으세요. 대피 훈련입니다.",
		"done_lines": [
			["lens", "쓰나미가 오기 전에는 바닷물이 갑자기 빠지기도 합니다. 그때는 바닷가로 가지 말고 곧바로 높은 곳으로 대피해야 합니다."],
			["me", "물이 빠지면 높은 곳으로. 개척지 아이들에게 꼭 가르치겠다."],
		],
		"reward": {"sp": 160}},
	{"id": "k_2b", "act": 2, "kind": "scene", "title": "내 뒤에서", "after": ["main_2_gate"], "when": {},
		"lines": [
			["lyra_analyst", "카야 씨, 국장님이 리라에 갈 때 저도 데려가래요. 현장에서 신호를 들어야 해서요."],
			["me", "현장은 위험하다. 내 뒤에서 떨어지지 마라."],
			["lyra_analyst", "네! 그런데… 무서우면 무섭다고 말해도 돼요?"],
			["me", "말해라. 무섭다고 말하는 대원이 가장 오래 살아남는다."],
		],
		"choices": [
			{"text": "내가 지킨다.", "set": {"bond_lyra": 1}, "reply": [["lyra_analyst", "든든해요."]]},
			{"text": "스스로 지키는 법도 가르쳐 주지.", "set": {"bond_lyra": 1, "path": 1}, "reply": [["lyra_analyst", "정말요? 열심히 배울게요!"]]},
		]},
	{"id": "k_2c", "act": 2, "kind": "scene", "title": "주노의 편지", "after": ["k_2m1"], "when": {"at": "novaterra"},
		"lines": [
			["hana", "카야, 주노가 편지를 맡겼어요."],
			["juno", "카야. 그날 너는 모두를 살렸어. 나는 내가 선택해서 앞에 섰던 거야. 이제 네 선택을 해."],
			["hana", "주노가 그러더라고요. 당신이 웃는 얼굴을 다시 보고 싶대요.", {"var": "trust_hana", "ge": 1}],
			["me", "…고맙다고 전해 줘, 하나."],
		],
		"choices": [
			{"text": "이제야 앞을 볼 수 있겠다.", "set": {"trust_hana": 1, "path": 1}, "reply": [["hana", "그 말, 주노가 제일 듣고 싶어 할 거예요."]]},
			{"text": "다시는 아무도 잃지 않겠다.", "set": {"path": -1}, "reply": [["hana", "그 다짐이 당신을 지켜 주길 바라요."]]},
		]},
	# ---------------------------------------------------------------- act 3: Lyra
	{"id": "k_3a", "act": 3, "kind": "scene", "title": "노래가 경보다", "after": ["main_3_lyra"], "when": {"visited": "thalassia"},
		"lines": [
			["me", "탈라시아. 숨 쉴 수 있는 공기다. 이주민이 올 곳이군."],
			["lyra_analyst", "바다 밑에 거대한 생물이 있대요. 심연의 합창자… 노래가 끝나면 해일 위험이 커진대요."],
			["me", "그럼 노래가 경보다. 경보를 읽으면 사람을 지킬 수 있다."],
		],
		"choices": [
			{"text": "합창자를 자극하지 않게 돌아간다.", "set": {"path": 1}, "reply": [["lyra_analyst", "항로를 바꿨어요. 바다가 조용해요."]]},
			{"text": "정착지를 높은 곳으로 옮긴다.", "set": {"path": -1}, "reply": [["lyra_analyst", "고지대 후보지 세 곳을 표시했어요."]]},
		]},
	{"id": "k_3m1", "act": 3, "kind": "mission", "title": "높은 곳으로", "after": ["k_3a"],
		"goal": {"disaster": "tsunami", "on": "thalassia", "survived": true}, "goal_text": "탈라시아-V의 해일을 겪고 살아남으세요. 해발이 높은 곳으로!",
		"done_lines": [
			["me", "해일 경보부터 대피까지 4분. 다음엔 3분 안에 끝낸다."],
			["lyra_analyst", "카야 씨 덕분에 대피로 지도가 완성됐어요!"],
		],
		"reward": {"sp": 200}},
	{"id": "k_3m2", "act": 3, "kind": "mission", "title": "보행자의 길목", "after": ["k_3a"],
		"goal": {"colossus": "horizon_strider"}, "goal_text": "지평선 보행자를 스캔해 걸음 경로를 기록하세요.",
		"done_lines": [["me", "보행자는 정해진 길로만 걷는다. 길목만 피하면 정착지는 안전하다."]],
		"reward": {"cr": 150, "sp": 200}},
	{"id": "k_3b", "act": 3, "kind": "scene", "title": "수호자의 자리", "after": ["k_3a"], "when": {"visited": "nyx"},
		"lines": [
			["archivist", "리라의 수호자들은 마지막까지 이 땅을 지켰다. 그리고 문을 열 자를 기다렸다."],
			["me", "그 자리를 이어받겠다. 무엇을 지킬지는… 이제 알 것 같다."],
		],
		"choices": [
			{"text": "사람과 이곳의 생명 모두를.", "set": {"path": 1}},
			{"text": "이 길을 오가는 사람들을.", "set": {"path": -1}},
		]},
	{"id": "k_3c", "act": 3, "kind": "scene", "title": "낮춘 출력", "after": ["main_2_gate"], "when": {"at": "novaterra"}, "optional": true,
		"lines": [
			["victor", "카야, 레이저 출력 다시 올려 줄까?"],
			["me", "아닙니다. 오히려 낮춰 주십시오. 제압이 아니라 경고용으로."],
			["victor", "…주노가 들으면 웃겠군. 좋은 웃음으로."],
		],
		"choices": [
			{"text": "웃게 해 주고 싶습니다.", "set": {"trust_victor": 1, "path": 1}, "reply": [["victor", "그럼 이번엔 자네도 같이 웃게."]]},
			{"text": "조금은 남겨 두십시오.", "set": {"trust_victor": 1}, "reply": [["victor", "알겠네. 균형이 중요하지."]]},
		]},
]

const ENDING := {"id": "k_end", "act": 4, "kind": "ending", "title": "리라 수호대", "after": ["main_3_sanctum", "@act3"], "when": {},
	"lines": [
		["archivist", "수호자여. 문은 열렸고, 이제 지킬 것은 길이다."],
		["me", "이번엔 늦지 않았다. 모두 여기 있다."],
	],
	"var": "path",
	"branches": [
		{"id": "life", "min": 0, "title": "생명의 수호대",
			"stills": ["res://assets/story/mercenary_1.png", "res://assets/story/mercenary_2.png"],
			"text": [
				"카야 렌은 리라 수호대를 세웠다. 첫 규칙은 '먼저 물러선다'였다. 수호대는 사람과 거대한 생물이 서로 다치지 않도록 길을 나누었다.",
				"합창자의 노래가 울리면 해안 마을에 경보가 퍼졌고, 보행자의 길목에는 표지가 세워졌다.",
				"노바 테라에서 주노는 아이들에게 새 수호대 이야기를 들려준다. '가장 강한 수호자는 싸우지 않고 지키는 사람이란다.'",
			]},
		{"id": "convoy", "title": "별길 호송대",
			"stills": ["res://assets/story/mercenary_1.png", "res://assets/story/mercenary_2.png"],
			"text": [
				"카야 렌은 별길을 오가는 이주민을 지키는 호송대를 이끌었다. 그녀가 맡은 호송대에서는 단 한 명도 길을 잃지 않았다.",
				"그녀는 대원들에게 대피로를 먼저 가르쳤고, 레이저는 늘 마지막에 꺼내게 했다.",
				"호송대가 리라의 새 정착지에 닿던 날, 카야는 처음으로 헬멧을 벗고 웃었다. 이번에는 끝까지 곁에 있었다.",
			]},
	]}
