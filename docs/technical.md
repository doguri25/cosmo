# EXO-LENS ARCADIA — 기술 문서

이 문서는 게임의 실제 구조를 설명한다(설계 문서는 `docs/superpowers/specs/`의 v1·v2·v3·v3.1·v3.2·v4·v4.1·v4.2). 코드는 Godot 4.7.2 GDScript, 렌더러는 **Compatibility(WebGL 2)**, 배포 대상은 웹 브라우저(데스크톱·휴대폰)다.

## 1. 한눈에 보기
```
boot.tscn ─ boot.gd (저장 불러오기 · URL 파라미터 · 휴대폰 UI 배율)
   ├─ intro.tscn (처음 실행) → title.tscn (역할·시작 행성·학습 수준)
   └─ world.tscn ─ planet_world.gd ──┬─ HeightField · TerrainChunks · 바다/강 · 하늘(SkyWeather)
                                      ├─ PropsScatter · CreatureSpawner · Player · ExplorerTools
                                      ├─ 월드 훅: RiverSystem · HazardDirector · NovaTerra(시장) · Ruins · RegionLog · Underwater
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
| `planets.gd` | 행성 14개: 중력, 대기, 날씨 4종(하늘 색·빛·안개·기온), 하늘(`sky`: 천체 2~4개와 지도 `map`, 파노라마 `pano_*`, 구름 `clouds`·`cirrus`), 강·동굴 이름, 위험, 도착 대사, `times`(시간 고정), `landing_note` | `ALL`에 추가하고 `ORDER`에 넣음 |
| `sectors.gd` | 성계(보레아스·코르비스·리라): 관문 행성, 상태(open/signal). `open_planets()`, `start_planets()`, `is_open()` | 새 성계 추가 |
| `species.gd` | 생물 91종: 일반 88종 + 거대 생물 3종. v4.2에서 40종(육상 21·수중 19)이 늘었다. 행성·서식지·모형 원형(`ARCHETYPES` 39개)·크기·공격성·`note`. v4.2 필드: 호전 종의 `attack`·`territory`, 수중 종의 `swim`·`depth`·`temper`·`school` | |
| `globes.gd` | v4.2: 우주에서 본 14개 행성의 지도 경로와 모습(`LOOK`: 구름 양·구름 채널·발광·반짝임·조석 고정) | |
| `hazards.gd` | 재해 정의(범위·피해 종류·주기·경보·플레어·날씨·바람·흔들림 등 공통 필드, 파일 머리 설명) | |
| `items.gd` · `roles.gd` · `quests.gd` | 상점 장비, 역할 6종(배율), 장 문구 | |
| `science_notes.gd` | 과학 노트(중등 본문 + 초등·고등 `levels`), `text(id, level)` | |
| `education.gd` | 개념 카드 26 · 퀴즈 · 용어 사전 · 퀴즈 훅(`hazard:<id>`, `planet:<id>`, `species_first`, `time:night`) | |
| `layout.gd` + `world_layout.json` | 행성별 착륙지·강·건널목·동굴·재해 구역·유적 후보 | `tools/terrain/make_layout.py` |

새 행성은 데이터만으로 동작한다(장·코어 수·관문·워프가 따라옴). 행성별 모양 표(소품 종류·색 `PropsScatter.SETS/STYLE`, 동굴 바위 색, 동굴 재해 테마, 벽화 배정)는 코드에 있고 **선택적 덮어쓰기**다 — 없으면 기본값을 쓴다.

## 4. 월드
- `planet_world.gd`: `load_planet(id)`가 높이장(`HeightField.load_planet`, 베이킹된 `*_h.bin`·`*_biome.bin`) → 지형 청크 → 바다 → 하늘·날씨 → 시간대 → 소품·생물 → 장비 → 월드 훅 → 조명 → UI 순으로 만든다. `headless_fast`는 테스트용(UI·애니메이션 생략, 한 번에 만든다).
  - **단계 로딩**(v4.2 §8): 로딩 화면 뒤에서 단계마다 새 프레임에서 시작한다(`_stage`: 소품, 지면 덮개, 탐사정·유적, 생물, 월드 훅 하나하나, 조명, UI). 진행 막대가 계속 움직이고 한 프레임이 로딩 전체를 지지 않는다. 로딩 중에는 월드가 돌지 않고(`process_mode` 끔: 산소 소모·생물·재해·플레이어 물리 없음) 3D를 그리지 않는다(`viewport.disable_3d`, 반쯤 지은 월드를 매 프레임 그리지 않음).
  - **셰이더 워밍업**(`_warm_up`, `world/warmup.gd`의 `Warmup`): 로딩 화면이 걷히기 전에 월드의 첫 프레임을 그리고, 이번 세션에 아직 그리지 않은 모든 그리기(메시·멀티메시·입자의 재질, 숨어 있는 장비 효과 포함)의 작은 대리 물체를 카메라 앞에 한 번 그린다(프레임당 12개, 막대가 움직임). 점광원·스포트광은 닿는 재질마다 패스를 따로 그리므로 대리 물체를 점광원 하나·스포트광 하나로 비춰 그 패스도 컴파일한다(장비 빛, 손전등, 탐사정 빛). 낮음 품질(해 그림자 없음)은 위치 광원을 기본 패스에서 그려 빛 상태(없음·점광원·스포트광·둘 다)마다 변형이 달라서, 새 대리 물체를 네 상태로 한 번씩 더 그린다. 대리 물체는 눈 쪽으로 비스듬히 돌려 평평한 메시도 픽셀을 덮게 한다(픽셀 코드를 처음 그릴 때 만드는 렌더러: 소프트웨어 WebGL, 일부 휴대폰 드라이버). 터미널은 첫 페이지를 한 번 그린다. 세션의 첫 로딩에서는 워프 장면도 작은 숨은 뷰포트에서 자기 환경·조명으로 한 번 그린다(`Warp.warm_up`). 그다음 그 셰이더를 세션 동안 붙잡아 둔다(`Warmup.retain`: ShaderMaterial의 Shader, StandardMaterial3D는 셰이더 키마다 그려진 재질 하나). 그래서 다음 착륙·동굴·워프는 이미 컴파일한 것을 다시 컴파일하지 않고, 레이저·포획·스캐너·터미널·워프의 첫 사용에서도 아무것도 컴파일하지 않는다. 휴대폰(낮음)은 워프 함선 재질을 붙잡지 않는다(v4.1처럼 워프가 끝나면 함선 텍스처를 놓아 준다).
  - 측정: `PerfMarks`가 단계마다 시간을 적는다(웹은 `window.__exolens_perf`). 결과 표는 `docs/perf/v4.2-perf.md`.
- **월드 훅**(`HOOKS`): 각 스크립트가 `setup(world)`로 자기 행성에서만 동작한다 — `RiverSystem`(위험한 강과 건널목), `HazardDirector`(재해), `NovaTerra`(거점과 시장), `Ruins`(유적·화석·떠 있는 섬).
- 높이장(`heightfield.gd`): 1,536 m 정사각형, 바이옴 코드(평원·해안·바다·호수·강·암석·고지대·분화구·동굴·착륙지·위험 구역, 조석 고정 행성의 낮 사막 11·밤 빙원 12).
- 지형 청크(`terrain_chunks.gd`): 8×8 청크(192 m). 청크마다 **가까운 메시**(전체 해상도, 청크 중심 300 m까지)와 **먼 메시**(꼭짓점 절반, 이음새를 가리는 16 m 치마)를 두고 가시 범위로 정확히 하나만 그린다. 충돌은 높이맵 하나.
- 강(`river_system.gd`, `river.gd`): 행성마다 위험한 강 하나와 선택적 두 번째 강(`creek`, 파이로의 황산 개울). 강 종류별 피해(플라즈마는 전기+방사선). 건널목: 다리·징검돌·**자연 아치**(걸을 수 있는 돌 통로)·**여울**(얕음: 강 피해 없음, 느려짐, 해일 때는 잠김). 베르단트 흑수강의 **메탄 거품**은 레이저(`planet_world.on_laser`)로 터진다.
  - v4.1 강 모습: 리본 단면 7점(바깥 끝은 땅 밑, 물가선, 수로 가장자리, 가운데 볼록). 수면은 구운 골짜기를 물가선까지 채운다(수로에서 최대 `FILL_REACH` 30 m). 굽이 안쪽은 접히지 않게 제한하고, 물가선은 강을 따라 1 m당 1 m 넘게 튀지 않는다. 정점 색 R = 급류(구간 경사), G = 깊이(물가선 0), B = 여울·징검돌 거품.
  - **가장자리 규칙**(v4.1, `River.in_edge(pos, ground, sea_level)`/`edge_effects`): 수로(폭 18 m) 밖이라도 땅이 수면보다 낮아 액체가 보이는 곳은 그 액체처럼 작용한다.
    - 피해·산소는 깊이/1.2 m 배(최소 30%), 물살은 15%.
    - 물 계열(조석·급류·흑수·산·메탄)은 `planet_world.liquid_at`이 강의 액체를 돌려주므로 깊은 곳(0.9 m 이상)은 헤엄치고(`EDGE_LIQUID`), 얕은 곳은 얕은 물(걷기 느림·물 발소리)이다. 머리가 잠기면 익사 규칙이 그대로다.
    - 땅이 바다 수면보다 낮은 곳(하구)은 가장자리가 아니다. 바다의 규칙(수영·부력)이 이긴다.
    - 다리는 덱 끝에서 마른 기슭(땅이 강 수면 이상, `RiverSystem.bank_distance`)까지 돌 둑길 경사로를 놓고, 자연 아치는 발치가 마른 땅에 닿도록 반폭을 늘리며 보행로가 수면 아래로 내려가지 않는다. 건널목 목록은 `RiverSystem.crossings`.
    - `River.closest`는 마지막 위치의 답을 기억해 한 위치에 검색을 한 번만 한다(프레임마다 같은 발 위치로 여러 질문을 함).
    - 소품·나무는 강과 가장자리에 놓이지 않는다(`PropsScatter._wet`).
  - 기슭 장식: 물에 닳은 돌 3종(`river_rock_a/b/c`)과 갈대·부들(`reeds`)을 192 m 칸 MultiMesh로 기슭 띠에만 흩뿌린다. 다리·아치·징검돌·여울·착륙지·동굴 주변은 비우고, 용암·플라즈마·산·메탄 강에는 갈대를 두지 않는다. 낮음 품질은 0.4배. 조석·흑수 강의 징검돌·여울에는 보이는 가장자리를 건너 기슭까지 잇는 접근 돌(충돌 있음)이 있다.
- 재해(`hazard_director.gd` + `hazards.gd`): 공통 필드로 동작 — 경보 흔들림(`warn_shake`, 간헐천), 포물선 화산탄(`arc`), 거목에 불을 내는 낙뢰(`ignites`, 8초 불), 플레어·열기 때 **큰 바위 그늘**(해 반대쪽, 길이 = 바위 높이 ÷ tan(해 고도), `shade_length`)을 대피처로, 처음 만난 재해마다 렌즈 퀴즈(`first_meet`). 파이로 용암동굴에는 유독가스 주머니(`cave_gas`).
- 동굴(`cave_world.gd` + `cave_generator.gd`): 행성 테마별 방·통로·제단, 코어 회수 → 관문 판정.

### 4.v4 물리·지형 이동 (v4)
- **표면**:
  - 정의: `data/surfaces.gd`. 10종(암석·금속·풀·자갈·모래·눈·진흙·재·얼음·얕은 물)마다 속도 배율·마찰계수 μ·발소리가 있다.
  - 판정: `TerrainSurface.classify()`는 지형 셰이더의 재질 역할(`GroundLook`), 비탈 암석, 젖은 해안, 밤 쪽 규칙을 그대로 따라서 보이는 땅·걷는 느낌·소리가 맞는다.
  - 판정 순서(`TerrainSurface.at()`): 시장 바닥·탐사정 → 재해가 바꾼 표면(얇은 얼음·화산재) → 소품 → 얕은 물 → 땅.
  - `AudioRules.surface`는 이 판정을 쓴다.
- **움직임**(`PlayerPhysics`, 순수 함수):
  - 가속과 제동은 μ·g를 넘지 않는다.
  - 오르막은 `1 − 0.9 sinθ`배, 내리막은 최대 +15%.
  - 35°(얼음 15°)를 넘으면 오르지 못하고(2° 여유를 둬 떨림 방지) g(sinθ − 0.75μcosθ)로 미끄러진다. 이 경사 규칙은 지형 높이장에만 적용한다. 소품·아치·동굴은 엔진의 52° 그대로다.
- **공기 저항**: 종단 속도 v_t = 40·√(g_rel/ρ), ρ는 대기압 `pressure_atm`에서 구한다.
- **부력과 수영**:
  - 액체 밀도: 물 1.0, 메탄 0.42, 흑수 1.1, 산 1.3, 용암 3.1. 슈트는 0.95다.
  - 물에서는 뜨고(몸 1.5 m에 걸쳐 부력) Space로 오르며 헤엄친다.
  - 헬멧(카메라)이 잠기면 슈트가 스스로 떠오른다(`Player.head_under()`, Space 상승력의 0.8배). 상태줄에 "Space로 떠오르기"가 뜬다.
  - 메탄에서는 가라앉아 바닥을 천천히 걷는다.
  - 강은 v3 물살 규칙을 따른다.
- **굴러떨어지는 바위**(`Boulder`, RigidBody3D):
  - 질량은 부피에 비례하고, 피해는 운동량에 비례한다(한 번에 최대 30).
  - 속도는 바위 자신이 플레이어 쪽으로 오는 속도만 센다(`Boulder.impact_speed`). 멈춘 바위에 걸어 들어가면 피해가 없다.
  - 동시에 최대 12개, 낮음 품질은 6개.
- **도달성 테스트**: 행성마다 동굴까지 걸어서 갔다 올 수 있고, 빠져나올 수 없는 웅덩이는 도달 가능한 땅의 0.4% 미만이다. 몸이 뜨는 바다는 헤엄쳐 지나갈 수 있는 것으로 계산한다.
  - 모든 지도(main과 지역 41곳)에 150 m²보다 큰 함정 웅덩이가 없다(`test_minors_v41::test_no_traps_over_150_m2`, v4.1).
  - 남는 곳은 레이아웃의 **탈출 경사로**(`"ramps"`: 월드 좌표 a→b, 반폭 w)로 고친다. 베이커가 평활화 뒤, 바이옴 판정 전에 두 끝 높이 사이를 직선 경사로 섞는다.
  - `tools/terrain/auto_ramps.py`(v4.1)가 게임의 판정(행성별 얼음 규칙 포함)을 파이썬으로 옮겨 함정을 찾고, 가장 낮은 함정 칸에서 걸을 수 있는 칸까지 경사 한도 안에서(액체를 건너지 않게) 경사로를 고른다. 결과는 `tools/terrain/auto_ramps.json`에 두고 `make_layout.py`·`make_regions.py`가 레이아웃 `"ramps"` 뒤에 붙인다. 손으로 둔 경사로: 테르미누스 얼음 분지, 파이로 칼데라 용암호 기슭.
- **구조 비콘**: 동굴 밖에서 탐사정에서 떨어져 있으면 터미널 워프 탭에서 탐사정을 부른다. 착륙지로 돌아오고 `RESCUE_SP`(30 SP)가 든다(`PlanetWorld.rescue_to_pod`). 어떤 함정에서도 나올 수 있게 하는 마지막 안전장치다.

### 4.v4b 자연재해 (v4)
- 데이터: `hazards.gd` 이벤트의 `"disaster"`(eruption·quake·tsunami·meteor)와 납작한 매개변수(`vent`/`flow_len`, `magnitude`/`rocks`, `flood_h`/`from_deg`, `strike_every`/`strike_radius`/`crater_r`).
- 구현: `scripts/hazards/disasters/`(`Disaster.make()` 공장, 대피 규칙 `Disaster.safe()`).
  - v4.1: 모듈마다 `shelter_ctx(pl, at)`을 만들고 대피 판정(피해 면제, HUD "안전" 줄)을 `Disaster.safe(kind, ctx)`로 한다. 화산의 "경로 밖 고지대"(해발 22 m 이상, 뜨거운 용암에서 25 m 밖)는 용암에서 안전한 곳이다. 화산재는 고지대에도 떨어지므로 슈트 손상은 지붕 아래(동굴·탐사정)에서만 피한다.
  - 재해 상태 패널은 P–S 카운트다운 같은 급한 줄(`Disaster.countdown_lines()`)을 맨 앞에 두고, 조기 경보 줄과 함께 보여 준다.
  - 화산재 표면(`surface_override`)은 마른 지형에만 쌓인다(바다·호수·강·얕은 물·소품 위는 아님).
- **화산 폭발**:
  - 지면 융기·가스·미진 전조 → 분연주(입자) → 화산재 낙하(시야↓·슈트 피해) → 화산탄.
  - 64×64 셀 **용암류**가 칼데라 중심에서 경사를 따라 흐른다. 동굴 입구 40 m, 탐사정 30 m, `flow_len` 밖으로는 흐르지 않는다.
  - 낮음 품질은 32×32 셀로 같은 땅을 덮고(셀 수 1/4), 메시는 2단계마다 다시 만든다(`LavaFlow.N`, `rebuild_every`).
  - 모습(v4.1): 두께를 셀 모서리에 보간한 부드러운 면이 둥글게 땅까지 떨어진다(셀당 노드 2. v4.1의 낮음 품질은 1이었다, v4.2 N6은 §4.v42a). 정점 색 RG = 흐름 방향×상대 속도, B = 식은 둑(가장자리), A = 두께. 진행하는 선단에 연기·수증기와 아지랑이(높음만).
- **지진**:
  - 경보 시간이 무작위 진앙(45~110 km)의 P–S 시간 차(5.4~13초)다.
  - S파 흔들림, 지면 균열, 낙석 바위, 동굴 입구 일시 붕괴.
- **해일**: 바닷물이 빠짐 → 바다 방위에서 말려 오는 파도 벽이 밀고 피해를 줌 → 파도가 닿은 뒤 `FLOOD_RISE_SEC`(6초)에 걸쳐 해수면 전체가 `flood_h`까지 오름(`set_sea_level`).
  - `from_deg`는 그 행성 main 지도의 바다 방위다. 지역 지도에서는 그 지역 레이아웃의 바다 쪽에서 온다.
  - 리라 행성의 재해는 모듈과 같은 노트(`ps_waves`·`tsunami_recede`·`meteor_terms`)를 연다. 비슷한 노트가 두 번 뜨지 않는다.
- **운석**:
  - 화구 꼬리 → 충돌 섬광·충격파 → 충돌구 표시와 먼지.
  - 유성우는 무리로 떨어진다(v4.1): 무리 중심 둘레에 가우스 분포(σ = 2×`strike_radius`), 중심은 1.2 m/s로 떠돌다 플레이어에게서 45 m를 넘으면 돌아온다. 안전 구역 규칙(`safe_site`)은 그대로다. v4.2 N9: 중심이 달리는 플레이어를 따라간다(§4.v42a).
  - 폭음은 거리 ÷ 343 m/s만큼 늦게 온다(`Audio.boom_at`).
- 시각 효과: 입자는 `billboard_keep_scale`과 부드러운 텍스처를 쓴다(Compatibility에서는 입자 크기 지정이 무시되기 때문). 해일 파도 메시의 정점 색은 높이와 무관하게 0..1 안에 있고 거품 띠는 마루에 있다(v4.1).
- **용암 모습**(v4.1, `LavaLook` = `scripts/fx/lava_look.gd`, `shaders/lava.gdshader`):
  - 텍스처(`tools/blender/gen_v41_lava.py`, 1024² 이음매 없음): `lava_crust_albedo`(알파 = 거칠기), `lava_heat`(녹은 정도 마스크), `lava_normal`. 큰 껍질 판은 numpy 주기 보로노이, 노이즈·미세 균열·기포는 블렌더 Cycles로 구운 4D 토러스 노이즈.
  - 셰이더: 두 위상 흐름맵, 껍질은 느리게·틈 아래 녹은 층은 2.5배 빠르게, 온도 색표(검정→진홍→주황→노랑), 숨 쉬는 열 노이즈, `heat`가 내려가면 틈이 좁아지고 검회색으로 식음, 멀리서는 5배 원경 층과 평균 빛 보정. 낮음 품질은 한 위상·노멀 없음.
  - 쓰는 곳: 용암류(`flow_material`, 모드 0), 용암 강(`river_material`, 모드 1: UV2 = 가로 m/10, 정점 색 G = 물가선에서의 깊이로 식은 둑), 용암 바다와 동굴 용암 균열(`sea_material`, 모드 2: 느린 대류 셀).
- 과학 노트와 퀴즈: 마찰·빗면·종단 속도·부력·운동량·판 구조·P파와 S파·쓰나미 전조·운석 용어.

### 4.v4c 초거대 코스믹 호러 (v4)
- `Colossus extends Creature`(`scripts/creatures/colossus.gd`). 모델은 `tools/blender/gen_v4_colossi.py`(가까운 모델과 먼 모델)로 만든다.
- **지평선 보행자**(260 m, 닉스·아비시아):
  - 지도 중심 둘레 반폭 600 m의 둥근 사각형을 분당 약 300 m로 돈다.
  - IK 다리 6개가 삼각대 둘로 번갈아 걷는다. 삼각대가 내릴 때마다 무게중심에서 한 번 `world.quake_at`이 불리고 초저주파가 들린다.
  - `PlanetWorld.quake_at(pos, mag)`: 시야가 흔들리고(최대 0.35 m), 세게 울리면 가끔 근처 비탈에서 바위가 굴러 내려온다.
- **심연의 합창자**(210 m, 탈라시아): 200초 주기로 떠올라 노래하고(`sang`) 가라앉는다.
  - 노래하면 `HazardDirector.hasten("tsunami", 45)`이 불린다. 기다리던 해일 경보가 45초 안에 시작된다.
- **등장**: `CreatureSpawner.colossi_for_map()`. main은 그 행성의 거대 생물, 지역은 지역 생물 목록에 든 거대 생물이 한 마리씩 나온다. 일반 생물 풀에서는 빠진다.
- **떠도는 눈의 성단**(지름 320 m, 메테오라·닉스):
  - 430 m 높이를 표류하고, 눈이 플레이어를 따라본다.
  - 바라보면 HUD에 잡음이 생긴다.
  - 땅에 원반 그림자를 드리운다.
- **보이는 거리**: 최대 4.5 km. 1.1 km 안은 가까운 모델이고, 안개는 22%만 받는다.
  - 카메라 원거리면(1,400 m, 낮음 1,000 m) 밖은 카메라 기준으로 축소한 복제본으로 그린다.
- **도구**: 스캐너는 거대 생물에 한해 1.5 km까지 닿는다. 레이저·포획기는 "거리 측정 불가"로 효과가 없다.
- 첫 스캔 때 과학 노트 `square_cube`(제곱-세제곱 법칙)가 열린다.

### 4.v4d 리라 성계·지역 (v4)
- **리라 행성** 3개(탈라시아-V·메테오라-III·닉스-0):
  - `sectors.gd`의 lyra를 열었고(관문 nyx), 장 순서는 …코르비스 관문 → 리라 코어 1·2 → 리라 관문(결말 `FINALE`)이다.
  - 코르비스를 이미 끝낸 저장은 다음 착륙 때 관문 화면을 한 번 더 보고(리라 안내), 이 사실을 `seen_notes`에 남긴다.
  - 지형: 탈라시아는 섬 마스크로 만든 군도(약 68%가 바다), 메테오라는 충돌구 45개와 깨어난 화산, 닉스는 첨탑과 맥동강이다.
  - 하늘 셰이더에 `meteors`(유성 꼬리, 낮음 품질에서는 끔)를 더했다.
- **지역**(`data/regions.gd`):
  - 행성마다 3곳(노바 테라 2곳), 총 41곳. 키는 `"<행성>:<지역>"`이고 첫 지역은 `main`이다.
  - 지역마다 날씨·재해(목록 + 재해 종류)·생물(지역 전용 변종 28종, `VARIANTS`)·하늘·빛이 다르다.
  - 지역 지도: `tools/terrain/make_regions.py`(해안·분지·능선 템플릿) → `region_layout.json` → `assets/terrain/<행성>__<지역>_*`.
  - 동굴과 코어는 main에만 있다. 다른 지역은 지역 탐사 기록(`RegionLog`: 특산물 스캔, 지역 도감 완성 보상)이 있다.
  - 지역의 설계자 유적 키는 `poi_<행성>_<지역>_poi_<i>`다. 스토리의 유적 임무(`StoryCond`)도 이 키를 센다.
  - 오벨리스크 키(`Ruins.obelisk_key`, v4.1): main은 `obelisk_<행성>_<i>`, 지역은 `obelisk_<행성>_<지역>_<i>`. 둘 다 그 행성 신전(`temple_map:<행성>`)을 연다.
  - 저장: `GameState.current_region`, `visited_regions`. 옛 저장은 방문한 행성마다 main으로 옮긴다.
  - 이동: 터미널 워프 탭과 타이틀에서 행성 → 지역을 고른다. 같은 행성 안에서는 탐사정에서 짧은 비행(1.8초, Mk II 1.2초)으로 옮긴다.
- **행성 아이콘**(`PlanetIcon`):
  - `game/tools/planet_icons.gd`가 오프라인으로 렌더한다(2D 광선 셰이더). 행성 256²와 지역 썸네일 128²이 `assets/icons/planets/`에 있다.
  - 타이틀·워프 탭·행성 탭·워프 화면·지도에 쓴다. 파일이 없으면 색 원을 그린다.
  - 행성 데이터를 바꾸면 다시 렌더한다.

### 4.v42a 미룬 문제 (v4.2 N1~N11)
- **N1·N2**: `GameState._init`이 `audio_changed`를 `save_settings`에 잇는다(테스트 러너가 오토로드의 `_ready`보다 먼저 돌아도 저장된다). 워프 소리 테스트는 워프 자체 시계(`_t`)로 비교하고 한 프레임을 허용한다.
- **N4 스토리 평가**(`StoryDirector`): 장면·임무마다 조건이 읽는 상태 키(`StoryCond.state_keys`: planet·visited·cores·discovered·items·`var:<이름>` 등)와 `done:<id>`·`state:<id>`를 색인한다(`_build_index`). `evaluate()`는 값의 해시가 바뀐 키를 읽는 장면만 다시 본다(`_stale_nodes`). 모르는 조건 키는 `"*"`(전체 `state_signature`)로 본다.
- **N5 용암 메시 나눠 짓기**(`LavaFlow`): `request_rebuild()` 뒤 `rebuild_tick()`이 프레임마다 `SLICE_USEC`(1,200 µs)만큼 용암 스냅샷 위에서 짓는다. 테스트: 프레임 중앙값 2 ms 미만(한 번에 지으면 기준 데스크톱 높음 약 12 ms).
- **N6 낮음 품질 용암**: 셀당 노드를 2로 늘리고(`SUB_LOW`, 9.6 m 간격), 간격이 `LIFT_MIN_ST`(8 m) 이상이면 노드를 그 사이에 솟은 지형만큼 올린다(최대 `LIFT_MAX` 1.2 m). 지형이 비치는 곳 1% 이하(v4.1 약 7%).
- **N7 강 가장자리**: `River.set_ribbon()`이 그려진 리본 단면을 받고, `in_edge`는 `ribbon_surface()`(리본 삼각형 높이 + 해일)를 수면으로 쓴다. 리본이 없는 곳(선 끝 너머, 기슭 밖)은 가장자리가 아니다.
- **N9 운석 무리**(`MeteorShower.drift_cluster`): 중심이 플레이어의 `LEAD`(2.5초) 뒤 위치를 겨냥하고, `SLACK`(12 m)을 넘은 거리 × `PULL`(0.6/s)로 끌린다(최대 `CHASE` 16 m/s).
- **N10**: `Eruption.lava_dist_at()`이 0.5초마다 한 번 재고 HUD 거리와 대피 판정이 같은 값을 쓴다. 낮음 품질 `lava.gdshader`는 원경(×`MACRO`) 층을 건너뛴다.
- **N11**: 리본 가장자리(파이로 산 개울, 아에테르 조석 강과 해일)와 여울 건너기(깊은 가장자리 최대 3 m에서 익사·갇힘 없음) 테스트.
- N3·N8은 §5.v42a.

### 4.v42b 지형 형태 (v4.2)
- **종류**(`tools/terrain/landforms.py`의 `DEFAULTS`): `mesas`(메사·뷰트), `canyons`(협곡), `terraces`(계단식 단구), `sinkholes`(싱크홀·세노테), `karst`(카르스트 탑), `dune_sea`(사구 바다), `columns`(주상절리 단, `basalt_columns` 소품).
- **배정**: `make_layout.py`의 `LANDFORMS_MAIN`(main 14곳, 각 2종)과 `make_regions.py`의 `LANDFORMS`(지역 27곳)가 지질에 맞게 고른다(솔라리스 사구 바다·메사, 파이로 주상절리, 베르단트 카르스트·세노테 등). `generate()`가 지도 시드로 자리를 고르고 착륙지·동굴·강·바다·충돌구·유적·재해 구역을 비킨다.
- **굽기**(`bake_planets.landforms`): 평활화 뒤 사구 → 단구 → 메사 → 카르스트 → 주상절리 → 협곡 → 싱크홀 순서. `protect_mask`가 보호 구역을 지키고 `relax_seams`가 이음매를 푼다.
- **드나들기**: 협곡 바닥은 `CANYON_GRADE`(0.2)보다 가파르지 않고 양 끝이 열린다. 싱크홀은 한쪽에 `SINK_GRADE`(0.24) 경사로가 있고, 젖은 것은 바닥이 바다 수면 2.5 m 아래라 물이 찬다.
- **다시 굽기**: 지도 41곳(main 14 + 지역 27). `auto_ramps.json`에 파이로 ashfield 경사로가 하나 늘었다.

### 4.v42c 구조물 접지 (v4.2)
- **문제**: 구조물을 중심 높이에 놓아 비탈에서 아래쪽 발이 떴다(메테오라 아치의 기둥 하나가 8 m).
- **`Placement.ground_y(hf, center, radius)`**: 발자국의 가장 낮은 땅(중심, 반지름 절반의 8점, 테두리 16점).
- **`Placement.ground_structure(...)`**: 발(`{c, r}`)마다 가장 낮은 땅을 잰다. 바닥은 중심 땅 − `sink`(0.3 m)를 발들의 가장 낮은 땅과 가장 높은 땅 사이로 묶은 값이고, 모델의 가장 낮은 점이 거기 닿는다. 땅이 바닥보다 `FOOT_GAP`(0.05 m) 넘게 낮은 발 밑에는 `add_footing`이 받침(돌 상자·팔각 기둥, 화석은 흙더미)을 그 땅 `FOOT_SINK`(0.4 m) 아래까지 내린다.
- **쓰는 곳**: 설계자 유적 POI(`_build_pois`, 충돌 상자도 바닥 기준), `Ruins._prop`(`FEET`: 벽화 벽·좌상·오벨리스크·관측석·수도교·갈비뼈 화석). 소품은 `PropsScatter`가 발자국(`FOOT` × 크기)의 가장 낮은 땅에 놓는다.
- **테스트**: 노바 테라를 뺀 모든 지도에서 발 밑 빈틈 0.15 m 이하.

### 4.v42d 생물: 새 종·호전 생물·수중 생물 (v4.2)
- **새 종**(`"added": "v4.2"`): 육상 21종(노바 테라 말고 행성마다 1~2종), 수중 19종(물이 있는 11개 행성마다 1~3종). 새 과학 노트 9개, 개념 카드 2개(`animal_behavior`·`ocean_life`), 퀴즈 29개.
- **새 원형 9개**(`tools/blender/gen_v42_species.py`): 육상 `thorn_boar`·`bloat_spitter`·`crest_grazer`, 수중 `shoal_fish`·`ribbon_eel`·`veil_ray`·`lantern_drifter`·`reef_fan`·`fang_pike`. 2.6k~6.0k 삼각형, 먼 모델 0.5k~1.4k.
- **호전 생물**(`creatures/hostile_brain.gd`; v4.2 종 13종, 노바 테라 말고 행성마다 1종 이상):
  - 배회 → 경계(영역 `territory` 안: 웅크림·울음·발광) → `ALERT_SEC`(1.5초) 뒤 추격 → 물러남(6초) → 8초 동안 무시.
  - 공격 `bite`·`charge`·`spit`(날짐승 기본 `dive`): 예고 0.7~0.9초(최소 `MIN_TELEGRAPH` 0.6초) → 타격 → 회복. 피해는 타격 때만 난다(물기 8, 돌진 12, 침 6, 급강하 8). 침(`creature_spit.gd`)은 발사 순간의 플레이어 자리로 날아가므로 비키면 피한다.
  - 물러남: 체력 35% 미만, 레이저(맞거나 3 m 안을 스침), 탐사정 10 m·동굴 입구 9 m 안, 영역 반지름 2.2배 밖. 동굴 안에서는 위협만 한다. 체력이 절반을 넘으면 포획에 저항한다.
- **수중 생물**(`"move": "swim"`; `swim`·`depth`·`temper`·`school`): 수면 아래 1~30 m에서만 움직인다. 헤엄치는 플레이어에게 curious는 다가오고, shy는 달아나고, hostile은 경고 후 문다.
  - `CreatureSpawner._spawn_swimmers`가 육상 생물 뒤에 자기 시드로 바다·호수에 둔다(지도당 최대 4종, 해저 정원은 한 자리에 3~5마리).
  - `SwimSchool`(`creatures/swim_school.gd`): 떼 하나를 MultiMesh로 그리고 분리·정렬·응집 규칙을 12 Hz(먼 떼 4 Hz)로 돌린다. 포획기는 한 마리씩 잡는다. 레이저는 물을 `LASER_WATER_REACH`(10 m)까지만 지난다.
- **물속 화면**(`fx/underwater.gd` + `shaders/underwater.gdshader`, `planet_world.gd`의 `HOOKS`에 추가): 머리가 바다·호수·강 가장자리 아래이면 액체 색 안개·색조(깊을수록 짙음), 빛줄기·물결 반짝임 덮개, 떠다니는 입자(높음 140·낮음 50), SFX·Ambience 650 Hz 저역 통과(웹은 버스 효과가 없어 −7 dB만).
- **잠수**: 헤엄치며 앞으로 가면서 `Player.DIVE_PITCH`(20°)보다 아래를 보면 시선 쪽으로 내려간다(위를 보면 오른다).

### 4.v42e 시민의 할 일 (v4.2)
- **할 일**(`crowd.gd`): 시민은 고리 길을 돌지 않는다. 할 일 자리로 걸어가 그쪽을 보고 멈춰, 몇 초에서 약 40초 동안 일을 보고(`ACT_TIME`: 구경 8~26초, 흥정 10~36초, 앉기 18~42초 등) 다른 자리로 간다.
- **고르기**: 종류별 선호(`BASE`·`PREFS`: 상인·여우족은 가판대, 짐꾼은 짐 더미)와 시민마다 실행 시드 RNG(`seed_for("novaterra:crowd")`). 최근 `RECENT`(3)곳에는 다시 가지 않는다. 정해진 순환이 없다.
- **길찾기**: 0.5 m 칸 `AStarGrid2D`. 장애물에서 `NAV_MARGIN`(0.75 m) 떨어진 칸만 걷고 옛 거리 차선을 좋아한다. 경로 찾기는 프레임당 2번(`PLANS_PER_FRAME`).
- **멈춘 동안**: 무게 옮기기·고개 돌리기·손짓·끄덕임(`GESTURES`), 벤치에 앉기, 쪼그려 일하기·상자 들기. 플레이어는 비켜 가고, `GIVE_UP`(4초) 넘게 막히면 다른 일을 고른다.
- **자리**(`Market.activity_spots()`): 가판대 앞 12곳, 가판대 짐 상자 6곳, 홀로 간판 4개·분석 드론 구경, 탐사정 정비, 짐 더미 2곳(`CARGO`, 새 `crate_stack`), 이야기 원 8곳(`CHATS`). 벤치 8개(`BENCHES`). 걷는 구역 `NAV_AREA`(42 × 85 m).
- **비용**: 같은 수의 v4 고리 군중과 번갈아 재서 1.5배(또는 +0.6 ms) 안(`test_crowd_v42`).

### 4.v42f 탐사정과 상점 (v4.2)
- **탐사정**(`ship/lander.glb`, `tools/blender/gen_v42_lander.py`): 아르카디아호와 같은 디자인 언어의 독자 착륙선(착륙 다리·패드, 엔진, 승무원실, 사다리, 그리블, 데칼). 17,618 삼각형, 노드 `Hull`·`Canopy`·`Windows`·`Lights`·`NavLight_Port`·`NavLight_Starboard`·`Beacon`.
  - 구운 albedo·normal 2048², orm·emission 1024²(VRAM 압축), 메시 LOD는 가져올 때 만든다. 크기가 예전 CC0 `crew_lander.glb`와 같아(±3.85 m, 높이 6.35 m) 대피·빛기둥·충돌이 그대로다.
- **시장 소품**(`gen_v42_market.py`): `stall`·`crate_stack`·`fruit_basket`·`holo_sign`을 같은 이름·크기·원점·발자국으로 다시 만들었다(846~6,452 삼각형). 가판대는 시장이 재질별 단색으로 칠하므로(`Cloth*`·`Glow*`) 디테일이 기하에 있고, 나머지는 512² 텍스처를 쓴다.
- **상점 시설**(`NovaTerra.SHOPS`, `_place_shop`): `mission_board`(엘레나 뒤), `workshop`(빅터 뒤), `specimen_lab`(분석 드론 아래). 군중 길에서 0.8 m 넘게 떨어져 있다.
- **텍스처 압축**: GLB에서 뽑힌 텍스처는 `tools/blender/vram_textures.py`가 `.import`를 `compress/mode=2`·밉맵으로 바꾼다.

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
- **하늘**(`shaders/sky.gdshader`, `SkyWeather`): 날씨별 3단 그라데이션, 해 원반·후광(`sun_disc`, `sun_size`, `sun_halo`), 별·성운·오로라·고리, 천체 배열 최대 4개(달·가스 행성·**격자 위성**: 빛 방향으로 위상, 고리. v4.1까지 3개, v4.2 지도는 §5.v42c), 두 번째 태양, 블랙홀(그림자·강착원반·별빛 굴절), 은하 띠, **펄서**(회전하는 두 빛줄기, 루멘). 하늘 균일변수는 15 Hz로 갱신(방사 조도 맵 갱신 비용).
- **지형**(`shaders/terrain.gdshader`, v3.2):
  - 재질: `tools/terrain/make_ground_textures.py`(numpy)가 만든 5가지 타일(모래·흙/이끼·자갈·암석·눈, 1024², RGBA = 노멀 xy·높이·알베도). 무손실 `Texture2DArray`(`assets/terrain/ground_materials.png`)로 쓴다.
  - 섞기: 바닥 역할 4개(기본·고지대·해안·눈)를 고도·해안 거리·바이옴·경사로 가중하고, 가장 센 둘만 표본해 재질 높이로 섞는다(셋째 가중치를 먼저 빼 경계가 튀지 않음). 비탈 암석은 위에 삼면 투영으로 얹는다.
  - 무늬 크기: 가까이 2 m, 멀리 23 m 주기를 거리로 섞는다.
  - 표면: 재질 노멀을 월드 공간에서 섞어 `NORMAL`에 쓴다(지형 메시에 탄젠트가 없음). 수면 위 0~1.5 m는 젖은 해안, `snow_amount`로 고지대 눈, 정점 색의 AO로 골짜기를 어둡게 한다. 바이옴 경계는 흔들어 읽어 계단 무늬를 없앤다.
  - 그대로 둔 것: 조석 고정 행성의 낮/밤 띠(`side_dir`은 구운 해 방위)와 바이옴 강조.
  - 저품질: 재질 한 번 표본, 노멀·삼면 투영 없음.
- **재질 데이터**(`GroundLook`): 행성 `ground.materials`(역할 순서 [기본, 고지대, 해안, 비탈], 별칭 dust/moss/ice/grit/ash)와 `ground.snow`(0~1, 없으면 맑은 날 기온으로 추정)를 읽어 균일변수로 넘긴다.
- **주변광 차폐**(`TerrainAO`): 6 m 격자에서 8방향 지평각 평균(12 m·24 m). 첫 착륙 때 예산 안에서 줄 단위로 계산하고 행성별로 캐시한다. `TerrainChunks`가 두 LOD와 치마의 정점 색에 담는다. v4.2: 계산한 격자는 `user://cache/ao<버전>_<지도>_<높이 지문>.bin`에도 저장해 다음 세션은 읽기만 한다(같은 float, 지도가 바뀌면 지문이 달라 무시).
- **세션 캐시**(v4.2 §8): 마지막 지도의 지형 청크 메시(`TerrainChunks._kept`, 같은 지도에 다시 착륙하면 메시를 짓지 않고 재질만 바꿈 — 동굴에서 돌아올 때, 지도 하나만), 소품의 합친 모델 기하(`PropsScatter._geometry`, 행성마다 재질만 다름), 강 단면과 기슭 배치(`RiverSystem.cached_sections`/`cached_bank_plan`, 지도·강·높이·시드가 키), 물결·거품·갈대 텍스처(`Warmup.load_shared`), 포획 분해 효과의 스프라이트(색마다 하나). 같은 지도에 다시 착륙하면 다시 계산하지 않는다.
- **지면 덮개**(`GroundCover` + `ground_cover.gdshader`, 높음 품질만):
  - 덮개 종류(풀·이끼·잔돌·결정·금속 부스러기)마다 MultiMesh 하나. 플레이어 45 m 안의 9 m 셀을 가까운 것부터 프레임당 1.5 ms 안에서 다시 깐다.
  - 끝 12 m에서 작아지고, 바람(`sky.weather`)에 흔들린다.
  - 피하는 곳: 물·강·바다·호수·분화구·동굴(입구 24 m)·재해 구역·급경사·탐사정 16 m·노바 테라 도시 원(r 130). 식물은 해안·조석 띠·눈 덮인 고지대도 피한다.
