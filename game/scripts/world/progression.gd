class_name Progression
extends RefCounted
## Story chapters generated from the sector data (spec v2 §2). Completion is derived from
## GameState; rewards are paid once (GameState.claimed).

const Quests = preload("res://data/quests.gd")
const Planets = preload("res://data/planets.gd")

static func chapters(planets: Dictionary = {}) -> Array:
	var ps := planets if not planets.is_empty() else Planets.ALL
	var out := [Quests.READY.duplicate().merged({"kind": "ready"})]
	for sector in Sectors.ORDER:
		var sec: Dictionary = Sectors.ALL[sector]
		var name: String = sec["name"]
		if sec["status"] == "signal":
			out.append({"id": "%s_signal" % sector, "kind": "signal", "sector": sector, "title": "다음 신호 · " + name,
				"speaker": Quests.SIGNAL_LINE["speaker"], "transmission": Quests.SIGNAL_LINE["line"],
				"desc": "%s — %s" % [name, sec["desc"]], "reward_cr": 0, "reward_sp": 0})
			break
		var total := Sectors.core_total(sector, ps)
		for k in range(1, total + 1):
			var line := core_line(Sectors.ORDER.find(sector), k)
			var ord: String = Quests.ORDINALS[k - 1] if k <= Quests.ORDINALS.size() else "%d번째" % k
			out.append({"id": "%s_core_%d" % [sector, k], "kind": "core", "sector": sector, "k": k, "total": total,
				"title": "%s 코어" % ord, "speaker": line["speaker"], "transmission": line["line"],
				"desc": "%s의 봉인 코어를 %d개 모으세요 (전체 %d개)." % [name, k, total],
				"reward_cr": 420 + 90 * (k - 1), "reward_sp": 280 + 60 * (k - 1)})
		var gate: String = sec["gate"]
		if gate != "":
			out.append({"id": "%s_gate" % sector, "kind": "gate", "sector": sector, "title": "관문 · " + ps[gate]["name"],
				"speaker": Quests.GATE_LINE["speaker"], "transmission": Quests.GATE_LINE["line"],
				"desc": "%s 중앙 성소에서 관문 코어를 회수하세요." % ps[gate]["name"], "reward_cr": 1500, "reward_sp": 1000})
	for i in out.size():
		out[i]["num"] = i + 1
	return out

## Radio line for the k-th core (1-based) of the sector at sector_index in Sectors.ORDER.
static func core_line(sector_index: int, k: int) -> Dictionary:
	if sector_index == 0 and k >= 1 and k <= Quests.CORE_LINES.size():
		return Quests.CORE_LINES[k - 1]
	return Quests.CORE_GENERIC

static func chapter_ids() -> Array:
	return chapters().map(func(c): return c["id"])

static func is_complete(ch: Dictionary, planets: Dictionary = {}) -> bool:
	match ch.get("kind", ""):
		"ready": return GameState.items.size() >= 1
		"core": return Sectors.cores_collected(ch["sector"], planets) >= int(ch["k"])
		"gate": return GameState.cores.has(Sectors.gate_of(ch["sector"]))
	return false   # a signal is an open thread for the next update

static func current_chapter() -> Dictionary:
	for ch in chapters():
		if not is_complete(ch):
			return ch
	return {}

static func is_finished() -> bool:
	return current_chapter().is_empty()

static func gate_unlocked(sector: String, planets: Dictionary = {}) -> bool:
	var total := Sectors.core_total(sector, planets)
	return Sectors.cores_collected(sector, planets) >= total   # a sector with no core worlds is open

## The last sector (in Starway order) whose gate has been cleared, or "".
static func last_cleared_sector() -> String:
	var out := ""
	for s in Sectors.ORDER:
		if gate_cleared(s):
			out = s
	return out

## What clearing `sector`'s gate opens: the next sector of the Starway, already open for warp
## or still only a signal. Only the last open sector's gate is the ending (final).
## Used by the gate screen (terminal "ending") and the cave's core message.
static func gate_report(sector: String) -> Dictionary:
	var i := Sectors.ORDER.find(sector)
	var nxt: String = Sectors.ORDER[i + 1] if i >= 0 and i + 1 < Sectors.ORDER.size() else ""
	var open: bool = nxt != "" and Sectors.ALL[nxt]["status"] == "open"
	var name := Sectors.name_of(sector)
	var r := {"sector": sector, "next": nxt, "next_open": open, "final": not open,
		"next_name": Sectors.name_of(nxt) if nxt != "" else "",
		"next_desc": Sectors.ALL[nxt]["desc"] if nxt != "" else ""}
	if open:
		r["title"] = "관문 개방 · " + name
		r["text"] = Quests.GATE_OPENED % [name, r["next_name"]]
	elif nxt == "":
		r["title"] = "별길의 끝 · 마지막 성소"
		r["text"] = "%s의 관문까지 열었다. " % name + Quests.FINALE
	else:
		r["title"] = "별길이 열렸다"
		r["text"] = "%s의 관문까지 열었다. " % name + Quests.STARWAY
	return r

## Sectors that opened after saves could already be past the gate before them: Lyra was only a
## signal until v4, so a save that finished Corvus saw the ending there (spec v4 §6).
const LATE_OPENED := ["lyra"]

## A late-opened sector the player can reach but was never shown the gate screen for, or "".
## Story shows that gate screen once (seen_notes "sector_open:<id>"). By the gate chain, not by
## Sectors.is_open: free exploration opens every sector at once (v4.6 §F) and a new game must not get
## the catch-up screen.
static func unannounced_sector() -> String:
	for s in LATE_OPENED:
		if Sectors.ALL.has(s) and Sectors.ALL[s]["status"] == "open" and Sectors.unlocked_by_gates(s) \
				and not GameState.seen_notes.has("sector_open:" + s):
			return s
	return ""

static func gate_cleared(sector: String) -> bool:
	var gate := Sectors.gate_of(sector)
	return gate != "" and GameState.cores.has(gate)

## What the last check() paid for each chapter it returned ({id: Vector2i(CR, SP)}, the role's multipliers in).
static var paid := {}

## Pays rewards for newly completed chapters. Returns their ids.
static func check() -> Array:
	var out := []
	paid = {}
	for ch in chapters():
		if is_complete(ch) and not GameState.claimed.has(ch["id"]):
			GameState.claimed[ch["id"]] = true
			var g := GameState.add_rewards(int(ch["reward_cr"]), int(ch["reward_sp"]))
			paid[ch["id"]] = g
			GameState.add_journal("제%d장 완료 · %s" % [ch["num"], ch["title"]], "보상 +%d CR, +%d SP" % [g.x, g.y])
			out.append(ch["id"])
	return out

static func quest_line() -> String:
	var ch := current_chapter()
	if ch.is_empty():
		return "모든 기록 해독 완료"
	var prog := ""
	if ch["kind"] == "core":
		prog = " (코어 %d/%d)" % [Sectors.cores_collected(ch["sector"]), int(ch["total"])]
	return "[제%d장] %s%s\n%s" % [ch["num"], ch["title"], prog, ch["desc"]]
