# EXO-LENS ARCADIA Godot 리마스터 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 원작 Three.js 단일 HTML 게임을 Godot 4.7.2 프로젝트로 다시 만들어 웹(WebGL 2)으로 내보내고, 쉬운 세계관·Blender 에셋·인트로 스틸 애니메이션·확장된 지형(강·동굴·과학 재해)을 넣는다.

**Architecture:** 지형은 Python(numpy)으로 오프라인 베이킹한 높이맵을 Godot가 청크 단위로 메시화한다. 배치 정보는 `game/data/world_layout.json` 하나가 베이커와 게임의 공통 원본이다. 3D 에셋은 Blender(bpy) 스크립트와 3dassets.dev CC0 모델, 게임 로직은 GDScript autoload(상태·이벤트·저장) + 씬 조합.

**Tech Stack:** Godot 4.7.2 (GDScript, Compatibility 렌더러, Web nothreads 템플릿) · Blender 5.3 bpy (`/root/tools/bpyenv`) · Python 3.13 + numpy · fonttools · ffmpeg(libvorbis) · Playwright/Chromium

**Spec:** `docs/superpowers/specs/2026-11-27-exolens-godot-remaster-design.md`

## Global Constraints
- Godot 4.7.2, `renderer/rendering_method="gl_compatibility"`, 웹 내보내기 `variant/thread_support=false` (COOP/COEP 헤더 불필요).
- 행성 지형: 1,536 m 정사각형, 높이맵 513×513(3 m 간격), float16 원시 바이너리 `game/assets/terrain/<planet>_h.bin`, 원점 = 맵 중앙, 좌표 범위 −768…+768.
- 청크 크기 64 m (16×16 청크). 프레임당 청크 생성 예산 ≈ 4 ms.
- UI 문자열은 한국어. 폰트는 Pretendard(OFL) 서브셋만. 이모지 사용 금지(웹 Godot에서 안 보임).
- 상태 바는 산소·슈트 2개. 모든 재해는 예고 → 대응 → 피해 순서, 예고 최소 5초.
- 행성 id: `novaterra, aether, verdant, solaris, pyro, glacies, architect` (원작과 동일).
- 생물 20종 id·수치는 원작 `SPECIES_DB` 그대로.
- 3dassets 모델은 CC0만, `game/assets/thirdparty/LICENSES.md`에 slug·URL·라이선스 기록.
- 빌드 결과물(`build/`)은 git에 커밋하지 않는다.
- 웹 성능: 드로우콜 300 이하, 그림자 거리 120 m, 동시 OmniLight 8개 이하.

## Review Focus
1. **강 한가운데서 스폰/로드** — 플레이어가 강 위에서 저장 후 다시 시작해도 물살에 맵 밖으로 밀려나지 않아야 한다 → Task 8에 `test_current_clamped_inside_world`.
2. **동굴 안에서 재해 이벤트 발생** — 지표 재해(플레어·산성비)는 동굴 안에서 피해를 주지 않아야 한다(동굴 = 대피처) → Task 9에 `test_shelter_blocks_surface_events`.
3. **산소 0과 슈트 0이 동시에** — 사망 처리 한 번만, 탐사정에서 부활하고 화물 일부 손실 → Task 5에 `test_single_death_event`.
4. **손상되었거나 예전 버전의 저장 파일** — 음수 CR, 모르는 생물 id, 잘린 JSON이어도 크래시 없이 무시하고 새 게임으로 → Task 5에 `test_load_sanitizes_bad_save`.
5. **모바일 화면(세로 390×844)** — HUD가 겹치지 않고 조이스틱·버튼이 터치 가능 → Task 15 스모크 테스트에서 모바일 뷰포트 스크린샷 확인.

---

