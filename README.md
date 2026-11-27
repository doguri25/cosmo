# EXO-LENS ARCADIA — 설계자의 별길

> 사라진 문명 '설계자'는 은하 곳곳에 생명과 봉인 코어를 숨겼다.
> 첫 신호가 가리킨 곳은 **보레아스 성계**의 다섯 행성 — 그러나 그것은 설계자의 **별길**의 첫 구간일 뿐이다.
> 생물을 조사하고, 위험한 강과 재해를 돌파해, 동굴 속 코어를 모아 별길을 한 구간씩 열어라.

Gemini로 만든 단일 HTML(Three.js) 게임 `legacy/exo_lens_arcadia_v7.html`을 **Godot 4.7 + WebGL 2**로 다시 만든 리마스터입니다.
3D 에셋은 **Blender(bpy) 스크립트**로 생성하고, 거점 도시 모델은 **3dassets.dev CC0** 모델을 사용합니다.

| 타이틀 (v2 UI) | 탐사 HUD |
|---|---|
| ![title](docs/screenshots/v2-title.jpg) | ![hud](docs/screenshots/v2-hud.jpg) |
| **상점 — Blender 아이콘 카드** | **임무 — 장(章) 배너** |
| ![shop](docs/screenshots/v2-shop.jpg) | ![mission](docs/screenshots/v2-mission.jpg) |
| **글라시에스-VII 오로라 하늘** | **솔라리스-V 렌즈 플레어** |
| ![aurora](docs/screenshots/v2-aurora.jpg) | ![flare](docs/screenshots/v2-lens-flare.jpg) |
| **아키텍트-0 고리 · 탐사정 빛기둥** | **동굴 코어 제단의 빛기둥** |
| ![ring](docs/screenshots/v2-architect-ring.jpg) | ![core](docs/screenshots/v2-cave-core-light.jpg) |
| **인트로 (Blender 스틸 애니메이션)** | **파이로-IV 용암 강과 설계자 다리** |
| ![intro](docs/screenshots/01-intro.jpg) | ![lava river](docs/screenshots/pyro-lava-river.jpg) |
| **용암동굴 던전** | **노바 테라 (3dassets CC0 모델)** |
| ![lava tube](docs/screenshots/pyro-lava-tube.jpg) | ![nova terra](docs/screenshots/planet-novaterra.jpg) |

(v2 스크린샷은 Xvfb의 Godot OpenGL 렌더러로, 나머지는 헤드리스 Chromium의 소프트웨어 WebGL로 찍었습니다.)

- 설계·기술 문서: [v1 리마스터](docs/superpowers/specs/2026-11-27-exolens-godot-remaster-design.md) · [v2 확장](docs/superpowers/specs/2026-11-27-exolens-v2-design.md)
- 구현 계획: [v1](docs/superpowers/plans/2026-11-27-exolens-godot-remaster.md) · [v2](docs/superpowers/plans/2026-11-27-exolens-v2.md)

## v2에서 달라진 것
| | 내용 |
|---|---|
| 세계관 | "다섯 행성"에서 끝나지 않는 **설계자의 별길**: 성계(`sectors.gd`) 단위로 코어를 모으면 관문이 열리고, 다음 성계의 신호가 이어진다. 장(章)·코어 수·HUD 숫자는 데이터에서 자동 계산 |
| 광원 | 하늘 셰이더(태양 원반·후광·별·성운·오로라·고리), 빛기둥(탐사정 유도등·동굴 입구·코어 제단·동굴 출구), 생물 림라이트, 발광 맥동, 화면 후처리(비네트·색수차·보정·피격 테두리), 렌즈 플레어, 레이저·스캐너 동적 광원. '낮음' 품질은 후처리·플레어·먼지를 끔 |
| 아이템 이미지 | 상점 장비 14종 + 장비 3종을 Blender(Cycles)로 모델링·렌더한 256×256 아이콘 — 상점 카드와 장비 바에 표시 |
| UI/UX | ui-ux-pro-max 스킬로 고른 각진 사이버 스타일(기울인 판·모서리 깎은 패널), 게이밍 팔레트(로즈 포인트), Russo One + Chakra Petch + Pretendard Black. 큰 글자(최소 16px)·큰 터치 대상(48px 이상)·대비 4.5:1 이상을 테스트로 보장, 순차 슬라이드 인 |
| 웹 로딩 | **Vite**로 만든 단일 HTML 셸: WebGL2 **GLSL** 성운 + **Canvas2D** 별 비행·원형 진행 링, 실패 시 오류 카드와 다시 시도 버튼 |
| 기타 | 남은 사소한 문제 11건(동굴 부활 문구, 고고학자·AI 레이더 효과, 저장 마이그레이션 v3, 시야 차단 등) |