- **물·강**(`water.gdshader`, `river.gdshader`): 강 종류별 색·흐름.
  - v4.1 `river.gdshader`: 블렌더로 구운 물결 노멀(`water_normal.png`, 3단 물결 합)과 거품(`water_foam.png`) 2층을 흐름 방향으로 다른 속도로 흘려 교차 위상으로 섞는다. 프레넬로 하늘색(`SkyWeather`, 0.5초마다)을 반사하고, 얕은 곳은 알파로 바닥이 비친다. 거품은 물가·본류 경계·급류·여울·해일에 생긴다. 메탄(서리)·플라즈마(맥동)·흑수(병든 초록 반짝임)·산(황록 거품)은 성격을 지킨다. 낮음 품질은 노멀 1번·거품 1번 표본.
- **나무**(v4.1, `tools/blender/gen_v41_trees.py`):
  - 재귀 분기(줄기 → 큰 가지 → 잔가지, 휘며 가늘어지는 관, 뿌리 퍼짐·판근)와 구운 껍질 텍스처(`bark_*`, 버섯은 `stalk_*`), 잎 아틀라스(`leaf_atlas.png`, 알파 컷 카드). 모델마다 Bark·Leaves·Glow 노드.
  - 정점 색: R = AO, G = 흔들림 가중치(밑동 0 → 잎 1), B = 가지 위상, A = 행성 식물색 틴트 양.
  - 변종: 정글 `alien_tree_jungle`·`_b`·`_c`(약 3.9~5k 삼각형), 버섯 `alien_tree_mushroom`·`_b`, 고사리 덤불 `fern_bush`(버던트·노바 테라·탈라시아, 충돌 없음). 원경은 `*_lod.glb`(약 0.4~0.9k).
  - `tree_sway.gdshader`(껍질·갓·발광)와 `tree_sway_leaf.gdshader`(양면, 알파 컷), 공통 `tree_sway.gdshaderinc`: 흔들림 가중치² × 월드 위상, 지나가는 돌풍, 잎 떨림. 바람 세기는 날씨를 따른다.
  - 흩뿌리기: 변종과 고사리는 각자 시드를 둔 별도 RNG를 쓴다(소품 배치 흐름에 영향 없음). 강이 있는 행성에서는 강과 그 가장자리를 피하므로(v4.1) 배치가 v4.0과 다르다. 상세 모델 거리 높음 150 m·낮음 60 m(인스턴스마다 메인 카메라 거리로 상세/LOD 선택).