## 파일 구조 (핵심만)
```
game/project.godot, export_presets.cfg
game/autoload/{game_state.gd, events.gd, save.gd, audio.gd}
game/data/{planets.gd, species.gd, roles.gd, quests.gd, items.gd, hazards.gd, science_notes.gd, world_layout.json}
game/scripts/world/{heightfield.gd, terrain_chunks.gd, water.gd, sky_weather.gd, props_scatter.gd, landing_pod.gd, planet_world.gd}
game/scripts/river/{river.gd, river_mesh.gd}
game/scripts/hazards/{hazard_zone.gd, hazard_event.gd, hazard_director.gd, effects.gd}
game/scripts/cave/{cave_generator.gd, cave_builder.gd}
game/scripts/creatures/{creature.gd, creature_spawner.gd}
game/scripts/player/{player.gd, tools.gd, touch_controls.gd}
game/scripts/ui/{hud.gd, minimap.gd, terminal.gd, world_map.gd, science_card.gd, title.gd, intro.gd}
game/scenes/{boot, intro, title, world, cave, warp}.tscn
game/shaders/{terrain.gdshader, river.gdshader, water.gdshader, sky.gdshader}
game/tests/{run_tests.gd, test_*.gd}
tools/terrain/{bake_planets.py, test_bake.py}
tools/blender/{common.py, gen_props.py, gen_creatures.py, gen_cave_kit.py, render_intro.py}
tools/assets/fetch_3dassets.py, tools/font/subset_font.py, tools/audio/synth.py
tools/{build_web.sh, serve_web.py, smoke_test.mjs}
.github/workflows/web.yml
```

---

### Task 1: Godot 프로젝트 골격 + 테스트 러너 + 한글 폰트

**Files:** Create `game/project.godot`, `game/export_presets.cfg`, `game/tests/run_tests.gd`, `game/tests/test_smoke.gd`, `tools/font/subset_font.py`, `game/assets/fonts/Pretendard-{Regular,Bold}.otf`, `game/ui/theme.tres`, `.gitignore`, `tools/godot.sh`

**Interfaces:**
- Produces: `tools/godot.sh <args>` (Godot 바이너리 래퍼). 테스트 규약: `game/tests/test_*.gd`는 `extends RefCounted`, `func test_xxx() -> void`, 실패는 `assert_true(cond, msg)` / `assert_eq(a, b, msg)` (러너가 주입하는 베이스 `TestCase`). 러너: `tools/godot.sh --headless --path game -s res://tests/run_tests.gd` → 마지막 줄 `TESTS PASSED n` 또는 `TESTS FAILED n`, 실패 시 종료코드 1.

- [ ] **Step 1:** `test_smoke.gd::test_runner_works` (assert_eq(1+1, 2)) 와 `test_font_has_hangul` (theme 기본 폰트가 '탐','렌','즈' 글리프 보유: `font.has_char(0xD0D0)`) 작성.
- [ ] **Step 2:** 러너 실행 → 러너 없음으로 실패 확인.
- [ ] **Step 3:** `run_tests.gd`(SceneTree 상속, `res://tests` 순회, test_ 메서드 호출), `subset_font.py`(fonttools: ASCII + 한글 KS X 1001 2,350자 + 게임 데이터 파일에 등장하는 모든 문자 + 기호 `·→←↑↓★●○■□▲△◆◇%°μ₂₃₄`), project.godot(compatibility, 기본 테마, 1280×720, stretch canvas_items/expand).
- [ ] **Step 4:** 러너 실행 → `TESTS PASSED 2`.
- [ ] **Step 5:** Commit `chore: scaffold Godot 4.7 project, test runner, Korean font`.

### Task 2: 게임 데이터 + world_layout.json

**Files:** Create `game/data/*.gd`, `game/data/world_layout.json`, `game/tests/test_data.gd`

**Interfaces:**
- Produces (모두 `class_name` 없는 const 스크립트, `preload`로 사용):
  - `Planets.ALL: Dictionary[String, Dictionary]` — 원작 필드 + `difficulty:int`, `order:int`, `sky:{top,mid,bot}`, `liquid:{name,color,emissive,kind}`, `river:{kind,name}`.
  - `Species.ALL: Array[Dictionary]` (원작 20종), `Species.by_id(id) -> Dictionary`.
  - `Roles.ALL` (6종, spec 2장 표 수치), `Items.MARKET`, `Items.UPGRADES` (위험 저항 장비 포함: `heat_coat, cold_heater, rad_shield, o2_tank_2, jet_boots, quantum_scan, stasis_amp, plasma_core`).
  - `Quests.CHAPTERS` (7장: `ch1_ready`, `ch2_aether` … `ch6_glacies`, `ch7_architect`), 각 `{id, title, speaker, transmission, desc, planet, scan_target, needs_core}`.
  - `Hazards.DEFS` — 재해 정의 `{id, name, planet, kind:"zone"|"event", channels:{o2,suit,push,visibility,hud}, warn_sec, active_sec, period_sec, resist_item, note_id}`.
  - `ScienceNotes.ALL` — `{id, title, body}` (spec 4.6 표 + 강 6종).
  - `world_layout.json` — 행성별 `{landing:[x,z], ocean:{c:[x,z], r}, lake:{c,r}, river:{points:[[x,z],...], width, depth, crossings:[[x,z,type]]}, cave:{entrance:[x,z], facing_deg}, craters:[...], hazard_zones:[{type, c:[x,z], r}], pois:[...] }`.
