extends "res://tests/test_case.gd"
## v4.5 final review fixes: education cards in the HUD's minimal and hidden modes, on the death screen,
## and the field-card queue across saves.

const HUDScript = preload("res://scripts/ui/hud.gd")
const FieldCards = preload("res://scripts/ui/field_cards.gd")

func after_each(_t) -> void:
	GameState.set_hud_mode("full")
	GameState.reset()
	FieldCards.reset()

## A HUD bound to the fake field world, in the tree: [world, hud].
func _hud() -> Array:
	GameState.reset()
	FieldCards.reset()
	GameState.set_hud_mode("full")
	var w := Node.new()
	w.set_script(load("res://tests/field_world.gd"))
	tree.root.add_child(w)
	var hud = HUDScript.new()
	tree.root.add_child(hud)
	hud.bind(w)
	await tree.process_frame
	return [w, hud]

func _free(got: Array) -> void:
	got[1].queue_free()
	got[0].queue_free()
	await tree.process_frame

# A note that comes while the HUD is minimal or hidden waits for the full HUD: it is not used up unseen,
# and the interact key does not close a banner nobody can see.
func test_notes_wait_while_the_hud_is_minimal() -> void:
	var got: Array = await _hud()
	var hud = got[1]
	hud.set_hud_mode("minimal")
	Events.science_note.emit("quicksand")
	await tree.process_frame
	assert_false(hud.science_card.is_visible_in_tree(), "no banner in the minimal HUD")
	for i in 30:
		hud.tick_cards(1.0)
	assert_false(hud.close_note_by_interact(), "the interact key is the world's: no hidden banner takes it")
	hud.set_hud_mode("full")
	assert_true(hud.science_card.is_visible_in_tree(), "back to the full HUD: the note shows")
	assert_eq(hud._note_id, "quicksand", "the one that waited")
	await _free(got)

# A banner up when the HUD goes minimal is put back: it shows again, whole, in the full HUD.
func test_a_shown_banner_waits_out_the_minimal_hud() -> void:
	var got: Array = await _hud()
	var hud = got[1]
	Events.science_note.emit("quicksand")
	await tree.process_frame
	hud.tick_cards(8.0)
	hud.set_hud_mode("hidden")
	for i in 30:
		hud.tick_cards(1.0)
	hud.set_hud_mode("full")
	assert_true(hud.science_card.is_visible_in_tree() and hud._note_id == "quicksand", "the banner is back")
	assert_true(hud._note_left > 9.0, "with its full time")
	await _free(got)

# Field cards are not spent while the HUD cannot show them.
func test_field_cards_wait_for_the_full_hud() -> void:
	var got: Array = await _hud()
	var w = got[0]
	var hud = got[1]
	GameState.current_planet = "aether"
	FieldCards.trigger("planet:aether")
	hud.set_hud_mode("minimal")
	FieldCards.tick(w, hud, FieldCards.SETTLE + 1.0)
	assert_false(GameState.seen_notes.has("field:water_cycle"), "not marked seen while it cannot show")
	assert_eq(FieldCards.queue, ["water_cycle"], "still waiting")
	hud.set_hud_mode("full")
	FieldCards.tick(w, hud, FieldCards.SETTLE + 1.0)   # the field clock stood still meanwhile
	assert_eq(hud._note_id, "card:water_cycle", "shows in the full HUD")
	await _free(got)

# The death screen puts the education cards away (their 자세히 cannot open a card over it); they come
# back after the respawn.
func test_the_death_screen_puts_the_banner_away() -> void:
	var got: Array = await _hud()
	var hud = got[1]
	Events.science_note.emit("acid")
	await tree.process_frame
	assert_true(hud.science_card.is_visible_in_tree(), "a banner")
	GameState.dead = true   # as GameState.damage does, before it tells
	GameState.died.emit("test")
	assert_false(hud.science_card.is_visible_in_tree(), "gone under the death screen")
	Events.science_note.emit("quicksand")
	await tree.process_frame
	assert_false(hud.science_card.is_visible_in_tree(), "no new banner on the death screen")
	hud._respawn()
	assert_true(hud.science_card.is_visible_in_tree() and hud._note_id == "acid", "after the respawn, the one that was up")
	hud._close_note()
	assert_eq(hud._note_id, "quicksand", "then the one that came meanwhile")
	await _free(got)

# The field-card queue belongs to one game: a new game or another save starts it afresh.
func test_field_queue_starts_afresh_with_a_new_game() -> void:
	var got: Array = await _hud()
	var w = got[0]
	var hud = got[1]
	GameState.current_planet = "aether"
	FieldCards.trigger("planet:aether")
	assert_eq(FieldCards.queue, ["water_cycle"], "queued in this game")
	GameState.reset()   # a new game
	FieldCards.tick(w, hud, FieldCards.SETTLE + 1.0)
	assert_eq(FieldCards.queue, [], "the old game's cards are gone")
	assert_true(hud.edu_card() == null, "and nothing shows")
	FieldCards.trigger("planet:mnemosyne")
	assert_false(FieldCards.queue.is_empty(), "the new game queues its own")
	await _free(got)

# ------------------------------------------------------------------ pictures on the web (final review #2)
const Illustrations = preload("res://data/illustrations.gd")

## No load another test asked for is left over, and nothing is cached.
func _clean_pictures(id: String) -> void:
	var p := Illustrations.path(id)
	if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		ResourceLoader.load_threaded_get(p)
	Illustrations.clear_cache()

# The small copy (banners, the gallery) is its own small file: it never loads the full picture, and
# never reads a texture back from the GPU — on the web, without threads, either would stall a frame.
func test_a_thumbnail_never_touches_the_full_picture() -> void:
	_clean_pictures("water_cycle")
	var t := Illustrations.thumb("water_cycle")
	assert_true(t != null, "there at once")
	assert_eq(Vector2i(t.get_size()) if t else Vector2i.ZERO, Illustrations.THUMB, "256 x 160")
	assert_false(Illustrations._textures.has("water_cycle"), "the full picture is not loaded")
	assert_eq(ResourceLoader.load_threaded_get_status(Illustrations.path("water_cycle")), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE,
		"nor asked for")
	Illustrations.clear_cache()

# Without threads (the web build) a load cannot run beside the game: nothing is warmed ahead (a banner's
# frame stays light), and a picture card gets its picture when it opens.
func test_without_threads_the_picture_loads_when_the_card_asks() -> void:
	_clean_pictures("seasons")
	var was: bool = Illustrations.threads
	Illustrations.threads = false
	Illustrations.warm("seasons")
	assert_eq(ResourceLoader.load_threaded_get_status(Illustrations.path("seasons")), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE,
		"warm() starts nothing")
	assert_false(Illustrations._textures.has("seasons"), "and loads nothing")
	var t := Illustrations.ready_texture("seasons")
	assert_true(t != null and Vector2i(t.get_size()) == Vector2i(1024, 640), "the card's ask loads it at once")
	Illustrations.threads = was
	Illustrations.clear_cache()