- **조명**(`lighting.gd`): 빛기둥(탐사정·동굴·코어), 생물 림라이트, 발광 맥동, 렌즈 플레어(`lens_flare.gd`, 해 세기 0.55 미만이면 꺼짐), 후처리(`postfx.gdshader`: 비네트·색수차·보정·피격 테두리).
- **품질 단계**: '높음'과 '낮음'(휴대폰 기본). 낮음은 3D 해상도 0.75배, 그림자·후처리·플레어·먼지·하늘 효과를 끄고, 안개 1.8배·그리기 거리 1,000 m(높음 1,400 m), 시장 군중 30명, 소품 밀도를 줄인다.
- **생물**(`creature.gd`): 보통 240 m까지 보이고 260 m까지 움직임, 거대 생물(크기 3 이상: 거신·공허해파리)은 600 m까지.
- **장비 연출**(`player/tool_fx.gd`, `ToolFX`, v3.2):
  - 레이저: 카메라를 향한 띠 두 겹(중심·빛, `laser_beam.gdshader`), 발사구·피격점 섬광, 불꽃 입자, 4초 동안 불씨에서 그을음으로 식는 자국(생물에 맞으면 따라감). 빛줄기는 처음 닿는 땅·바위에서 멈춘다.
  - 포획: 진행도에 따라 조여드는 청록 육각 격자 구체(`capture_field.gdshader`, 저항 중이면 장미색으로 깜박임)와 나선 입자. 성공하면 `ToolFX.dissolve()`로 생물이 입자가 되어 장치로 빨려 든다.
  - 스캐너: 청록 마디 원뿔(대상을 스캔할 때만).
  - 저품질: 입자 수를 줄인다.
