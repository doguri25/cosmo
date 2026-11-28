extends RefCounted
## 이오 바스 (고고학자, 58) — 평생 연구한 설계자의 문자를 끝까지 해독한다.
## path: + 설계자의 문자로 별길에 답장을 보냄 / − 누구나 읽을 수 있는 설계자 문자 사전을 펴냄.

const VARS := {"trust_victor": 0, "trust_hana": 0, "bond_archivist": 0, "bond_lyra": 0, "path": 0}
const SPEAKERS := {}

const REACT := {
	"main_p_arrival": [["me", "이오 바스일세. 고고학자지. 신호도 결국 글자야. 누군가 읽어 주길 기다리는 글자."]],
	"main_p_depart": [["me", "자, 붓과 스캐너를 챙겼으니 출발해 볼까."]],
	"main_1_core": [["me", "네 개의 기호로 쓴 문장이라… 생명도 결국 글로 적혀 있었구먼."]],
	"main_1_gate": [["me", "허허… 문자가 스스로 말을 하다니. 평생 기다린 순간일세."]],
	"main_2_corvus": [["me", "가장 오래된 기록은 가장 깊은 곳에 있지. 지층도 유적도 마찬가지야."]],
	"main_2_gate": [["me", "부르는 소리라… 그렇다면 그 문장 끝에는 물음표가 있겠군."]],
	"main_3_lyra": [["me", "리라의 벽에는 마지막 문장이 새겨져 있을 걸세."]],
	"main_3_sanctum": [["me", "그래서 떠났구먼… 곁에서 지켜보는 대신, 믿고 기다려 주기로 한 거야."]],
}

