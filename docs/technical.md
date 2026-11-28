# EXO-LENS ARCADIA — 기술 문서

이 문서는 게임의 실제 구조를 설명한다(설계 문서는 `docs/superpowers/specs/`의 v1·v2·v3·v3.1). 코드는 Godot 4.7.2 GDScript, 렌더러는 **Compatibility(WebGL 2)**, 배포 대상은 웹 브라우저(데스크톱·휴대폰)다.

## 1. 한눈에 보기
```
boot.tscn ─ boot.gd (저장 불러오기 · URL 파라미터 · 휴대폰 UI 배율)
   ├─ intro.tscn (처음 실행) → title.tscn (역할·시작 행성·학습 수준)
   └─ world.tscn ─ planet_world.gd ──┬─ HeightField · TerrainChunks · 바다/강 · 하늘(SkyWeather)
                                      ├─ PropsScatter · CreatureSpawner · Player · ExplorerTools
                                      ├─ 월드 훅: RiverSystem · HazardDirector · NovaTerra(시장) · Ruins
                                      └─ UI: HUD · Terminal · WorldMap · HelpPanel · TouchControls
      cave.tscn ─ cave_world.gd (동굴 던전: CaveGenerator로 방·통로, 코어 제단)
오토로드: GameState(상태·저장) · Events(신호) · Story(장 진행·보상) · Audio
```
- 장면은 대부분 코드로 만든다(`.tscn`은 진입점만). UI도 코드로 구성한다(`ui_style.gd`의 토큰과 헬퍼).
- **데이터 주도**: 행성·성계·생물·재해·장비·역할·퀘스트·과학 노트·교육은 `game/data/*.gd`의 상수 테이블이다. 지형 배치는 `game/data/world_layout.json`(도구가 생성).

## 2. 오토로드
| 이름 | 파일 | 하는 일 |
|---|---|---|
| `GameState` | `autoload/game_state.gd` | 모든 진행 상태(자원, 도감, 코어, 장 보상, 장비, 노트, 퀴즈, 실험, 상식 카드), 저장·불러오기(`to_dict`/`from_dict`, 형식 버전 3, 옛 저장 이전), 피해·보급·사망. **실행 시드** `run_seed`(저장 안 함)와 `seed_for(key)` |
| `Events` | `autoload/events.gd` | 시스템 사이 신호: 토스트, 렌즈 대사, 재해 경보, 과학 노트, 터미널/지도/도움말 열기, 정보 카드, 퀴즈 알림 등 |
| `Story` | `autoload/story.gd` | `quest_changed`마다 `Progression.check()`로 완료된 장 보상을 주고 다음 장 무전을 띄움. 관문을 열면 관문 화면 |
| `Audio` | `autoload/audio.gd` | 소리 재생 전부(v3.2, §5.1): 버스·위치음·발소리·호흡·날씨·루프·워프 소리 일정 |

## 3. 데이터
| 파일 | 내용 | 확장 |
|---|---|---|
| `planets.gd` | 행성 11개: 중력, 대기, 날씨 4종(하늘 색·빛·안개·기온), 하늘 천체(`sky`), 강·동굴 이름, 위험, 도착 대사, `times`(시간 고정), `landing_note` | `ALL`에 추가하고 `ORDER`에 넣음 |
| `sectors.gd` | 성계(보레아스·코르비스·리라): 관문 행성, 상태(open/signal). `open_planets()`, `start_planets()`, `is_open()` | 새 성계 추가 |
| `species.gd` | 생물 36종(행성·서식지·모형 원형·크기·공격성·`note`) | |
| `hazards.gd` | 재해 정의(범위·피해 종류·주기·경보·플레어·날씨·바람·흔들림 등 공통 필드, 파일 머리 설명) | |
| `items.gd` · `roles.gd` · `quests.gd` | 상점 장비, 역할 6종(배율), 장 문구 | |
| `science_notes.gd` | 과학 노트(중등 본문 + 초등·고등 `levels`), `text(id, level)` | |
| `education.gd` | 개념 카드 18 · 퀴즈 · 용어 사전 · 퀴즈 훅(`hazard:<id>`, `planet:<id>`, `species_first`, `time:night`) | |
| `layout.gd` + `world_layout.json` | 행성별 착륙지·강·건널목·동굴·재해 구역·유적 후보 | `tools/terrain/make_layout.py` |