- **워프 화면**(`warp.gd`, v3.2 → v4.1):
  - 단계: 충전(최대 1초·30%) → 도약 → 도착(30%). UI: 경로 카드(출발 → 도착, 성계, 거리 = 두 행성 `dist_ly`의 차, 남은 시간), 목적지 카드(중력·대기·호흡·위험·추천 장비), 단계 판, 3묶음 마디 막대, 건너뛰기 버튼.
  - Enter·Space·탭: 도착 0.6초 전으로 건너뛴다. 처음 0.15초의 입력은 무시하고, 0.3초 뒤 다시 누르면 바로 착륙한다. 장면은 한 번만 바뀐다.
  - **함선**(v4.1): 블렌더로 만든 독자 디자인 탐사 순양함 `assets/models/ship/arcadia.glb`(`tools/blender/gen_v41_ship.py`, 약 24.5 m, 51,756 삼각형, Cycles로 구운 albedo·normal 2048², orm·emission 1024², 모두 VRAM 압축 — 영상 메모리 약 6.7 MB, 전에는 64 MB). 노드: `Hull`·`Canopy`·`Windows`·`CoilRing_0..5`(꼬리 → 기수, 양쪽 나셀 함께)·`Engine_L/R`·`Thruster_FL/FR/RL/RR`·`NavLight_*`. 아크 착지점 398개는 `arcadia_anchors.json`. 높음 품질은 함선 장면을 세션 동안 한 번만 불러 두고(종료 때 놓아 줌), 낮음 품질(휴대폰)은 워프마다 불렀다가 워프 장면과 함께 놓아 준다.
  - **충전**: 코일 고리가 꼬리부터 차례로 섬광과 함께 켜지고 엔진이 출력을 올린다. 선체 위를 기는 전기 아크(약 0.07초마다 다시 만드는 갈래 띠), 드라이브로 빨려 드는 입자, 프레넬 일렁임 워프 버블, 항법등 점멸, 출발 행성. 카메라는 좌현 측면에서 추격 시점으로 돈다.
  - **도약**: 섬광, 충격파 고리 2개, 렌즈 플레어. `warp_tunnel.gdshader`(별빛 줄 3겹·성운 구름·청색 편이·색 번짐·빛 고리). 선체 위로 흐르는 터널 빛, 엔진 궤적 리본, 카메라 롤.
  - **도착**: 출구 섬광과 바깥으로 흩어지는 줄무늬, 역추진 플룸과 분사 입자, 셰이더 행성(구름층·대기 산란 테두리·일출 띠·밤 쪽 발광 바다·항성 플레어), 우현 영웅 숏.
  - 짧은 비행(같은 행성 지역 이동): 코일 절반, 아크·버블·궤적 없음, 행성은 아래 수평선.
  - 셰이더: `warp_bubble/arc/trail/exhaust/shock/planet/atmo/sky/hull`. 워프 장면만 필믹 톤매핑과 additive 글로.
  - 낮음 품질: 입자를 줄이고 아크·버블·궤적·선체 오버레이·글로·그림자를 끈다(드로 콜 45~56, 삼각형 약 55k).