- [ ] **Step 1:** `test_data.gd`: `test_seven_planets`, `test_twenty_species_have_valid_planet`, `test_wild_planets_have_river_cave_and_two_hazards` (novaterra 제외 6행성: layout.river.points ≥ 4, cave.entrance 존재, `Hazards.DEFS`에서 planet 일치 ≥ 2), `test_quests_seven_chapters_ordered`, `test_every_hazard_has_science_note`, `test_layout_points_inside_world` (|x|,|z| ≤ 700).
- [ ] **Step 2:** 실패 확인 → **Step 3:** 데이터 작성(원작에서 이식 + spec 2·4.6 표) → **Step 4:** 통과 → **Step 5:** Commit `feat: port game data and world layout`.

### Task 3: 지형 베이커 (Python)

**Files:** Create `tools/terrain/bake_planets.py`, `tools/terrain/test_bake.py`; outputs `game/assets/terrain/<id>_h.bin`, `<id>_biome.png`, `<id>_probe.json`

**Interfaces:**
- Consumes: `world_layout.json`, `Planets`의 seed/수위(베이커는 `tools/terrain/planet_params.json`을 읽음 — Task 2에서 Godot 데이터와 같은 값으로 생성: `tools/godot.sh --headless --path game -s res://tools_export/export_params.gd`).
- Produces: `bake(planet_id) -> (H: float32[513,513], biome: uint8[513,513])`, 바이옴 id 표 `0 평원,1 해변,2 바다,3 호수,4 강,5 암석,6 고지,7 분화구,8 동굴입구,9 착륙지,10 특수`. probe json: 무작위 32점 `{x,z,h}` (Godot 쪽 검증용).
- [ ] **Step 1:** pytest: `test_deterministic`, `test_landing_flat` (착륙지 반경 20 m 높이 표준편차 < 0.5), `test_river_carved` (강 중심선 높이 ≤ 양쪽 둑(폭×1.5 거리) − 2.5 m, 수위 아래), `test_cave_entrance_flat`, `test_border_mountains` (|x| > 720 지점이 중앙 평균 + 20 m 이상).
- [ ] **Step 2:** 실패 → **Step 3:** 구현 (numpy fbm 노이즈 + 스탬프 + 열 침식 3패스 + 강 깎기 Catmull-Rom 샘플링) → **Step 4:** 통과, 7행성 베이크 → **Step 5:** Commit `feat: offline terrain baker`.

### Task 4: 지형 런타임 (높이필드 + 청크)

**Files:** Create `game/scripts/world/heightfield.gd`, `terrain_chunks.gd`, `game/shaders/terrain.gdshader`, `game/tests/test_terrain.gd`

**Interfaces:**
- Produces: `class_name HeightField` — `static func load_planet(id: String) -> HeightField`, `func height_at(x: float, z: float) -> float` (쌍선형), `func normal_at(x, z) -> Vector3`, `func biome_at(x, z) -> int`, `const SIZE := 1536.0`.
- `class_name TerrainChunks extends Node3D` — `func setup(hf: HeightField, material: Material)`, `func update_focus(pos: Vector3)`, `func is_ready_around(pos: Vector3) -> bool`, `signal chunk_built(cx, cz)`. 근거리(반경 3청크) 33×33 정점 + `HeightMapShape3D`, 원거리 9×9 정점.
- [ ] **Step 1:** `test_height_matches_probe` (각 행성 probe 32점 |Δ| < 0.05), `test_chunks_built_around_origin` (setup 후 `update_focus` 반복 → `is_ready_around(Vector3.ZERO)` true, 충돌 셰이프 49개).
- [ ] **Step 2–4:** 실패 → 구현 → 통과. **Step 5:** Commit `feat: chunked terrain runtime`.

### Task 5: 플레이어·상태·저장·HUD

**Files:** Create `game/autoload/{game_state,events,save}.gd`, `game/scripts/player/{player,touch_controls}.gd`, `game/scripts/ui/{hud,minimap}.gd`, `game/scenes/hud.tscn`, `game/tests/test_state.gd`