새 행성은 데이터만으로 동작한다(장·코어 수·관문·워프가 따라옴). 행성별 모양 표(소품 종류·색 `PropsScatter.SETS/STYLE`, 동굴 바위 색, 동굴 재해 테마, 벽화 배정)는 코드에 있고 **선택적 덮어쓰기**다 — 없으면 기본값을 쓴다.

## 4. 월드
- `planet_world.gd`: `load_planet(id)`가 높이장(`HeightField.load_planet`, 베이킹된 `*_h.bin`·`*_biome.bin`) → 지형 청크 → 바다 → 하늘·날씨 → 시간대 → 소품·생물 → 장비 → 월드 훅 → 조명 → UI 순으로 만든다. `headless_fast`는 테스트용(UI·애니메이션 생략).
- **월드 훅**(`HOOKS`): 각 스크립트가 `setup(world)`로 자기 행성에서만 동작한다 — `RiverSystem`(위험한 강과 건널목), `HazardDirector`(재해), `NovaTerra`(거점과 시장), `Ruins`(유적·화석·떠 있는 섬).
- 높이장(`heightfield.gd`): 1,536 m 정사각형, 바이옴 코드(평원·해안·바다·호수·강·암석·고지대·분화구·동굴·착륙지·위험 구역, 조석 고정 행성의 낮 사막 11·밤 빙원 12).
- 지형 청크(`terrain_chunks.gd`): 8×8 청크(192 m). 청크마다 **가까운 메시**(전체 해상도, 청크 중심 300 m까지)와 **먼 메시**(꼭짓점 절반, 이음새를 가리는 16 m 치마)를 두고 가시 범위로 정확히 하나만 그린다. 충돌은 높이맵 하나.
- 강(`river_system.gd`, `river.gd`): 행성마다 위험한 강 하나와 선택적 두 번째 강(`creek`, 파이로의 황산 개울). 강 종류별 피해(플라즈마는 전기+방사선). 건널목: 다리·징검돌·**자연 아치**(걸을 수 있는 돌 통로)·**여울**(얕음: 강 피해 없음, 느려짐, 해일 때는 잠김). 베르단트 흑수강의 **메탄 거품**은 레이저(`planet_world.on_laser`)로 터진다.
- 재해(`hazard_director.gd` + `hazards.gd`): 공통 필드로 동작 — 경보 흔들림(`warn_shake`, 간헐천), 포물선 화산탄(`arc`), 거목에 불을 내는 낙뢰(`ignites`, 8초 불), 플레어·열기 때 **큰 바위 그늘**(해 반대쪽, 길이 = 바위 높이 ÷ tan(해 고도), `shade_length`)을 대피처로, 처음 만난 재해마다 렌즈 퀴즈(`first_meet`). 파이로 용암동굴에는 유독가스 주머니(`cave_gas`).
- 동굴(`cave_world.gd` + `cave_generator.gd`): 행성 테마별 방·통로·제단, 코어 회수 → 관문 판정.

### 4.0 시장 (v3.2)
- `market.gd`:
  - **비행체**(`flyers`): 화물 드론 6대는 시장 위 상자(`DRONE_BOX`, 높이 10~21 m) 안의 무작위 목표점을 오간다. 가속 제한, 도착 감속, 35% 확률 정지 비행, 회전 기울임, 속도에 따른 앞숙임.
  - 셔틀 2대는 거점 둘레 460 m에서 들어와 반대편으로 나가는 무작위 직선 항로를 날고, 잠시 사라졌다가 새 항로로 돈다.
  - 모두 `seed_for("novaterra:flyers")`로 실행마다 다르고 같은 실행에서는 같다.
- `crowd.gd`:
  - 시민 7종: 인간형 4종(70%)과 **동물형 3종** — 너구리족 기술자·여우족 상인·토끼족 배달원(30%, 독자 디자인).
  - 동물형의 `Skin`은 털(`FUR` 팔레트)이고, `Tail` 부위가 걸음에 맞춰 좌우로 흔들린다.
  - 모델은 +Z를 본다. 그릴 때 진행 방향 그대로 돌린다(v3.1까지는 반 바퀴 더 돌아 뒤로 걸었다).