- **군중**(`crowd.gd`, v4; v4.2의 할 일은 §4.v42e, 실사풍 모델은 §5.v42d):
  - 시민 7종은 6.3~6.9등신(`tools/blender/charkit.py` + `gen_v4_characters.py`, 3,000~3,500 삼각형)이다.
  - 부위: Body·Head·Thigh·Shin·UpperArm·Forearm(+Tail).
  - 부위마다 한 표면으로 합친 MultiMesh와 `crowd.gdshader`로 그린다. 정점 색 알파가 재질 종류이고, 사람마다 피부·옷·머리 색은 인스턴스 데이터로 넘긴다(60명 약 73 드로 콜, 프레임당 약 1 ms).
  - 걷기: CPU 걷기 주기(무릎 굽힘, 발 들기, 두 마디 팔 흔들기, 고개 끄덕임). 발이 땅에 닿게 몸을 내린다., 사람마다 둥근 모서리의 오프셋 루프를 걷고, 앞에 플레이어가 있으면 옆으로 비켜 지나간 뒤 제 길로 돌아오며, 120 m 밖에서는 갱신을 멈춘다.

### 5.v42a 지층·바위·나무 LOD (v4.2)
- **지층**(`terrain.gdshader`의 `strata_col`): 경사 0.24~0.5부터 절벽에 약 7.3 m 두께의 지층을 그린다(세 색 `strata_a/b/c`, 얇은 엽층, 어두운 이음). 색은 `GroundLook.strata_colors`(행성 `ground.strata`, 없으면 암석 색에서 만듦). 텍스처를 더 읽지 않아 낮음 품질도 같다.
- **바위**(`tools/blender/gen_v42_rocks.py`): 아이코스피어를 큰 파단면 7~11개와 작은 깨진 면으로 깎고 층리 홈·빗물 골을 새긴 조각을 줄였다(가까운 모델 약 1.3k~1.7k, LOD 약 200 삼각형). 노멀·AO는 1024² 아틀라스(`textures/rocks/`), 정점 색 RGBA = AO·이끼·먼지·지층.
  - 모델: `rock_a/b/c`와 변종 `_2`·`_3`(각 `*_lod`), `stepping_stone`(+`_2`·`_3`), `boulder`, `basalt_columns`, 동굴 `cave_pillar`·`cave_stalactites`. 이름과 크기는 예전과 같다.