const SCENES := [
	# ---------------------------------------------------------------- prologue
	{"id": "a_p1", "act": 0, "kind": "scene", "title": "오랜 친구", "after": ["main_p_arrival"], "when": {"at": "novaterra"},
		"lines": [
			["victor", "이오! 그 나이에 또 현장인가. 무릎은 괜찮나?"],
			["me", "허허, 빅터. 무릎은 삐걱대도 호기심은 아직 멀쩡하다네."],
			["me", "설계자의 문자를 끝까지 읽어 내는 것, 그게 내 평생 숙제야. 이번이 마지막 기회일지도 모르지."],
			["victor", "그럼 장비는 내가 최고로 챙겨 주지."],
		],
		"choices": [
			{"text": "고맙네, 친구.", "set": {"trust_victor": 1}, "reply": [["victor", "고마우면 돌아와서 이야기나 실컷 해 주게."]]},
			{"text": "장비보다 지도가 더 급하다네.", "reply": [["victor", "지도는 렌즈한테 물어보게. 나는 기계 담당이야."]]},
		]},
	{"id": "a_p2", "act": 0, "kind": "scene", "title": "모조품", "after": ["a_p1"], "when": {"at": "novaterra"},
		"lines": [
			["hana", "교수님, 이 '설계자 유물' 어때요? 반값에 드릴게요."],
			["me", "허허, 하나 양. 3D 인쇄한 모조품이구먼. 층층이 쌓인 결이 보이지 않나."],
			["hana", "들켰네요! 그래도 관광객들은 좋아해요."],
			["me", "모조품이라고 써 붙이게. 진짜 유물은 박물관에서 모두가 봐야 하고."],
		],
		"choices": [
			{"text": "대신 진짜 이야기를 팔게.", "set": {"trust_hana": 1}, "reply": [["hana", "이야기 장사라… 그거 남는 장사네요!"]]},
			{"text": "다음엔 속지 않을 걸세.", "reply": [["hana", "호호, 다음엔 더 잘 만들어 볼게요."]]},
		]},
	{"id": "a_pm", "act": 0, "kind": "mission", "title": "현장 준비", "after": ["a_p2"],
		"goal": {"items_n": 1}, "goal_text": "정비소에서 장비를 1개 갖추세요.",
		"done_lines": [["me", "준비 끝. 현장이 나를 부르는군."]],
		"reward": {"sp": 30}},
	# ---------------------------------------------------------------- act 1: Boreas
	{"id": "a_1a", "act": 1, "kind": "scene", "title": "되풀이되는 문양", "after": ["main_p_depart"], "when": {"site": "relic", "count": 1},
		"lines": [
			["me", "첫 문양일세. 나뭇가지처럼 갈라지는 모양이군."],
			["lens", "같은 문양이 봉인 코어의 기록에도 있습니다."],
			["me", "문자는 되풀이에서 시작하지. 같은 모양이 같은 자리에 되풀이되면 거기엔 뜻이 있어."],
		],
		"choices": [
			{"text": "문양마다 번호를 매기세.", "set": {"path": -1}, "reply": [["lens", "문양 목록 1번을 등록했습니다."]]},
			{"text": "이 문양으로 답장을 쓰고 싶군.", "set": {"path": 1}, "reply": [["lens", "답장이라니, 멋진 목표입니다."]]},
		]},
	{"id": "a_1m1", "act": 1, "kind": "mission", "title": "벽화 해독", "after": ["a_1a"],
		"goal": {"site": "mural", "count": 2}, "goal_text": "설계자 벽화 2개를 스캔해 해독하세요. 베르단트-III와 솔라리스-V에 벽화가 있습니다.",
		"done_lines": [
			["me", "씨앗을 뿌리는 그림, 별길 그림… 그림 기호와 소리 기호가 섞여 있어."],
			["lens", "지구의 이집트 상형문자도 그림 기호와 소리 기호를 함께 썼습니다."],
		],
		"reward": {"sp": 150}},
	{"id": "a_1b", "act": 1, "kind": "scene", "title": "얼음의 줄무늬", "after": ["a_1a"], "when": {"visited": "glacies"},
		"lines": [
			["me", "이 빙하 절벽 좀 보게. 얼음층이 책장처럼 쌓였어."],
			["lens", "아래층일수록 먼저 쌓여 더 오래되었습니다. 지층 누중의 법칙입니다."],
			["me", "유적도 마찬가지일세. 깊이 묻힌 기록일수록 오래된 이야기지."],
		]},
	{"id": "a_1m2", "act": 1, "kind": "mission", "title": "문양 목록", "after": ["a_1b"],
		"goal": {"site": "relic", "count": 5}, "goal_text": "설계자 유적 5곳을 스캔해 문양 목록을 늘리세요.",
		"done_lines": [
			["me", "문양 마흔두 개. 그중 여섯 개가 숫자일세. 여섯이 모이면 다음 자리로 넘어가는군."],
			["lens", "6진법일 가능성이 높습니다."],
		],
		"reward": {"cr": 100, "sp": 130}},
	{"id": "a_1c", "act": 1, "kind": "scene", "title": "말하는 로제타석", "after": ["main_1_gate"], "when": {},
		"lines": [
			["archivist", "너는 우리 문자를 읽으려 한다."],
			["me", "그렇다네. 자네는 그 문자로 만들어진 존재겠지."],
			["archivist", "나는 문자 그 자체다. 나를 읽으면 우리를 읽게 된다."],
			["me", "허허… 평생 찾던 로제타석이 말을 하는구먼."],
			["lens", "로제타석은 같은 내용을 세 가지 문자로 새긴 비석으로, 이집트 문자를 해독하는 열쇠가 되었습니다."],
		],
		"choices": [
			{"text": "자네를 사전으로 삼아도 되겠나?", "set": {"bond_archivist": 1, "path": -1}, "reply": [["archivist", "허락한다. 단, 틀린 곳은 고쳐 주겠다."]]},
			{"text": "자네에게도 내 말을 가르쳐 주지.", "set": {"bond_archivist": 1, "path": 1}, "reward": {"sp": 20}, "reply": [["archivist", "배움은 양쪽으로 흐른다. 좋다."]]},
		]},
	# ---------------------------------------------------------------- act 2: Corvus
	{"id": "a_2a", "act": 2, "kind": "scene", "title": "기억의 행성", "after": ["main_2_corvus"], "when": {"visited": "mnemosyne"},
		"lines": [
			["me", "므네모시네… 기억의 여신 이름이지. 이름값을 하는 행성이야."],
			["archivist", "이곳 벽화는 우리의 첫 시대를 기록한다."],
			["me", "벽화에 오벨리스크, 별 관측소까지. 오늘 밤은 잠을 못 자겠구먼."],
		],
		"choices": [
			{"text": "벽화부터 차근차근 보세.", "set": {"bond_archivist": 1}, "reply": [["archivist", "순서를 아는 자가 이야기를 안다."]]},
			{"text": "오벨리스크부터 풀어야겠군.", "reply": [["archivist", "숫자는 이야기의 뼈다. 좋은 선택이다."]]},
		]},
	{"id": "a_2m1", "act": 2, "kind": "mission", "title": "세 개의 오벨리스크", "after": ["a_2a"],
		"goal": {"site": "obelisk", "count": 3, "on": "mnemosyne"}, "goal_text": "므네모시네-II의 6진법 오벨리스크 3개를 모두 해독하세요.",
		"done_lines": [
			["me", "6진법으로 적은 날짜야. 이대로라면 설계자가 떠난 건 아주, 아주 오래전이군."],
			["archivist", "너희 행성에 첫 도시가 서기도 훨씬 전이다."],
		],
		"reward": {"sp": 180}},
	{"id": "a_2m2", "act": 2, "kind": "mission", "title": "네 개의 벽화", "after": ["a_2a"],
		"goal": {"site": "mural", "count": 4, "on": "mnemosyne"}, "goal_text": "므네모시네-II의 벽화 4개를 모두 해독하세요.",
		"done_lines": [
			["me", "마지막 벽화… 설계자들이 거대한 생물 곁을 떠나는 그림이야."],
			["archivist", "떠남은 끝이 아니었다. 그 뜻은 리라에 적혀 있다."],
		],
		"reward": {"cr": 100, "sp": 170}},
	{"id": "a_2b", "act": 2, "kind": "scene", "title": "해가 뜨는 자리", "after": ["a_2a"], "when": {"site": "observatory", "count": 1},
		"lines": [
			["me", "돌기둥 틈으로 해가 뜨는 자리가 계절마다 달라지는군."],
			["lens", "행성의 자전축이 기울어져 있어서 해가 뜨는 방향이 계절마다 바뀝니다."],
			["me", "설계자는 하늘을 달력으로 썼어. 시간을 재는 이들은 반드시 기록을 남기지."],
		]},
	{"id": "a_2c", "act": 2, "kind": "scene", "title": "졸던 제자", "after": ["main_2_gate"], "when": {},
		"lines": [
			["lyra_analyst", "교수님! 저 리안이에요. 리라 신호에서 6진법 구조가 보여요!"],
			["me", "허허, 리안. 자네가 수업 시간마다 졸던 그 6진법 말인가?"],
			["lyra_analyst", "그 얘긴 그만하세요… 아무튼 신호 끝부분이 문장 같아요. 교수님 도움이 필요해요."],
		],
		"choices": [
			{"text": "함께 읽세. 이제 자네가 낫겠군.", "set": {"bond_lyra": 1}, "reply": [["lyra_analyst", "다 교수님한테 배운 거예요."]]},
			{"text": "기초부터 다시. 6 곱하기 6은?", "set": {"bond_lyra": 1}, "reply": [["lyra_analyst", "36이요! …교수님은 여전하시네요."]]},
		]},
	# ---------------------------------------------------------------- act 3: Lyra
	{"id": "a_3a", "act": 3, "kind": "scene", "title": "뒤집힌 지층", "after": ["main_3_lyra"], "when": {"visited": "meteora"},
		"lines": [
			["me", "메테오라의 충돌구로군. 운석이 떨어진 자리마다 땅이 뒤집혔어."],
			["lens", "충돌구 가장자리에는 깊은 곳의 오래된 암석이 밀려 올라와 있습니다."],
			["me", "덕분에 깊이 묻힌 기록을 파지 않고도 읽을 수 있겠구먼."],
		],
		"choices": [
			{"text": "읽은 건 모두 사전에 올리겠네.", "set": {"path": -1}, "reply": [["lens", "사전 초안에 새 항목 열두 개를 추가했습니다."]]},
			{"text": "읽을수록 답장하고 싶어지는군.", "set": {"path": 1}, "reply": [["lens", "답장 초안 파일을 만들었습니다."]]},
		]},
	{"id": "a_3m1", "act": 3, "kind": "mission", "title": "리라의 문양", "after": ["a_3a"],
		"goal": {"site": "relic", "count": 4, "sector": "lyra"}, "goal_text": "리라 성계의 설계자 유적 4곳을 스캔하세요.",
		"done_lines": [["me", "리라의 문양은 문장 끝마다 같은 기호가 붙어 있어. 물음표 같구먼."]],
		"reward": {"sp": 200}},
	{"id": "a_3m2", "act": 3, "kind": "mission", "title": "성소의 문턱", "after": ["a_3a"],
		"goal": {"region": "nyx:sanctum"}, "goal_text": "닉스-0의 '리라 성소 입구' 지역에 도착하세요.",
		"done_lines": [["me", "문턱에 새긴 글귀… '건너온 이에게'. 우리를 위해 남긴 글이야."]],
		"reward": {"cr": 150, "sp": 180}},
	{"id": "a_3b", "act": 3, "kind": "scene", "title": "마지막 문장은 질문", "after": ["a_3a"], "when": {"visited": "nyx"},
		"lines": [
			["archivist", "마지막 문장은 성소 안에 있다. 그 문장은 질문이다."],
			["me", "질문이라… 설계자는 우리에게 무엇을 묻고 싶었을까."],
		],
		"choices": [
			{"text": "질문을 받았으면 대답해야지.", "set": {"path": 1}},
			{"text": "질문을 모두가 읽게 하겠네.", "set": {"path": -1}},
		]},
	{"id": "a_3c", "act": 3, "kind": "scene", "title": "무릎 보호대", "after": ["main_2_gate"], "when": {"at": "novaterra"}, "optional": true,
		"lines": [
			["victor", "이오, 리라로 간다며. 이거 받게. 충격을 흡수하는 젤을 넣은 무릎 보호대야."],
			["me", "허허, 자네가 직접 만든 건가? 고맙네."],
			["victor", "다녀와서 뭐라고 적혀 있었는지 나한테 제일 먼저 말해 주게."],
			["victor", "자네가 해독하면, 나도 그 글자 하나쯤은 배워 볼 생각일세.", {"var": "trust_victor", "ge": 1}],
		],
		"choices": [
			{"text": "약속하지. 자네가 첫 독자일세.", "set": {"trust_victor": 1}, "reply": [["victor", "기다리지. 쉬운 말로 부탁하네."]]},
			{"text": "자네 이름도 머리말에 넣겠네.", "set": {"trust_victor": 1}, "reply": [["victor", "허, 그건 좀 쑥스럽군."]]},
		]},
]