- 상인 셋(보·하나·이렌)은 동물형이다. 꼬리를 가판대 쪽으로 눕혀 뒤쪽 통로를 막지 않는다.

### 4.1 실행마다 무작위 (v3.1)
- `GameState.run_seed`: 게임이 켜질 때 정함, 저장 안 함, `?seed=`로 고정. 같은 실행에서는 동굴에 다녀와도 같은 배치·시간.
- `seed_for("<행성>:props" | ":creatures" | ":ruins" | ":time")`로 각 시스템의 RNG를 만든다.
- `Placement.find_site()`: 유적·화석·떠 있는 섬의 자리를 고른다 — 월드 안, 착륙지 거리 범위, 동굴 입구·다른 자리와 간격, 강·바다·호수·분화구·동굴·착륙지·재해 구역이 아닌 마른 평지(발자국 원 위 9점의 높이 차). 못 찾으면 시도 중 가장 덜 나쁜 마른 후보(`badness`: 물·금지 바이옴 점 수 × 1000 + 높이 차), 그것도 없으면 레이아웃의 원래 자리(v3.2). `Ruins.plan_sites()`는 순수 함수(테스트 가능).
- 보상 키는 위치가 아니라 **행성+번호**로 잡아 실행이 바뀌어도 한 번만 준다.

### 4.2 시간대 (v3.1)
- `TimeOfDay`: 새벽·오전·한낮·오후·노을·밤. 데이터의 `sun_az/sun_elev`가 한낮의 해이고, 해는 그 양옆 75°를 지나며 늘 동쪽에서 뜬다(한낮 해가 북쪽 하늘인 행성은 길이 반대로 돈다, `_arc_dir`). 밤에는 방향광이 달빛(푸른 빛 0.34, 주변광 최소 0.36)이 되고 하늘 셰이더의 해 원반과 둘째 해가 꺼진다(`sun_disc`, `sun2`). 플레어의 해 밝기 증가는 밤에 적용하지 않고, `"source": "star"` 플레어는 밤 쪽에 닿지 않는다(`HazardDirector.night_side`). `grade()`가 날씨 색·빛·기온(새벽 가장 춥고 오후 가장 따뜻함)을 시간대에 맞게 바꾼 사본을 만든다.
- 처음 착륙은 낮 시간대. `times: ["fixed"]`인 행성(테르미누스-b 조석 고정, 아비시아 영원한 박명)은 데이터의 해 그대로.
- `GameState.run_times`가 행성별 선택을 실행 동안 기억한다. `?time=<slot>`으로 강제(디버그).

## 5. 렌더링
- **하늘**(`shaders/sky.gdshader`, `SkyWeather`): 날씨별 3단 그라데이션, 해 원반·후광(`sun_disc`, `sun_size`, `sun_halo`), 별·성운·오로라·고리, 천체 배열 3개(달·가스 행성·**격자 위성**: 빛 방향으로 위상, 고리), 두 번째 태양, 블랙홀(그림자·강착원반·별빛 굴절), 은하 띠, **펄서**(회전하는 두 빛줄기, 루멘). 하늘 균일변수는 15 Hz로 갱신(방사 조도 맵 갱신 비용).
- **지형**(`shaders/terrain.gdshader`, v3.2):
  - 재질: `tools/terrain/make_ground_textures.py`(numpy)가 만든 5가지 타일(모래·흙/이끼·자갈·암석·눈, 1024², RGBA = 노멀 xy·높이·알베도). 무손실 `Texture2DArray`(`assets/terrain/ground_materials.png`)로 쓴다.
  - 섞기: 바닥 역할 4개(기본·고지대·해안·눈)를 고도·해안 거리·바이옴·경사로 가중하고, 가장 센 둘만 표본해 재질 높이로 섞는다(셋째 가중치를 먼저 빼 경계가 튀지 않음). 비탈 암석은 위에 삼면 투영으로 얹는다.
  - 무늬 크기: 가까이 2 m, 멀리 23 m 주기를 거리로 섞는다.
  - 표면: 재질 노멀을 월드 공간에서 섞어 `NORMAL`에 쓴다(지형 메시에 탄젠트가 없음). 수면 위 0~1.5 m는 젖은 해안, `snow_amount`로 고지대 눈, 정점 색의 AO로 골짜기를 어둡게 한다. 바이옴 경계는 흔들어 읽어 계단 무늬를 없앤다.
  - 그대로 둔 것: 조석 고정 행성의 낮/밤 띠(`side_dir`은 구운 해 방위)와 바이옴 강조.
  - 저품질: 재질 한 번 표본, 노멀·삼면 투영 없음.