## 무엇이 달라졌나

| | 원작 (v7) | 리마스터 |
|---|---|---|
| 엔진 | Three.js r128, HTML 한 파일 | Godot 4.7.2 (GDScript) → 웹(WebGL 2) 내보내기 |
| 세계관 | 고유명사 다수(셀레니안, 헬리오스, 제네시스 프로토콜…) | 한 줄 요약 + 등장인물 3명(렌즈 AI, 엘레나 국장, 빅터 정비장) |
| 인트로 | 2D 캔버스 텍스트 | Blender Cycles로 렌더한 스틸컷 6장 + 줌·패닝·패럴랙스 애니메이션 |
| 지형 | 760 m 한 장 | 행성당 1,536 m (약 4배), 오프라인 베이킹 높이맵 + 경계 산맥 |
| 위험 | 산소·선체 | **행성마다 위험한 강 + 과학 재해 2~4종 + 동굴 던전**, 처음 만나면 '과학 노트' |
| 에셋 | 코드로 만든 기본 도형 | Blender로 생성한 생물 10종 원형·소품 16종·동굴 키트 + CC0 모델 11종 |

## 행성

| 행성 | 위험한 강 | 재해 | 동굴 |
|---|---|---|---|
| 노바 테라 | – | – (거점: 상점·분석소·임무) | – |
| 아에테르-IX ★ | 조석 역류강 | 수정 압전 방전, 조석 해일 | 수정 해식동굴 (침수) |
| 베르단트-III ★★ | 흑수 늪강 (무산소) | 낙뢰·산불, 포자 안개 | 석회암 동굴 (CO₂, 포자) |
| 솔라리스-V ★★ | 와디 돌발홍수 | 항성 플레어, 유사, 모래폭풍 | 사암 신전 (싱크홀) |
| 파이로-IV ★★★ | 용암 강 | 유독가스 분기공, 황산 온천, 화산탄, 산성비 | 용암동굴 (고열) |
| 글라시에스-VII ★★★ | 액체 메탄 강 | 극저온 간헐천, 크레바스, 얇은 얼음, 자기폭풍, 미소운석 | 빙하 동굴 (고드름) |
| 아키텍트-0 ★★★★ | 플라즈마 강 | 중력 이상, 방사선 폭발, 미소운석 | 중앙 성소 (엔딩) |

## 세계관 확장하기 (행성·성계 추가)
이야기와 진행은 `game/data/sectors.gd`(성계)와 `game/data/planets.gd`의 `sector` 필드에서 자동으로 만들어집니다.
1. `planets.gd`의 `ALL`에 행성을 추가하고 `"sector": "boreas"`(또는 새 성계 id)를 지정한 뒤, `ORDER`(워프·타이틀 목록 순서)에도 넣습니다. 빠뜨리면 `test_planet_order_covers_all_planets`가 알려 줍니다.
2. `tools/terrain/make_layout.py`의 `PLANETS`에 배치(회전·시드·재해 구역)를 넣고, `python3 tools/terrain/make_layout.py`와 `python3 tools/terrain/bake_planets.py <id>`를 실행합니다.
3. 생물을 `species.gd`에, 재해를 `hazards.gd`에 추가합니다(선택).
4. 새 성계는 `sectors.gd`의 `ORDER`/`ALL`에 넣고 `status: "open"`, 관문 행성 `gate`를 지정합니다. `status: "signal"`은 "다음 신호" 예고로만 표시됩니다.

코어 개수, 장(章) 목록, 관문 해금 조건, HUD·터미널 숫자는 코드 수정 없이 따라옵니다(`game/tests/test_sectors.gd`). 무전 대사는 첫 성계에서 대사 풀(`quests.gd`의 `CORE_LINES`)을 순서대로 쓰고, 풀이 끝나거나 다음 성계로 넘어가면 일반 대사(`CORE_GENERIC`)를 씁니다.

## 조작

| 동작 | 키보드·마우스 | 모바일 |
|---|---|---|
| 이동 / 시점 | WASD / 마우스 (화면 클릭 시 잠금) | 왼쪽 조이스틱 / 오른쪽 드래그 |
| 장비 사용 (스캔·포획·레이저) | 좌클릭 누르기 | 사용 버튼 |
| 장비 전환 | 1 · 2 · 3 | 하단 장비 바 |
| 상호작용 (탐사정, 동굴, NPC) | E | 상호 버튼 |
| 점프 / 질주 | Space / Shift | 점프 버튼 |
| 지도 / 터미널 / 손전등 / 보급 | M / Tab / F / R | 우측 상단 버튼 |

## 실행하기