const ENDING := {"id": "a_end", "act": 4, "kind": "ending", "title": "설계자가 떠난 이유", "after": ["main_3_sanctum", "@act3"], "when": {},
	"lines": [
		["voice", "건너온 이여, 마지막으로 묻는다. 너희는 스스로 자랐는가?"],
		["me", "자랐다네. 넘어지고, 고치고, 서로 도우면서."],
		["archivist", "그 대답을 기록한다."],
	],
	"var": "path",
	"branches": [
		{"id": "reply", "min": 0, "title": "별길로 보낸 답장",
			"stills": ["res://assets/story/archaeologist_1.png", "res://assets/story/archaeologist_2.png"],
			"text": [
				"이오 바스는 설계자의 문자로 답장을 썼다. '우리는 스스로 자랐습니다. 이제 다리를 건너 당신들을 만나러 갑니다.'",
				"리안이 엮은 안테나로 답장은 별길을 따라 퍼져 나갔다. 아키비스트는 그 문장을 성소의 마지막 줄 아래에 새겼다.",
				"아직 대답은 오지 않았다. 하지만 이오는 서두르지 않는다. 좋은 편지는 오래 걸려 도착하는 법이니까.",
			]},
		{"id": "dictionary", "title": "모두의 사전",
			"stills": ["res://assets/story/archaeologist_1.png", "res://assets/story/archaeologist_2.png"],
			"text": [
				"이오 바스는 아키비스트와 함께 설계자 문자 사전을 완성했다. 문양 하나하나에 쉬운 설명과 그림을 붙였다.",
				"사전은 노바 테라와 리라의 모든 학교에 보내졌다. 아이들은 6진법으로 생일을 적으며 놀았다.",
				"평생의 숙제를 끝낸 날, 이오는 사전 첫 장에 적었다. '이 책은 끝이 아니라 질문의 시작이다. 다음 문장은 여러분이 읽어 주기를.'",
			]},
	]}