- **재질 데이터**(`GroundLook`): 행성 `ground.materials`(역할 순서 [기본, 고지대, 해안, 비탈], 별칭 dust/moss/ice/grit/ash)와 `ground.snow`(0~1, 없으면 맑은 날 기온으로 추정)를 읽어 균일변수로 넘긴다.
- **주변광 차폐**(`TerrainAO`): 6 m 격자에서 8방향 지평각 평균(12 m·24 m). 첫 착륙 때 예산 안에서 줄 단위로 계산하고 행성별로 캐시한다. `TerrainChunks`가 두 LOD와 치마의 정점 색에 담는다.
- **지면 덮개**(`GroundCover` + `ground_cover.gdshader`, 높음 품질만):
  - 덮개 종류(풀·이끼·잔돌·결정·금속 부스러기)마다 MultiMesh 하나. 플레이어 45 m 안의 9 m 셀을 가까운 것부터 프레임당 1.5 ms 안에서 다시 깐다.
  - 끝 12 m에서 작아지고, 바람(`sky.weather`)에 흔들린다.
  - 피하는 곳: 물·강·바다·호수·분화구·동굴(입구 24 m)·재해 구역·급경사·탐사정 16 m·노바 테라 도시 원(r 130). 식물은 해안·조석 띠·눈 덮인 고지대도 피한다.
- **물·강**(`water.gdshader`, `river.gdshader`): 강 종류별 색·흐름.
- **조명**(`lighting.gd`): 빛기둥(탐사정·동굴·코어), 생물 림라이트, 발광 맥동, 렌즈 플레어(`lens_flare.gd`, 해 세기 0.55 미만이면 꺼짐), 후처리(`postfx.gdshader`: 비네트·색수차·보정·피격 테두리).
- **품질 단계**: '높음'과 '낮음'(휴대폰 기본). 낮음은 3D 해상도 0.75배, 그림자·후처리·플레어·먼지·하늘 효과를 끄고, 안개 1.8배·그리기 거리 1,000 m(높음 1,400 m), 시장 군중 30명, 소품 밀도를 줄인다.
- **생물**(`creature.gd`): 보통 240 m까지 보이고 260 m까지 움직임, 거대 생물(크기 3 이상: 거신·공허해파리)은 600 m까지.
- **장비 연출**(`player/tool_fx.gd`, `ToolFX`, v3.2):
  - 레이저: 카메라를 향한 띠 두 겹(중심·빛, `laser_beam.gdshader`), 발사구·피격점 섬광, 불꽃 입자, 4초 동안 불씨에서 그을음으로 식는 자국(생물에 맞으면 따라감). 빛줄기는 처음 닿는 땅·바위에서 멈춘다.
  - 포획: 진행도에 따라 조여드는 청록 육각 격자 구체(`capture_field.gdshader`, 저항 중이면 장미색으로 깜박임)와 나선 입자. 성공하면 `ToolFX.dissolve()`로 생물이 입자가 되어 장치로 빨려 든다.
  - 스캐너: 청록 마디 원뿔(대상을 스캔할 때만).
  - 저품질: 입자 수를 줄인다.
- **워프 화면**(`warp.gd`, v3.2):
  - 단계: 충전(최대 1초·30%) → 도약 → 도착(30%). 도약은 열린 원통 위 `warp_tunnel.gdshader`(별빛 줄무늬·속도선·색 번짐, 저품질은 한 겹)와 섬광·흔들림·시야각 확대, 도착은 행성이 대기 테두리 빛과 함께 커진다.
  - UI: 경로 카드(출발 → 도착, 성계, 거리 = 두 행성 `dist_ly`의 차, 남은 시간), 목적지 카드(중력·대기·호흡·위험·추천 장비), 단계 판, 3묶음 마디 막대, 건너뛰기 버튼.
  - Enter·Space·탭: 도착 0.6초 전으로 건너뛴다. 처음 0.15초의 입력은 무시하고, 0.3초 뒤 다시 누르면 바로 착륙한다. 장면은 한 번만 바뀐다.