- **재질**: `ModelLib.tinted`는 이름이 `RockBaked`로 시작하는 재질에 `RockLook.material()`(`shaders/rock.gdshader`)을 준다. 행성 바위 색에 이끼(`MOSS`)·먼지를 얹고, 높음 품질은 지형 암석 텍스처로 가까운 결을 더한다.
- **흩뿌리기**(`PropsScatter`): 변종은 `ROCK_VARIANTS`를 자기 RNG로 골라 배치가 그대로다. 높음은 `ROCK_NEAR`(70 m) 안이 상세 모델, 낮음은 LOD만.
- **LOD 디더(N3)**: 나무(`tree_sway.gdshaderinc`)와 바위는 `LOD_BAND`(10 m) 띠에서 두 모델을 화면 디더(`lod_dropped`)로 섞어 튀지 않는다. 나무 부위는 한 메시로 합쳤고, 낮음 품질은 384 m 구역과 LOD 나무만 쓴다(베르단트 낮음 소품 노드 333개 이하).
- **N8**: 배치 값을 다 뽑은 뒤 강을 검사해, 강 밖 소품은 v4.0 자리로 돌아왔다.

### 5.v42b 생물 모델 (v4.2)
- **원형 27개 다시 만듦**: `gen_creatures.py`(15)와 `gen_v4_lyra.py`(12)의 일반 원형을 `tools/blender/creature_kit.py`로 다시 만들었다(거대 생물 3종은 따로). 새 원형 9개(§4.v42d)도 같은 키트다.
- **키트**: 메타볼·로프트 관·회전체·막 날개·눈·뿔·다리 같은 매끈한 유기 조각으로 부위(`Part`)를 만든다. `finish()`가 부위를 한 아틀라스(512² 또는 1024²)에 펴서 albedo·노멀을 Cycles로 굽고(VRAM 압축 `.import`), AO를 정점 색에 굽고, `creature_<이름>.glb`와 먼 모델 `_lod.glb`(몸 하나로 합침, 날개만 따로, 이미지 없음)를 쓴다.
- **예산**: 가까운 모델 3.8k~7.4k 삼각형(테스트 2.5k~8k), 먼 모델 약 1.4k(1.5k 이하). 애니메이션 노드 `Head`·`Wing_L/R`·`Leg_0..n`·`Pulse`와 피벗은 그대로다.
- **재질**(`CreatureLook`): `ModelLib.tinted` 규칙(`Skin*` 종 색, `Glow*` 발광색) 위에 구운 albedo·노멀과 정점 AO를 쓴다. 발광 부위는 아틀라스를 방출 텍스처로 곱한다. 같은 종은 재질을 함께 쓰고, 먼 모델은 가까운 모델의 아틀라스를 빌린다(`atlas_of`).
- **전환**: `Creature.LOD_NEAR`(32 m, 큰 종은 크기 ÷ 1.5배, 낮음 20 m) 밖은 먼 모델. 거대 종(리바이어던·공허해파리)은 600 m까지 전체 모델.

### 5.v42c 하늘과 행성 (v4.2)
- **굽기**(`tools/blender/gen_v42_sky.py`): 블렌더 셰이더 노드를 Cycles로 굽고 numpy로 색을 입힌다(고정 시드, 모두 VRAM 압축).
  - `textures/sky/`: 천체 지도 `body_<이름>.png` 14장(1024×512: 가스 행성 6·위성 7·격자 1, A = 높이 또는 발광), 고리 `rings.png`(4종), 성계 밤하늘 `pano_boreas/corvus/lyra.png`(2048×1024, 낮음 `_low` 1024×512), 구름 `clouds.png`(1024², 낮음 512²).
  - `textures/planets/`: 행성 지도 `globe_<행성>.png` 14장(1024×512, A = 액체·발광 마스크)과 공용 `globe_clouds.png`.
- **하늘 셰이더**(`sky.gdshader`, `SkyWeather`): 천체 최대 4개(`MAX_BODIES`), 행성마다 2~4개가 지도(`map`)를 입는다. 천체는 빛 받는 공이다: 밤낮 경계, 범프, 밤 쪽 발광, 대기 테두리, 자전(`spin`), 고리와 고리 그림자. 밤에는 `star_dir`이 지평선 아래 해 쪽에서 비춘다.
  - 파노라마는 밤에 보이고 낮에는 `pano_day`만큼, 비·안개가 가린다. 구름층(적운·권운)은 날씨가 양과 색을 정한다.
  - 낮음 품질: 작은 파노라마·구름, 범프 없음, 구름 표본 하나.
- **우주에서 본 행성**(`data/globes.gd`): 워프 행성(`warp.gd` + `warp_planet.gdshader`)이 지도를 돌리고 구름층·그 그림자·액체 반짝임·밤 쪽 발광을 그린다(조석 고정 행성은 낮 쪽이 해를 봄). 행성 아이콘도 `game/tools/planet_icons.gd`가 같은 지도로 다시 렌더한다.

### 5.v42d 실사풍 도시 캐릭터 (v4.2)
- **모델**(`tools/blender/filmkit.py` + `gen_v42_film_characters.py`, 시민 7종):
  - `citizen_<종류>_film.glb`: 스킨드 메시 하나(뼈 = 군중 부위 이름 + 숨쉬기·눈·눈꺼풀·발·옷자락·꼬리·귀·머리카락 뼈)와 머리카락·털·속눈썹 카드. 10.5k~18.0k 삼각형(예산 20k).
  - `citizen_<종류>.glb`(중간 LOD, 약 4.8k, 예산 5k), `citizen_<종류>_lod.glb`(먼 LOD, 1.4k 안팎, 예산 1.5k).
  - 7.5등신 몸과 깎은 머리의 고해상 사본에서 노멀·AO·G-버퍼를 굽고, numpy가 피부(모공·홍조·주근깨)·옷감(직조·솔기·먼지·바느질)·가죽·금속·눈 결을 합성한다.