**Interfaces:**
- `GameState`: 필드 `role_id, credits, science, oxygen, suit, discovered:Dictionary, captured:Array, cores:Dictionary, visited:Dictionary, owned:Dictionary, quest_index:int, journal:Array, seen_notes:Dictionary, current_planet`. 메서드 `apply_damage(suit_dmg: float, o2_drain: float) -> void`, `has_item(id) -> bool`, `role() -> Dictionary`, `to_dict() -> Dictionary`, `from_dict(d: Dictionary) -> void` (값 검증·클램프), `core_count() -> int`.
- `Events` 시그널: `toast(text)`, `died(cause)`, `hazard_warning(id, seconds)`, `hazard_started(id)`, `hazard_ended(id)`, `science_note(note_id)`, `quest_changed()`, `planet_loaded(id)`, `interact_prompt(text)`.
- `Save`: `func save_game() -> void`, `func load_game() -> bool` (`from_dict` 검증 경유).
- `Player extends CharacterBody3D`: `move_speed=7.0`, 질주 ×1.6, 중력=행성 `gravityAccel`, `func push(v: Vector3)`(외력 누적), `var in_cave: bool`, `var external_gravity_scale := 1.0`.
- [ ] **Step 1:** `test_state.gd`: `test_roundtrip`, `test_load_sanitizes_bad_save` (credits=-50 → 0, 모르는 생물 id 제거, 문자열 숫자 무시), `test_single_death_event` (o2·suit 동시 0 → `died` 1회), `test_role_modifiers` (개척자 산소 소모 ×0.65).
- [ ] **Step 2–4:** 실패 → 구현(+HUD: 산소/슈트 바, 나침반, 레이더, 토스트, 경고 배너, 상호작용 프롬프트; 터치: 왼쪽 플로팅 조이스틱, 오른쪽 드래그 시점, 점프/사용/스캔 버튼) → 통과.
- [ ] **Step 5:** Commit `feat: player, game state, save, HUD`.

### Task 6: Blender 에셋 파이프라인 + 3dassets

**Files:** Create `tools/blender/{common,gen_props,gen_creatures,gen_cave_kit}.py`, `tools/assets/fetch_3dassets.py`; outputs `game/assets/models/**.glb`, `game/assets/thirdparty/*.glb`, `LICENSES.md`

**Interfaces:**
- Produces 모델(노드 이름 규약, Godot에서 `load()`):
  - props: `rock_{a,b,c}.glb`, `crystal_cluster.glb`, `alien_tree_{jungle,mushroom}.glb`, `cactus_prism.glb`, `obsidian_pillar.glb`, `ice_spire.glb`, `ruin_arch.glb`, `bridge_architect.glb`, `stepping_stone.glb`, `geyser_vent.glb`, `fumarole.glb`, `core_altar.glb`.
  - creatures: `creature_<archetype>.glb` 10종(archetype: `jelly, mantis, beetle, manta, flower, mushroom, cactus, worm, ooze, drake`), 애니메이션 대상 노드명 `Wing_L/Wing_R/Tail/Body`.
  - cave kit (방향 +Z = 출구, 1 셀 = 16 m): `cave_room.glb`, `cave_straight.glb`, `cave_corner.glb`, `cave_tee.glb`, `cave_cross.glb`, `cave_dead.glb`, `cave_sanctum.glb`. 각 파일에 `-colonly` 접미 충돌 메시.
  - 3dassets: `crew_lander`(18122), `cruiser_core`(19147), `colony_overview`(18148), `dome_hab`(18099), `cyl_hab`(18101), `radar_dome`(28476), `beacon`(18128), `rover_long`(18133), `astronaut_standing`(39245), `android`(38978), `quadcopter`(38997).
- [ ] **Step 1:** `game/tests/test_assets.gd::test_models_load` (위 목록 전부 `load()` 성공, PackedScene), `test_triangle_budget` (생물 ≤ 3,000 tri, props ≤ 2,500, cave 조각 ≤ 6,000).
- [ ] **Step 2:** 실패 → **Step 3:** bpy 스크립트 작성·실행 (`/root/tools/bpyenv/bin/python tools/blender/gen_props.py`), fetch 실행, `tools/godot.sh --headless --path game --import` → **Step 4:** 통과 → **Step 5:** Commit `feat: Blender-generated assets and CC0 models`.

### Task 7: 행성 월드 조립 (물·하늘·날씨·배치·생물·도구·탐사정)