- **군중**(`crowd.gd`): 시민 종류·부위·재질별 MultiMesh(v3.2 동물형 3종을 더해 약 90 드로 콜, 사람 수와는 무관), 사람마다 둥근 모서리의 오프셋 루프를 걷고, 앞에 플레이어가 있으면 옆으로 비켜 지나간 뒤 제 길로 돌아오며, 120 m 밖에서는 갱신을 멈춘다.

## 5.1 사운드 (v3.2)
- **생성**(`tools/audio/synth.py`): 44.1 kHz, Vorbis q6, 배경음·날씨·워프·음악은 스테레오. 소리마다 고정 시드라 다시 돌려도 같다. 177개 파일, 약 20 MB.
  - 그래뉼러 합성: 모래·눈·자갈·비.
  - 모달 합성: 금속·유리·돌 공명.
  - 거품: 음높이가 올라가는 거품(물·용암).
  - 목소리: 성대 + 성도 모델(생물 울음, 시장 웅성임).
  - 천둥: 들쭉날쭉한 번개 경로, 거리만큼 둔해짐.
  - 동굴 잔향: 합성 임펄스 응답(약 2.3초)을 입힌 `_cave` 변형.
  - 루프: 끝이 처음으로 바로 이어지도록 만든다.
- **규칙**(`scripts/audio/audio_rules.gd`, `AudioRules`, 순수 함수):
  - 재생: 변형 고르기, 거리 감쇠, 등전력 팬, 음성 빼앗기, 슬라이더 → dB(제곱 곡선), 버스 선택.
  - 발소리 표면 우선순위: 금속 > 얕은 물 > 동굴 > 추운 행성 > 바이옴 > 29° 넘는 비탈 = 암석 > 행성 기본 땅.
  - 호흡: 숨 쉴 수 없는 대기에서 평상 호흡, 산소 40% 아래 거친 호흡.
  - 천둥: 지연 = 거리 ÷ 343 m/s, 1.2 km 기준 가까이/멀리.
- **재생**(`autoload/audio.gd`):
  - 버스 Master/SFX/Ambience/Music/UI를 실행 중 만들고 `GameState.audio`(저장됨)를 적용한다.
  - 음성 풀 16개, 같은 소리는 최대 4개.
  - 위치음은 고정 `AudioListener2D` 좌우에 놓은 `AudioStreamPlayer2D`로 팬을 낸다. 웹 샘플 재생 모드에는 버스 효과가 없어서 이렇게 했고, 웹 빌드에서 좌우 이득이 실제로 갈리는 것을 확인했다.
  - 루프: 레이저(`laser(on, hitting)`), 포획(`capture_beam`), 스캐너, 로켓, 강·용암(`spot`), 날씨(비·바람 교차 페이드).
  - 워프는 `warp_sequence(duration)`로 충전·도약·도착 소리를 예약하고, 건너뛰면 `warp_phase("arrive")`.
- **생물 울음**: 7종(지저귐·떨림·으르렁·비명·울림·반짝임·꾸르륵)을 모델·공격성·크기로 고른다. 45 m(거신 300 m) 안에서 10~26초마다 울고, 전체로는 1.5초에 한 번까지.