- **텍스처**: 종류마다(엘레나·빅터 포함) albedo 1024²·normal 1024²·ORM 512²(`textures/citizens/`)와 가닥 아틀라스 `strands.png`(512²). VRAM 압축(S3TC·ETC2). 모두 19.8 MB(예산 24 MB).
- **그리기**(`crowd.gd`, 높음): 카메라 `SKIN_NEAR`(20 m) 안 최대 `SKIN_MAX`(12)명은 스킨드다. 부위 자세를 같은 이름의 뼈에 옮기고, 숨쉬기·깜박임·시선·골반 흔들림·뒤꿈치 딛기·옷자락·꼬리·귀 흔들림을 더한다.
  - 2차 동작은 `SKIN_FADE`(15 m)부터 사라져 MultiMesh가 같은 자세를 이어받는다(전환 차이 1 cm 이하). 그 밖은 `LOD_NEAR`(25 m)까지 중간 모델, 더 멀면 먼 모델.
  - 45 m 안에서 몸과 두 발 밑에 접촉 그림자(`crowd_contact.gdshader`).
- **셰이더**: `crowd_film.gdshaderinc`(MultiMesh `crowd_film.gdshader`, 스킨드·NPC `crowd_film_skin.gdshader`)는 T5의 분류·팔레트 규칙 위에 피부 wrap 조명과 가장자리 투과광(가짜 SSS), 천 쉰, GGX 반사광을 쓴다. albedo의 sRGB는 셰이더에서 직접 푼다(일부 GL·WebGL 경로가 압축 sRGB를 그대로 읽어 어두운 부위가 하얗게 떴다). `crowd_card.gdshader`는 가닥 카드(alpha scissor, Kajiya-Kay 반사광).
- **낮음 품질**: 스킨드·텍스처·노멀맵 없이 먼 모델과 T5 `crowd.gdshader`.
- **NPC**(`world/city_npc.gd`, `CityNpc`): 엘레나(`city_elena.glb`, 17,685 삼각형)와 빅터(`city_victor.glb`, 18,396)는 같은 키트의 스킨드 모델이다. 숨쉬고, 깜박이고, `LOOK_RANGE`(6 m) 안의 플레이어를 보고, 손짓한다. 상호작용 위치·이름표·대피는 그대로다.
- **프레임 비용**(`test_film_citizens_v42`가 출력, 헤드리스, 이 문서를 쓸 때 잰 값): 높음 1.81 ms 대 T5 1.22 ms(+0.59 ms, 예산 +1 ms, 스킨드 12명), 낮음 0.46 ms 대 0.45 ms.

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

### 7.v42a 교육 카드 (v4.2)
- **자리**(`HUD.card_span`): 과학 노트와 그림 카드는 화면 위쪽의 작은 카드 하나다. 넓음은 왼쪽 열과 레이더 사이 가운데(폭은 화면 절반 이하), 나침반 아래 `CARD_TOP`(70 px)부터, 재해 띠가 있으면 그 밑. 4:3은 두 판 사이, 세로는 맨 위에 거의 전체 폭.
- **모양**: 한 줄에 태그·제목(넘치면 "…")·"닫기 E" 버튼, 본문은 `CARD_LINES`(4줄, 좁은 카드 6줄)까지. 그림 카드는 148×96 그림 옆에 글.
- **시간**: `NOTE_SEC`(10초) 뒤 닫힌다(`tick_cards`가 매 프레임 셈). 새 노트는 10초를 새로 시작한다. v4.1은 노트 12초·그림 카드 8초였다.
- **상호작용 키**: `PlanetWorld.interact()`(E, 터치 '상호')가 먼저 `HUD.close_note_by_interact()`를 부른다. 카드가 떠 있으면 닫고 true를 돌려주며, 그 입력은 다른 상호작용에 쓰이지 않는다.
- 닫히면 기다리던 카드가 이어서 뜬다. 렌즈 퀴즈 알림은 카드 아래에 쌓인다.

### 7.v42b 위협 표시 (v4.2)
- `HUD.update_threat`가 10 Hz로 `THREAT_R`(60 m) 안의 호전 생물 가운데 가장 급한 것을 고른다(공격 중 > 경고·추격, 같으면 가까운 것; `Creature.threat_level()`).
- **`ThreatMark`**: 조준선 둘레 96 px 원 위의 화살표가 그 생물 쪽을 가리키고 "이름 · 경고/공격 N m"를 쓴다(도감에 없으면 "미확인 생체 신호"). 경고·추격은 호박색, 공격은 장미색으로 깜박인다.
- **`AttackEdge`**: 공격 예고 동안 화면 가장자리가 주황빛 빨강으로 빛나고, 타격이 가까울수록 밝고 빠르게 맥동한다(그라데이션 사각형 4개, 셰이더 패스 없음).

### 7.v42c 초상화 (v4.2)
- 주인공 6명과 조연 4명(`npc_victor`·`npc_hana`·`npc_archivist`·`npc_lyra_analyst`)의 초상화(`assets/portraits/<id>.png`, 512² RGBA, 투명 배경)는 Cycles로 렌더한 사실적 흉상이다(`tools/blender/gen_v42_portraits.py`, 고정 시드). 사람·옷·색은 v4 모델과 같다. 타이틀 역할 카드·대화·결말 화면이 쓴다.
- 렌더 전용 키트(게임으로 내보내지 않음): `sdfkit.py`(numpy 부호 거리 조각, surface-nets 메싱), `portraitkit.py`(해부학적 머리 `Head`와 메시), `portraitlook.py`(SSS 피부·굴절 각막 눈·천·금속 재질, 3점 조명과 피사계 심도의 스튜디오), `portraithair.py`(머리와 충돌하는 가닥 머리카락, 눈썹·속눈썹·수염·털).

## 7.v4 스토리 모드 (v4)
- **타이틀 모드**: 스토리 모드 / 자유 탐사. 저장 칸 2개: 자유는 `save.json`, 스토리는 `save_story.json`. 옛 저장은 자유 칸이 된다.
- **주인공 6명**(직업):
  - 서윤하(생물학자), 바레크 오(상인), 미르 안(개척자), 도하 킴(정비사), 카야 렌(경호원), 이오 바스(고고학자).
  - 조연: 빅터 정비장, 하나, 아키비스트, 리안(리라 신호 분석관).
  - 모델과 초상화는 `data/characters.gd`, `assets/portraits/`에 있다.
- **데이터**: `data/story/common.gd`(공통 줄기·인물) + 직업별 파일. 장면마다 조건, 대사, 선택지(신뢰·결말 변수), 보상, 다음 장면을 가진다.
- **시스템**(`scripts/story/`):
  - `StoryCond`: 게임 상태를 실행 중에 읽어 조건을 판정한다.
  - `StoryBook`: 장면을 합치고 저장을 정리한다.
  - `StoryCheck`: 모든 직업이 결말까지 갈 수 있는지 검사한다.
  - `StoryDirector`(`Story` 오토로드 안): 재해·메뉴·위기가 없을 때만 장면을 띄운다. 조건이 읽는 상태 전체의 내용 해시(`state_signature`)가 그대로면 장면 그래프를 다시 돌지 않는다(v4.1; 한 번 도는 중 상태가 바뀌면 최대 4회 다시 돈다). v4.2(N4)는 값이 바뀐 상태 키를 읽는 장면만 다시 본다(§4.v42a).
  - 등장인물 목록은 `data/story/common.gd` 한 곳에서 정의하고, `data/characters.gd`는 그로부터 HEROES/NPCS를 만들며 초상화 정보(`LOOKS`)만 따로 가진다(v4.1).
- **화면**:
  - `DialoguePanel`: 초상화 또는 이니셜 원, 1~3·Enter로 고른다. 열린 동안 월드 노드를 멈춘다.
  - `StoryEnding`: 스틸 2장 + 초상화 + 결말 글 → 제작진 화면.
- **결말**: 데이터가 여는 마지막 관문(닉스-0 리라 성소)을 지나면 직업별 결말이 나온다(선택 변수로 2갈래).
  - 결말 문단은 문자열이거나 `{"done": 장면, "text": …, "else": …}`이다(`StoryBook.branch_text`). 대사 줄의 조건에도 `done`/`not_done`을 쓸 수 있다(`StoryBook.gate_ok`). 그래서 결말은 플레이어가 실제로 한 일만 말한다. 예: 상인의 빚 상환, 생물학자의 리라 표본.
- **타이틀 역할 카드**: 주인공 초상화(`assets/portraits/<역할>.png`)를 보여 준다.

## 8. 저장
- `user://save.json`(웹은 IndexedDB). 형식 버전 3. 불러올 때 모든 값을 검사한다: 알 수 없는 id는 버림, 숫자가 아니면 기본값, v2 장 id(`ch2_core1`…)는 새 id로 이전.
- 저장하지 않는 것: `run_seed`, `run_times`, `forced_time`, `puzzle_tries`(실행마다 새로움).
- 소리 설정(v4.1): `user://settings.json`(`GameState.settings_path()`)에 따로 두어 스토리·자유 두 칸이 함께 쓴다. 바꿀 때마다 바로 저장하고, 파일이 없으면 옛 저장의 `audio`를 한 번 옮긴다(저장 칸에도 사본이 남는다).