**Files:** Create `game/scripts/world/{planet_world,water,sky_weather,props_scatter,landing_pod}.gd`, `game/scripts/creatures/{creature,creature_spawner}.gd`, `game/scripts/player/tools.gd`, `game/scenes/world.tscn`, `game/shaders/{water,sky}.gdshader`, `game/tests/test_world.gd`

**Interfaces:**
- `PlanetWorld extends Node3D`: `func load_planet(id: String) -> void` (async, `signal ready_to_play`), `var hf: HeightField`, `func spawn_point() -> Vector3`, `func player_shelter_at(pos) -> bool` (탐사정 차폐 반경 8 m 또는 동굴).
- `Creature`: `species:Dictionary`, `hp`, `state` (`idle|wander|flee|attack|captured|dead`), `func receive_scan(amount: float) -> bool`(완료 시 true), `func receive_capture(amount) -> bool`, `func receive_laser(dmg) -> bool`.
- `Tools`: `active: String` (`scanner|capture|laser`), 스캔 속도 = 기본 34%/s × 역할 × 장비.
- [ ] **Step 1:** `test_world.gd`: `test_spawn_counts` (야생 행성 생물 ≥ 60, 해당 행성 종만; architect는 전 종), `test_scan_completes_and_registers` (스캐너 3초 내외로 `discovered`에 추가), `test_spawn_not_in_water_or_river`.
- [ ] **Step 2–4:** 실패 → 구현 → 통과. 수동 확인: 각 행성 스크린샷 1장(`--headless`는 렌더 불가 → Task 15 스모크에서).
- [ ] **Step 5:** Commit `feat: assemble planet worlds with creatures and tools`.

### Task 8: 위험한 강

**Files:** Create `game/scripts/river/{river,river_mesh}.gd`, `game/shaders/river.gdshader`, `game/tests/test_river.gd`

**Interfaces:**
- `class_name River extends Node3D`: `func setup(layout_river: Dictionary, hf: HeightField, kind: String)`, `func closest(pos: Vector3) -> Dictionary` (`{dist, t, point, tangent}`), `func flow_force(pos: Vector3, time: float) -> Vector3`, `func is_inside(pos: Vector3) -> bool`, `func effects(pos, time) -> Dictionary` (`{o2, suit, push}` 초당), `var surge := 0.0` (조석/홍수 수위 0..1).
- 종류별 수치(초당): `tidal` 밀기 6(밀물 시 역방향 9), `blackwater` 산소 −6, `flashflood` 평시 0 / 홍수 시 밀기 14·슈트 4, `lava` 슈트 35 + 위로 튕김, `acid` 슈트 8, `methane` 슈트 12·산소 −2, `plasma` 슈트 10. 저항 장비 보유 시 해당 채널 ×0.35.
- [ ] **Step 1:** `test_river.gd`: `test_closest_point_on_straight_river`, `test_push_follows_tangent`, `test_tidal_reverses_during_surge`, `test_resist_item_reduces_damage`, `test_current_clamped_inside_world` (밀린 위치가 |x|,|z| ≤ 740 유지), `test_crossings_are_shallow_or_bridged` (crossing 좌표에서 `is_inside` false 또는 다리 존재).
- [ ] **Step 2–4:** 실패 → 구현(리본 메시: 곡선 2 m 간격 샘플, 폭 = layout.width, 높이 = 수위 + surge) → 통과. **Step 5:** Commit `feat: dangerous rivers with currents and fluids`.

### Task 9: 과학 재해 시스템

**Files:** Create `game/scripts/hazards/{hazard_zone,hazard_event,hazard_director,effects}.gd`, `game/scripts/ui/science_card.gd`, `game/tests/test_hazards.gd`