## 6. 입력 (v3.1)
| 동작 | 키보드·마우스 | 터치 |
|---|---|---|
| 이동 / 시점 | WASD / 화살표(가속), 오른쪽 버튼 드래그 | 왼쪽 조이스틱 / 오른쪽 드래그 |
| 마우스 시점 고정 | C(메뉴를 열면 풀리고 닫으면 다시 잠김, 브라우저 Esc로 풀리면 자유 커서) — `MouseLock`(`player/mouse_lock.gd`)이 두 월드의 상태를 맡는다: 웹 브라우저는 잠금을 조금 늦게 주므로, 실제로 잠겼다가 풀렸을 때나 1.5초 안에 잠기지 않았을 때만 고정을 해제한다 | — |
| 장비 사용 | 게임 화면 왼쪽 클릭 유지, Q 유지(조준은 화면 가운데) | 사용 버튼 |
| 메뉴 | M 지도, T/Tab 터미널, H 도움말, F 손전등, R 보급, E 상호작용 | 우측 상단 버튼 |
- 액션은 `Controls.BINDINGS`에서 실행 중 등록한다(`ensure_actions()`, 터미널도 호출).
- **커서는 기본 자유**: 화면을 클릭해도 잠그지 않으므로 Esc 없이 언제든 HUD·메뉴를 클릭할 수 있다. UI가 받은 클릭은 월드로 가지 않는다.
- 메뉴 키: 터미널 Q/E 탭, ↑↓ 버튼 하이라이트(포커스), Enter 누르기, 1~4 답, 사망 화면 Enter, 타이틀 Enter, 렌즈 퀴즈 알림 Y. 메뉴가 열린 동안 월드는 입력을 무시한다(`world.ui_open`).
- 터치 탭은 에뮬레이션 마우스(device −1)라 장비 사용 액션과 맞지 않는다(액션 이벤트는 device 0).

## 7. UI
- `ui_style.gd`: 색 토큰(대비 4.5:1 이상), 글꼴(Russo One · Chakra Petch · Pretendard SemiBold/Black 서브셋), 각진 판 스타일, 버튼(48 px 이상), 슬라이드·순차 등장(`STAGGER` 0.05초). 캔버스 짧은 변은 모든 기기에서 720(휴대폰 1.33배 배율은 세로 HUD가 겹쳐 되돌림).
- `hud.gd`: 상태·임무·레이더·나침반·장비 바·로켓 연료와 TWR·재해 띠·과학 노트 카드·정보 카드(벽화 그림, 상인 상식 — 과학 노트가 열려 있으면 노트 다음에 보임)·렌즈 퀴즈 알림(넓음: 재해 띠 아래 가운데, 그 밖: 토스트 열 맨 위)·토스트·사망 화면. 넓음/좁음/세로 배치. 글자 정보는 4 Hz로 갱신. 터치 화면에서는 버튼에 키 이름을 붙이지 않는다(`button_text`).
- `terminal.gd`: 상점·도감·임무·아카데미(개념·퀴즈·용어·상식 카드·실험)·행성 정보(몸무게·점프 높이)·워프·관문 화면·오벨리스크 퍼즐.
- `world_map.gd`(`WorldMap`): 베이킹된 지도, 탐사정·동굴·건널목·위험 구역·웨이포인트, 닫기 버튼. 오벨리스크가 있는 행성은 해독 전까지 신전 입구를 지도·범례(`legend_text`)·나침반·레이더 어디에도 표시하지 않는다(`temple_revealed`). v3 저장에서 이미 푼 오벨리스크(`poi:obelisk_<행성>_*`)는 불러올 때 `temple_map:<행성>`으로 옮긴다.
- 조준선(`hud.gd` `Reticle`, v3.2): 도구별 모드.
  - 스캐너·포획: 청록 마디 링.
  - 레이저: 장미색 회전 링, 왼쪽 열 게이지(시각 효과만), 피해 틱마다 히트 마커.
  - 저항하는 포획 대상: 붉은 경고 삼각형.
  - 상태가 바뀌거나 움직일 때만 다시 그린다.
  - 발사 중 화면 가장자리에 옅은 붉은 기(`EdgeTint`, 그라데이션 다각형 4개).
  - 대상 막대 색: 레이저는 장미색, 나머지는 청록.
- "포획 완료" 카드: 종 이름·색 견본·분석 안내, 5초, 토스트 열 맨 위.
- `sound_panel.gd`(`SoundPanel`, v3.2): 전체·효과음·배경음·음악 슬라이더와 음소거. 타이틀의 "소리 설정"과 터미널 머리의 "소리" 버튼으로 연다. 바로 적용하고, 닫을 때 저장한다.
- `help_panel.gd`: 모든 키.
- 모든 게임 글자는 폰트 서브셋에 있어야 한다(`test_font_covers_all_game_text`). 새 글자를 쓰면 `tools/font/subset_font.py`를 다시 돌린다.

## 8. 저장
- `user://save.json`(웹은 IndexedDB). 형식 버전 3. 불러올 때 모든 값을 검사한다: 알 수 없는 id는 버림, 숫자가 아니면 기본값, v2 장 id(`ch2_core1`…)는 새 id로 이전.
- 저장하지 않는 것: `run_seed`, `run_times`, `forced_time`, `puzzle_tries`(실행마다 새로움).