## 9. 에셋 파이프라인
| 도구 | 결과 |
|---|---|
| `tools/blender/*.py` (bpy 5.3, 헤드리스) | 소품·생물·동굴 키트·v3 모델(`gen_v3_assets.py`, 동물형 시민은 `animalfolk` 묶음)·아이콘(Cycles)·인트로 스틸 |
| `game/tools/model_shot.gd` | 모델 미리보기(여러 glb를 나란히 렌더) |
| `tools/terrain/make_layout.py` · `bake_planets.py` (numpy) | 레이아웃 JSON, 높이·바이옴·지도 베이킹 |
| `tools/audio/synth.py` (numpy·scipy·ffmpeg) | 효과음·환경음·음악 합성(`.ogg`, 44.1 kHz, §5.1), pytest `tools/audio/test_synth.py` |
| `game/tools/fx_shot.gd` | 워프·레이저·포획·스캔 연출 스크린샷(`FX_QUALITY=low`). `ship <out> <yaw> <pitch> <dist>`는 함선 스튜디오 렌더, `FX_STATS=1`은 드로 콜·삼각형 출력(v4.1) |
| `tools/blender/gen_v41_lava.py` · `gen_v41_water.py` · `gen_v41_trees.py` · `gen_v41_ship.py` | v4.1 용암 텍스처, 물결·거품 텍스처와 기슭 돌·갈대, 나무·고사리와 껍질·잎 텍스처, 워프 함선(고정 시드, 다시 돌려도 같음) |
| `tools/terrain/auto_ramps.py` | 함정 웅덩이 판정과 탈출 경사로 찾기(`check`/`find`, 결과 `auto_ramps.json`) |
| `tools/terrain/landforms.py` | v4.2 지형 형태 배치(`make_layout.py`·`make_regions.py`가 부름, §4.v42b), pytest `test_landforms.py` |
| `tools/blender/gen_v42_portraits.py` (+ `sdfkit.py`·`portraitkit.py`·`portraitlook.py`·`portraithair.py`) | v4.2 초상화 10장, 512² RGBA(§7.v42c) |
| `tools/blender/gen_v42_lander.py` · `gen_v42_market.py` | 탐사정 `ship/lander.glb`, 시장 소품과 상점 시설 `market/*.glb`(§4.v42f) |
| `tools/blender/vram_textures.py` | Godot가 GLB에서 뽑은 텍스처의 `.import`를 VRAM 압축·밉맵으로 바꿈(가져오기 → 이 스크립트 → 다시 가져오기) |
| `tools/blender/gen_v42_rocks.py` | 바위·징검돌·굴러떨어지는 바위·주상절리·동굴 바위와 노멀·AO 아틀라스(§5.v42a) |
| `tools/blender/creature_kit.py` (`gen_creatures.py`·`gen_v4_lyra.py`·`gen_v42_species.py`) | 생물 원형 36개의 모델·먼 모델·아틀라스(§5.v42b, 새 원형 §4.v42d) |
| `tools/blender/gen_v42_sky.py` | 하늘 천체·고리·밤하늘 파노라마·구름·행성 지도(§5.v42c). 그다음 `game/tools/planet_icons.gd`로 아이콘을 다시 렌더 |
| `tools/blender/filmkit.py` + `gen_v42_film_characters.py` | 실사풍 시민 7종(스킨드·중간·먼 모델)·엘레나·빅터·텍스처(§5.v42d). `charkit.py`·`gen_v4_characters.py`(시민 옷) 다음에 돌린다 |
| `game/tools/creature_sheet.gd` · `creature_world_shot.gd` | 생물 원형 모델 판(게임과 같은 색·빛), 행성 안에서 생물 근접 샷 |
| `game/tools/t6_shot.gd` | `under`(물속 화면과 수중 생물, `UNDER_OFF=1`은 v4.1 모습) · `hostile`(호전 생물의 공격 예고와 HUD) 샷 |
| `game/tools/crowd_shot.gd` · `film_shot.gd` | 시장 군중 샷, 도시 캐릭터 샷(`faces`·`bodies`·`npcs`·`crowd`, 품질·시간대) |
| `tools/web_shot.mjs` | 웹 빌드 스크린샷(`node tools/web_shot.mjs "<쿼리>" out.png [대기ms]`) |
| `tools/assets/fetch_3dassets.py` | 3dassets.dev CC0 모델 내려받기·변환(거점 도시) |
| `tools/font/subset_font.py` | 게임 글자에 맞춘 Pretendard 서브셋 |
| `web/` (Vite) | 웹 로딩 셸(WebGL2 GLSL 성운 + Canvas2D) → `game/web_shell.html` |

## 10. 테스트
- **Godot 헤드리스**: `tools/godot.sh --headless --path game -s res://tests/run_tests.gd [-- 파일[::메서드]]`. 엔진 오류는 실패(`expect_error`는 더미 렌더러 잡음에만). 러너가 `run_seed`를 1234로 고정한다. `fake_world.gd`는 플레이어·높이장만 있는 작은 월드.
- **v4.2 테스트**(`game/tests/test_*_v42.gd`):
  - `test_minors_v42`: 교육 카드(10초, 상호작용 키, 위쪽 자리)와 N1·N2·N4·N5·N6·N7·N9·N10·N11.
  - `test_assets_v42`: 초상화, 탐사정 노드·삼각형·크기·압축, 시장 소품의 크기, 상점과 군중 길.
  - `test_terrain_v42`: 지형 형태, 지층 색, 바위 변종·LOD, 모든 지도의 구조물 빈틈 0.15 m 이하, N3, N8.
  - `test_creature_models_v42`: 원형의 노드·삼각형·아틀라스·정점 AO·색 규칙·애니메이션·먼 모델 전환.
  - `test_species_v42`: 새 종의 도감·노트·퀴즈, 새 원형, 행성마다 호전 종, 수중 종.
  - `test_hostile_v42`: 경고 → 추격 → 예고 공격, 침 피하기, 레이저 위협, 물러남, 탐사정·동굴 안전, 포획, HUD 위협 표시.
  - `test_underwater_v42`: 수중 생물이 물 안에만 있음, 떼 간격, 성격, 수중 호전 종, 물속 화면, 물속 장비, 결정성, 잠수.
  - `test_crowd_v42`: 할 일(멈춤·순환 없음·바라봄·장애물 피함), 갱신 비용, LOD, 모델.
  - `test_film_citizens_v42`: 삼각형·VRAM 예산(값을 출력), 뼈 이름, 스킨드 세트, 전환 자세, 낮음 품질, 프레임 비용(출력), 결정성, 접촉 그림자, NPC.
  - `test_sky_v42`: 텍스처 압축, 천체 2~4개, 하늘 재질, 낮음 품질, 워프 행성, 아이콘.
  - `test_perf_v42`: 아래 성능 측정 항목.
- **pytest**: `python3 -m pytest tools/terrain tools/audio`(베이커·레이아웃·자동 경사로·지형 형태·소리 합성).
- **웹 스모크**(Playwright): `node tools/smoke_test.mjs <dir>` — 로딩 셸, 인트로·타이틀, 행성 14곳, 동굴, 시장, 밤·노을(고정 시드), 아카데미(데스크톱·휴대폰), 휴대폰 화면, 셸 오류 카드. `--shell-only`는 셸만.
- 스크린샷: `tools/shot.gd`(행성·위치·시점·메뉴), `tools/ui_shot.gd`, `tools/gallery.gd`.
- **성능 측정**(v4.2 §8): `tools/perf_probe.sh load <행성들> <low|high> [반복] <out.jsonl>`(실제 렌더, 셰이더 캐시를 끄고 웹처럼 매번 컴파일), `... use <행성> <품질> <laser|capture|scanner|terminal|warp> <out.jsonl>`(첫 사용 프레임), `HEADLESS=1`은 CPU만. 웹은 `node tools/perf_web.mjs <out.jsonl> <행성들> <품질> [동작]`(`WEB_DIR`로 다른 빌드). 테스트 `test_perf_v42.gd`(캐시 적중, 단계 로딩, 워밍업 범위, 같은 월드, 낮음 품질).

## 11. 빌드·CI·릴리스
- `tools/build_web.sh`: 가져오기 → 웹 내보내기(`build/web/`). 로컬 실행 `python3 tools/serve_web.py`.
- GitHub Actions(`.github/workflows/web.yml`): 모든 푸시에서 Godot 테스트 → pytest → 웹 빌드 → 셸 스모크 → 아티팩트. `main`이면 GitHub Pages 배포와 **릴리스**(`tools/release.sh`: `VERSION`의 버전에 릴리스가 없으면 태그·릴리스 생성, 웹 빌드 zip 첨부, 노트는 `docs/releases/v<버전>.md`).

## 12. URL 디버그 파라미터
`?planet=<id>` `&skip_intro=1` `&cave=1` `&quality=low|high` `&role=<id>` `&terminal=<탭>` `&seed=<정수>` `&time=<dawn|morning|noon|afternoon|dusk|night>` `&pose=x,z,yaw,pitch` `&region=<id>` `&hud=0`(HUD 숨김, 스크린샷용) `&perf=<laser|capture|scanner|terminal|warp>`(v4.2: 착륙 뒤 그것을 처음 쓰고 프레임 시간을 `window.__exolens_perf_use`에 남김, `tools/perf_web.mjs`)

## 13. 확장 방법
- **행성**: `planets.gd`(`ALL`·`ORDER`) → `make_layout.py`의 `PLANETS` → 베이킹 → 생물·재해(선택). 시간을 고정하려면 `"times": ["fixed"]`.
- **성계**: `sectors.gd`의 `ORDER`/`ALL`(관문 지정). 장·코어 수·관문 화면이 따라온다.
- **재해**: `hazards.gd`에 행을 추가(공통 필드), 과학 노트와 퀴즈 훅(`hazard:<id>`).
- **퀴즈·개념**: `education.gd`(`CONCEPTS`, `QUIZ`, `HOOKS`). 수준별(초등·중등·고등)로 쓴다.
- **유적**: `world_layout.json`의 `ruins` 종류·개수(자리는 실행마다 정해짐).