**Interfaces:**
- `HazardEvent extends RefCounted`: 상태 `IDLE → WARNING → ACTIVE → COOLDOWN`, `func tick(dt: float) -> void`, `signal state_changed(new_state)`, 생성자 `(def: Dictionary, rng_seed: int)`.
- `HazardZone extends Area3D`: `def`, `radius`, `func intensity_at(pos) -> float` (중심 1 → 가장자리 0).
- `HazardDirector extends Node`: `func setup(planet_id, world: PlanetWorld, player: Player)`, 매 프레임 활성 존·이벤트·강 효과를 합산해 `GameState.apply_damage` 호출, 첫 노출 시 `Events.science_note`.
- `Effects.combine(channels: Array[Dictionary], owned: Dictionary, role: Dictionary) -> Dictionary`.
- 재해별 연출: 플레어(하늘 주황 + 방사선 경고), 화산탄(붉은 원 예고 3초 → 낙하), 간헐천(지면 진동 4초 → 분출 기둥, 위로 튕김), 산성비/낙뢰/모래폭풍/포자(날씨 연동), 자기폭풍(레이더·나침반 노이즈), 크레바스/유사/얇은 얼음(존), 중력 이상(`external_gravity_scale` 0.4~1.8), 미소운석(무작위 낙하점 예고).
- [ ] **Step 1:** `test_hazards.gd`: `test_event_state_cycle` (warn_sec 후 ACTIVE, active_sec 후 COOLDOWN), `test_warning_at_least_5s` (모든 DEFS event의 warn_sec ≥ 5), `test_shelter_blocks_surface_events` (동굴/탐사정 안에서 플레어 피해 0), `test_resist_item_applies`, `test_first_exposure_emits_note_once`.
- [ ] **Step 2–4:** 실패 → 구현 → 통과. **Step 5:** Commit `feat: science-based hazard system`.

### Task 10: 동굴 던전

**Files:** Create `game/scripts/cave/{cave_generator,cave_builder}.gd`, `game/scenes/cave.tscn`, `game/tests/test_cave.gd`

**Interfaces:**
- `CaveGenerator.generate(seed: int, theme: String) -> Dictionary` → `{cells: Dictionary[Vector2i, {piece, rot, room:bool, depth:int, hazard:String}], entrance: Vector2i, sanctum: Vector2i}`. 격자 9×9, 방 6~10개, 트리 + 고리 1개.
- `CaveBuilder extends Node3D`: `func build(layout: Dictionary, theme: String)`, 셀 16 m, 바닥 높이는 `depth` × −2 m(깊을수록 낮음 → CO₂ 고임 근거), 테마 색·조명, 재해 배치(CO₂ 웅덩이: 가장 낮은 방 2곳, 침수/열기/고드름/싱크홀/포자: 테마별), 코어 성소.
- [ ] **Step 1:** `test_cave.gd`: `test_deterministic`, `test_room_count_6_to_10`, `test_all_cells_reachable_from_entrance`, `test_sanctum_is_farthest_room`, `test_co2_in_lowest_rooms`.
- [ ] **Step 2–4:** 실패 → 구현(입구 상호작용 → `cave.tscn` 전환, 코어 스캔 → `GameState.cores[planet]=true`, 출구 → 지표 동굴 입구 앞 복귀) → 통과. **Step 5:** Commit `feat: procedural cave dungeons with cores`.

### Task 11: 노바 테라 거점·터미널·퀘스트·지도

**Files:** Create `game/scripts/world/novaterra.gd`, `game/scripts/ui/{terminal,world_map}.gd`, `game/scenes/terminal.tscn`, `game/tests/test_progression.gd`

**Interfaces:**
- 터미널 탭 4개: `shop`(상점·정비), `codex`(생물 도감·위험 도감), `mission`(임무·일지), `planet`(행성 과학 정보).
- 장 규칙: ch1 = 업그레이드 1개 보유, ch2~ch6 = `core_count() >= 장번호-1`, ch7 = architect 성소 코어. 행성 순서 자유.
- `Progression.current_chapter() -> Dictionary`, `Progression.check() -> void` (완료 시 보상·일지·`quest_changed`), `Progression.architect_unlocked() -> bool` (코어 5개).
- `Shop.buy(id) -> bool` (CR/SP 차감, 정비사 40% 할인 반영).
- [ ] **Step 1:** `test_progression.gd`: `test_chapter_advances_on_scan_and_core`, `test_architect_unlocks_at_five_cores`, `test_buy_deducts_with_engineer_discount`, `test_cannot_buy_twice`, `test_analyze_captured_gives_rewards`.
- [ ] **Step 2–4:** 실패 → 구현(노바 테라 배치: colony_overview 중심, 돔·거주모듈·레이더·로버·NPC 3명(엘레나=astronaut, 빅터=android, 분석소 드론); 지도: 바이옴맵 이미지 + 강·건널목·동굴·재해 아이콘·웨이포인트) → 통과. **Step 5:** Commit `feat: Nova Terra hub, terminal, quests, map`.

### Task 12: 워프 이동