### 웹 빌드 (권장)
```bash
tools/build_web.sh
```
```bash
python3 tools/serve_web.py
```
브라우저에서 `http://localhost:8060` 을 엽니다. 디버그용 URL 파라미터: `?planet=pyro&skip_intro=1`, `&cave=1`, `&quality=low`.

`main` 브랜치에 푸시하면 GitHub Actions가 테스트 → 웹 빌드 → GitHub Pages 배포를 합니다
(저장소 Settings → Pages → Source를 **GitHub Actions**로 한 번 설정해야 합니다). 다른 브랜치는 빌드 결과를 Actions 아티팩트로 올립니다.

### Godot 에디터
Godot 4.7.2로 `game/project.godot`을 엽니다.

### 웹 로딩 셸 (Vite)
`web/`을 고친 뒤에만 다시 빌드합니다. 결과물 `game/web_shell.html`은 커밋되어 있어 Godot 내보내기·CI에는 Node가 필요 없습니다.
```bash
cd web && npm install && npm run build
```

## 개발 도구

| 명령 | 내용 |
|---|---|
| `tools/godot.sh --headless --path game -s res://tests/run_tests.gd` | Godot 로직 테스트 (엔진 오류도 실패로 처리) |
| `python3 -m pytest tools/terrain` | 지형 베이커 테스트 |
| `python3 tools/terrain/make_layout.py` | 행성 배치(강·동굴·재해 구역) → `game/data/world_layout.json` |
| `python3 tools/terrain/bake_planets.py` | 높이맵·바이옴맵·지도 이미지 베이킹 |
| `/root/tools/bpyenv/bin/python tools/blender/gen_props.py` 등 | Blender로 소품·생물·동굴 키트 생성 (`gen_creatures.py`, `gen_cave_kit.py`) |
| `/root/tools/bpyenv/bin/python tools/blender/render_intro.py` | 인트로 스틸컷 렌더 (Cycles) |
| `python3 tools/assets/fetch_3dassets.py` | 3dassets.dev CC0 모델 다운로드 + Blender로 Godot 호환 변환 |
| `python3 tools/audio/synth.py` | 효과음·환경음·인트로 음악 합성 |
| `/root/tools/bpyenv/bin/python tools/blender/render_icons.py` | 아이템·장비 아이콘 렌더 (Cycles, 256×256 투명 PNG) |
| `python tools/font/subset_font.py <pretendard_dir> game/assets/fonts` | 게임 글자에 맞춰 Pretendard SemiBold/Black 서브셋 (fontTools) |
| `python tools/font/subset_shell_font.py <pretendard_dir>` | 웹 로딩 셸용 Pretendard 서브셋 (woff2) |
| `node tools/smoke_test.mjs <dir>` | 웹 빌드 스모크 테스트 (Playwright, 스크린샷) |
| `xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/shot.gd -- <planet> out.png` | 행성 스크린샷 |
| `xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/ui_shot.gd -- <title\|hud\|terminal:shop\|death> out.png` | UI 스크린샷 (세로 화면은 `--resolution 720x1558`) |

Blender는 `pip install bpy`(5.3)로 설치한 파이썬 모듈을 헤드리스로 씁니다.

## 폴더 구조
```
game/            Godot 프로젝트
  autoload/      GameState(상태·저장), Events(신호), Story(장 진행), Audio
  data/          행성·생물·역할·장비·퀘스트·재해·과학 노트, world_layout.json
  scripts/       world/ river/ hazards/ cave/ creatures/ player/ ui/
  shaders/       지형·바다·강·하늘·빛기둥·림라이트·후처리 셰이더
  assets/        Blender 모델·아이콘, 베이킹 지형, 인트로 스틸, 효과음, 폰트, CC0 모델
  web_shell.html Vite로 빌드한 웹 로딩 셸 (Godot custom HTML shell)
  tests/         헤드리스 테스트
web/             웹 로딩 셸 소스 (Vite + WebGL2 GLSL + Canvas2D)
tools/           Blender·지형·오디오·에셋·폰트·빌드 스크립트
legacy/          원작 HTML (참고용)
docs/            설계·계획 문서
```

## 라이선스·출처
- 폰트: [Pretendard](https://github.com/orioncactus/pretendard) — SIL Open Font License 1.1 (`game/assets/fonts/Pretendard-LICENSE.txt`)
- 폰트: Russo One, Chakra Petch ([Fontsource](https://fontsource.org) 배포본) — SIL Open Font License 1.1 (`game/assets/fonts/OFL-RussoOne-ChakraPetch.txt`)
- 3D 모델: 3dassets.dev — CC0 1.0 (`game/assets/thirdparty/LICENSES.md`)
- 그 밖의 모델·아이콘·지형·인트로 이미지·사운드는 이 저장소의 스크립트로 생성했습니다. UI는 특정 게임의 에셋을 쓰지 않은 오리지널 디자인입니다.
