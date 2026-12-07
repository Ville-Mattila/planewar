class_name ChaseHudHost extends Node
## Feeds the Chase HUD widgets every frame from the active SimView for the possessed entity (UX-51). The match
## controller sets `view` and `possessed_id` (EntityId or 0); the GroundUnitDef is looked up here, not in the HUD.

var hud: ChaseHud
var view: SimView
var local_player: int = 0
var possessed_id: int = 0
var shield_until_s: float = 0.0     ## match_rules core_shield_until_s
var router: InputRouter             ## UX-58: source of the active input class and glyph set
var bindings: BindingStore          ## UX-58: the remap store the DOCK label reads


func _process(_delta: float) -> void:
	refresh()


## The id to show: `possessed_id` while it is alive and flown by the local player, else 0.
func active_id() -> int:
	if view == null or possessed_id <= 0 or not view.alive(possessed_id):
		return 0
	return possessed_id if view.possessor(possessed_id) == local_player else 0


func refresh() -> void:
	if hud == null:
		return
	push_context()
	if view == null:
		hud.hide_all()
		return
	var id: int = active_id()
	var g: GroundUnitDef = ContentDB.ground_unit(view.def_id(id)) if id > 0 else null
	hud.feed(view, id, g, shield_until_s)


## UX-58: follows the router's class / glyph signals and pushes the context now. `store` may be swapped later via
## `set_bindings`; a remap edit in place shows on the next `refresh` (the context is pushed every frame, a few assignments).
func bind_input(r: InputRouter, store: BindingStore) -> void:
	if router != null:
		router.input_class_changed.disconnect(_on_class_changed)
		router.glyph_set_changed.disconnect(_on_glyphs_changed)
	router = r
	bindings = store
	if router != null:
		var _a: Error = router.input_class_changed.connect(_on_class_changed)
		var _b: Error = router.glyph_set_changed.connect(_on_glyphs_changed)
	push_context()


func set_bindings(store: BindingStore) -> void:
	bindings = store
	push_context()


func push_context() -> void:
	if hud == null or router == null:
		return
	hud.set_input_context(router.input_class(), router.current_glyph_set(), bindings)


func _on_class_changed(_kind: int) -> void:
	push_context()


func _on_glyphs_changed(_glyphs: StringName) -> void:
	push_context()