**Files:** Create `game/scenes/warp.tscn`, `game/scripts/warp.gd`, `game/scripts/ui/galaxy_map.gd`

**Interfaces:** `Travel.go(planet_id: String)` (autoload `GameState` 메서드) → warp 씬(크루저 모델 + 별 줄무늬 파티클 4초, 업그레이드 시 2.4초) → `world.tscn` 로드 후 `PlanetWorld.load_planet`. 잠긴 행성 거부.
- [ ] **Step 1:** `test_progression.gd::test_travel_locked_planet_refused`.
- [ ] **Step 2–4:** 실패 → 구현 → 통과. **Step 5:** Commit `feat: warp travel and galaxy map`.

### Task 13: 인트로 스틸 애니메이션 + 타이틀

**Files:** Create `tools/blender/render_intro.py`, `game/assets/intro/shot{1..6}_{bg,fg}.png`, `game/scenes/{intro,title}.tscn`, `game/scripts/ui/{intro,title}.gd`

**Interfaces:**
- 컷 6개(spec 4.8), 1600×900, Cycles 48 샘플 + 디노이즈. fg는 투명 배경(film_transparent).
- 인트로 자막(고정 문구):
  1. "2094년. 우주에서 한 줄의 신호가 도착했다. — 생명을 지켜 다오."
  2. "보낸 이는 오래전 사라진 문명. 우리는 그들을 '설계자'라 부른다."
  3. "신호는 다섯 행성을 가리켰다. 그곳엔 설계자가 심어 둔 생명이 살고 있다."
  4. "2149년. 거점 도시 노바 테라에서 탐사선 아르카디아호가 출항한다."
  5. "각 행성의 동굴 깊은 곳엔 봉인 코어가 잠들어 있다. 위험한 강과 재해를 넘어 다섯 개를 모아라."
  6. "코어가 모이면, 설계자의 고향으로 가는 길이 열린다. — EXO-LENS ARCADIA"
- 타이틀: 역할 6종 카드, 출발 행성(노바 테라 권장), 시작/이어하기, 인트로 다시 보기, 한 줄 세계관 요약 표시.
- [ ] **Step 1:** `test_intro.gd::test_intro_has_six_shots_and_skip` (씬 로드, `shots.size()==6`, `skip()` 호출 → `finished` 시그널).
- [ ] **Step 2–4:** 실패 → 렌더·구현 → 통과. **Step 5:** Commit `feat: still-image intro animation and title`.

### Task 14: 효과음·앰비언스

**Files:** Create `tools/audio/synth.py`, `game/assets/audio/*.ogg`, `game/autoload/audio.gd`
- 소리 목록: `ui_click, scan_loop, scan_done, capture, laser, hit, warn_siren, alarm_low_o2, step, jump, splash, geyser, thunder, warp, core_get`, 앰비언스 7종(행성별).
- [ ] **Step 1:** `test_assets.gd::test_audio_files_load`. **Step 2–4:** 실패 → numpy 합성 + `ffmpeg -c:a libvorbis` → 통과. **Step 5:** Commit `feat: synthesized audio`.

### Task 15: 웹 빌드·스모크 테스트·CI·README

**Files:** Create `tools/{build_web.sh,serve_web.py,smoke_test.mjs}`, `.github/workflows/web.yml`, `README.md`; debug URL 파라미터 처리 `game/autoload/boot_args.gd` (`?planet=<id>&skip_intro=1&cave=1`)
- 모바일 품질 단계: `GameState.quality` (`high|low`), 터치 기기면 `low` 기본 — 청크 반경 2, 그림자 끔, 배치 밀도 0.5, `scaling_3d_scale` 0.75.
- [ ] **Step 1:** `smoke_test.mjs`: 빌드 로드 → 콘솔 error 0개, 인트로 → 타이틀 도달, `?planet=` 7개 + `&cave=1` 1개 스크린샷, 모바일 390×844 HUD 스크린샷.
- [ ] **Step 2:** `tools/build_web.sh` (임포트 → `--export-release Web build/web/index.html`) 실행.
- [ ] **Step 3:** 스모크 실행 → 통과, 스크린샷 육안 확인(지형 보임, HUD 겹침 없음).
- [ ] **Step 4:** 워크플로: Godot 4.7.2 + 템플릿 캐시 → 테스트 → 빌드 → artifact, main이면 Pages 배포.
- [ ] **Step 5:** Commit `chore: web build, smoke test, CI`.