## 9. 에셋 파이프라인
| 도구 | 결과 |
|---|---|
| `tools/blender/*.py` (bpy 5.3, 헤드리스) | 소품·생물·동굴 키트·v3 모델(`gen_v3_assets.py`, 동물형 시민은 `animalfolk` 묶음)·아이콘(Cycles)·인트로 스틸 |
| `game/tools/model_shot.gd` | 모델 미리보기(여러 glb를 나란히 렌더) |
| `tools/terrain/make_layout.py` · `bake_planets.py` (numpy) | 레이아웃 JSON, 높이·바이옴·지도 베이킹 |
| `tools/audio/synth.py` (numpy·scipy·ffmpeg) | 효과음·환경음·음악 합성(`.ogg`, 44.1 kHz, §5.1), pytest `tools/audio/test_synth.py` |
| `game/tools/fx_shot.gd` | 워프·레이저·포획·스캔 연출 스크린샷(`FX_QUALITY=low`) |
| `tools/assets/fetch_3dassets.py` | 3dassets.dev CC0 모델 내려받기·변환(거점 도시) |
| `tools/font/subset_font.py` | 게임 글자에 맞춘 Pretendard 서브셋 |
| `web/` (Vite) | 웹 로딩 셸(WebGL2 GLSL 성운 + Canvas2D) → `game/web_shell.html` |

## 10. 테스트
- **Godot 헤드리스**: `tools/godot.sh --headless --path game -s res://tests/run_tests.gd [-- 파일[::메서드]]`. 엔진 오류는 실패(`expect_error`는 더미 렌더러 잡음에만). 러너가 `run_seed`를 1234로 고정한다. `fake_world.gd`는 플레이어·높이장만 있는 작은 월드.
- **pytest**: `python3 -m pytest tools/terrain`(베이커·레이아웃).
- **웹 스모크**(Playwright): `node tools/smoke_test.mjs <dir>` — 로딩 셸, 인트로·타이틀, 행성 11곳, 동굴, 시장, 밤·노을(고정 시드), 아카데미(데스크톱·휴대폰), 휴대폰 화면, 셸 오류 카드. `--shell-only`는 셸만.
- 스크린샷: `tools/shot.gd`(행성·위치·시점·메뉴), `tools/ui_shot.gd`, `tools/gallery.gd`.

## 11. 빌드·CI·릴리스
- `tools/build_web.sh`: 가져오기 → 웹 내보내기(`build/web/`). 로컬 실행 `python3 tools/serve_web.py`.
- GitHub Actions(`.github/workflows/web.yml`): 모든 푸시에서 Godot 테스트 → pytest → 웹 빌드 → 셸 스모크 → 아티팩트. `main`이면 GitHub Pages 배포와 **릴리스**(`tools/release.sh`: `VERSION`의 버전에 릴리스가 없으면 태그·릴리스 생성, 웹 빌드 zip 첨부, 노트는 `docs/releases/v<버전>.md`).

## 12. URL 디버그 파라미터
`?planet=<id>` `&skip_intro=1` `&cave=1` `&quality=low|high` `&role=<id>` `&terminal=<탭>` `&seed=<정수>` `&time=<dawn|morning|noon|afternoon|dusk|night>` `&pose=x,z,yaw,pitch`

## 13. 확장 방법
- **행성**: `planets.gd`(`ALL`·`ORDER`) → `make_layout.py`의 `PLANETS` → 베이킹 → 생물·재해(선택). 시간을 고정하려면 `"times": ["fixed"]`.
- **성계**: `sectors.gd`의 `ORDER`/`ALL`(관문 지정). 장·코어 수·관문 화면이 따라온다.
- **재해**: `hazards.gd`에 행을 추가(공통 필드), 과학 노트와 퀴즈 훅(`hazard:<id>`).
- **퀴즈·개념**: `education.gd`(`CONCEPTS`, `QUIZ`, `HOOKS`). 수준별(초등·중등·고등)로 쓴다.
- **유적**: `world_layout.json`의 `ruins` 종류·개수(자리는 실행마다 정해짐).
