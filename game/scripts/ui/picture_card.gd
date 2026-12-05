extends Control
## v4.5 §3: the picture card — a concept card with its illustration, the labels over it in the words
## of the chosen level, the text, "생각해 보기" and its quizzes. Opened from the HUD banner's
## "자세히", the terminal academy and the picture gallery.
## Skeleton shared by the v4.5 tasks (title, picture and text); the education task builds it out.
## The caller owns the menu shield: in a world, open it through world.open_picture_card(concept_id).

signal closed

const Education = preload("res://data/education.gd")
const Illustrations = preload("res://data/illustrations.gd")

var concept_id := ""
var level := "elementary"

## A picture card over `host` (a CanvasLayer or a Control), filling the screen.
static func open(host: Node, concept: String, lvl: String) -> Control:
	var card: Control = load("res://scripts/ui/picture_card.gd").new()
	card.concept_id = concept
	card.level = lvl
	host.add_child(card)
	return card

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	add_child(box)
	var c := Education.concept(concept_id)
	var title := Label.new()
	title.text = str(c.get("title", concept_id))
	box.add_child(title)
	var tex := Illustrations.texture(Illustrations.for_concept(concept_id))
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.custom_minimum_size = Vector2(512, 320)
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		box.add_child(pic)
	var body := Label.new()
	body.text = str(c.get("text", {}).get(level, ""))
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(560, 0)
	box.add_child(body)
	var close_b := Button.new()
	close_b.text = "닫기"
	close_b.pressed.connect(close)
	box.add_child(close_b)

func close() -> void:
	closed.emit()
	queue_free()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()
