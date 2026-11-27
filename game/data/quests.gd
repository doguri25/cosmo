extends RefCounted
## Seven chapters (spec §4.9). Completion rule lives in Progression:
## ch1 = own one item; chN (2..6) = core_count >= N-1; ch7 = architect core.

const CHAPTERS := [
	{"id": "ch1_ready", "num": 1, "title": "출항 준비", "speaker": "빅터 정비장",
		"transmission": "맨몸으로 나가면 하루도 못 버텨. 정비소에서 장비를 하나라도 갖추고 출항하게.",
		"desc": "노바 테라 정비소에서 장비 1개를 구입하세요.", "reward_cr": 320, "reward_sp": 190},
	{"id": "ch2_core1", "num": 2, "title": "첫 번째 코어", "speaker": "엘레나 국장",
		"transmission": "신호가 가리킨 다섯 행성 중 아무 곳이나 좋아. 동굴 깊은 곳의 봉인 코어를 가져와 줘. 처음이라면 아에테르-IX를 권하지.",
		"desc": "아무 행성의 동굴 던전에서 봉인 코어 1개를 회수하세요.", "reward_cr": 420, "reward_sp": 280},
	{"id": "ch3_core2", "num": 3, "title": "두 번째 코어", "speaker": "엘레나 국장",
		"transmission": "코어에서 설계자의 기록이 흘러나오고 있어. 생물들의 DNA 속에도 같은 패턴이 있다더군. 다음 코어를 부탁해.",
		"desc": "봉인 코어를 2개 모으세요.", "reward_cr": 520, "reward_sp": 340},
	{"id": "ch4_core3", "num": 4, "title": "세 번째 코어", "speaker": "렌즈(LENS)",
		"transmission": "분석 결과: 다섯 행성은 설계자가 만든 거대한 생명 보관소입니다. 남은 행성일수록 환경이 거칩니다. 장비를 점검하세요.",
		"desc": "봉인 코어를 3개 모으세요.", "reward_cr": 580, "reward_sp": 360},
	{"id": "ch5_core4", "num": 5, "title": "네 번째 코어", "speaker": "엘레나 국장",
		"transmission": "코어가 서로 반응하기 시작했어. 하나만 더 모으면 일곱 번째 행성의 좌표가 완성돼.",
		"desc": "봉인 코어를 4개 모으세요.", "reward_cr": 680, "reward_sp": 420},
	{"id": "ch6_core5", "num": 6, "title": "다섯 번째 코어", "speaker": "렌즈(LENS)",
		"transmission": "코어 5개 공명 확인. 설계자의 고향 '아키텍트-0' 항로가 열립니다. 탐사정에서 워프할 수 있습니다.",
		"desc": "봉인 코어를 5개 모으면 아키텍트-0이 열립니다.", "reward_cr": 920, "reward_sp": 680},
	{"id": "ch7_architect", "num": 7, "title": "설계자의 고향", "speaker": "설계자의 목소리",
		"transmission": "…생명을 기록하고 지켜 낸 이여. 우리의 성소로 오라. 마지막 열쇠가 너를 기다린다.",
		"desc": "아키텍트-0 중앙 성소에서 마지막 코어를 회수하세요.", "reward_cr": 1500, "reward_sp": 1000},
]

const ENDING := "설계자의 마지막 기록이 열렸다. — \"우리는 사라졌지만, 생명은 남았다. 이제 너희가 지켜 다오.\" 아르카디아호의 기록은 은하 곳곳으로 전송되었다."
