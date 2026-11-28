extends Node
## Signal bus (autoload "Events"). UI and world systems talk through here.

signal toast(text: String)
signal toast_icon(text: String, icon_path: String)   # a toast with a picture (purchases)
signal lens_say(text: String)                 # AI companion line in the HUD feed
signal hazard_warning(id: String, seconds: float, text: String)
signal hazard_started(id: String)
signal science_note(note_id: String)
signal quest_changed
signal planet_loaded(id: String)
signal interact_prompt(text: String)          # empty string hides the prompt
signal target_info(title: String, sub: String, progress: float)  # reticle readout; empty title hides
signal open_terminal(tab: String)
signal open_map
signal open_help                               # controls overlay (H), spec v3.1 §5
signal info_card(title: String, body: String, image_path: String)   # mural / vendor cards
signal quiz_ready                              # a lens quiz waits (HUD notice with a button)
signal screen_flash(color: Color, strength: float)
signal sky_flash(color: Color, strength: float)   # far-off lightning: a light flicker, not the hit flash
signal hud_glitch(active: bool)
signal captured(species_id: String)            # capture tool succeeded (HUD "포획 완료" card)

func say(text: String) -> void:
	lens_say.emit(text)

func notify(text: String) -> void:
	toast.emit(text)

func notify_icon(text: String, icon_path: String) -> void:
	toast_icon.emit(text, icon_path)
