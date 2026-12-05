extends Node
## v4.5 tests: the least a world needs for the field cards and the HUD's "자세히" (test_education_v45).

var ui_open := false
var opened: Array = []
var player = null

func open_picture_card(concept_id: String) -> Control:
	opened.append(concept_id)
	return null
