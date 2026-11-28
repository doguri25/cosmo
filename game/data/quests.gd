extends RefCounted
## Story lines. Chapters themselves are generated from the sector data by Progression.chapters():
## ready -> "<sector> core k/N" for every core world -> the sector's gate -> the next sector's signal.

const READY := {"id": "ch1_ready", "title": "출항 준비", "speaker": "빅터 정비장",
	"transmission": "맨몸으로 나가면 하루도 못 버텨. 정비소에서 장비를 하나라도 갖추고 출항하게.",
	"desc": "노바 테라 정비소에서 장비 1개를 구입하세요.", "reward_cr": 320, "reward_sp": 190}

## Radio lines for the k-th core of the first sector (spec §2: pool in order, then CORE_GENERIC;
## later sectors use CORE_GENERIC because the pool talks about Boreas worlds).
const CORE_LINES := [
	{"speaker": "엘레나 국장", "line": "신호가 가리킨 행성 중 아무 곳이나 좋아. 동굴 깊은 곳의 봉인 코어를 가져와 줘. 처음이라면 아에테르-IX를 권하지."},
	{"speaker": "엘레나 국장", "line": "코어에서 설계자의 기록이 흘러나오고 있어. 생물들의 DNA 속에도 같은 패턴이 있다더군. 다음 코어를 부탁해."},
	{"speaker": "렌즈(LENS)", "line": "분석 결과: 이 성계의 행성들은 설계자가 만든 거대한 생명 보관소입니다. 남은 행성일수록 환경이 거칩니다. 장비를 점검하세요."},
	{"speaker": "엘레나 국장", "line": "코어가 서로 반응하기 시작했어. 성계의 코어가 모두 모이면 관문 좌표가 완성돼."},
	{"speaker": "렌즈(LENS)", "line": "코어 공명이 거의 완성되었습니다. 마지막 코어를 회수하면 관문 항로가 열립니다."},
]
const CORE_GENERIC := {"speaker": "엘레나 국장", "line": "좋아, 다음 봉인 코어다. 이 성계의 남은 행성 중 준비된 곳부터 가 보자고."}
const GATE_LINE := {"speaker": "설계자의 목소리", "line": "…생명을 기록하고 지켜 낸 이여. 우리의 성소로 오라. 별길의 다음 구간이 너를 기다린다."}
const SIGNAL_LINE := {"speaker": "렌즈(LENS)", "line": "새로운 신호를 수신 중입니다. 해독이 끝나면 다음 성계로 가는 항로가 열립니다."}

const STARWAY := "성소의 코어가 빛나자, 설계자의 별길 지도가 펼쳐졌다. 열린 별길 너머, 은하 저편에서 새로운 신호가 깨어나고 있다. 아르카디아호의 탐사는 계속된다."
## The last gate of the Starway (Nyx-0, spec v4 §6): the three signals meet in the final sanctum.
const FINALE := "닉스-0 성소의 코어가 깨어나자, 보레아스와 코르비스와 리라의 세 신호가 하나의 노래로 겹쳤다. 설계자가 생명을 맡겨 둔 별길이 처음부터 끝까지 이어졌다. 그들이 남긴 마지막 기록은 이제 아르카디아호의 것이다 — 별길을 지킬 다음 기록자는 바로 당신이다."
## Gate screen when the next sector of the Starway is already open (%s: cleared sector, next sector).
const GATE_OPENED := "성소의 코어가 빛나자, 설계자의 별길 지도가 한 구간 더 펼쳐졌다. %s는 별길의 한 구간일 뿐 — 다음 구간 %s로 가는 항로가 열렸다."

## Save files before v3 used fixed chapter ids.
const LEGACY_IDS := {"ch2_core1": "boreas_core_1", "ch3_core2": "boreas_core_2", "ch4_core3": "boreas_core_3",
	"ch5_core4": "boreas_core_4", "ch6_core5": "boreas_core_5", "ch7_architect": "boreas_gate"}

const ORDINALS := ["첫 번째", "두 번째", "세 번째", "네 번째", "다섯 번째", "여섯 번째", "일곱 번째", "여덟 번째", "아홉 번째", "열 번째"]
