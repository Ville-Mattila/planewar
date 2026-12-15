extends Node
## Autoload `App` (01 s9.3, 03 s13). No class_name: it would hide the autoload singleton.
## Holds the session objects boot builds (`BootFlow`) so screens and the match find them without a lookup:
## `quality` (TA-31 tier manager) and `prefs` (first-run / quality keys). Both are null until boot reached the
## pre-warm window (and in tools that never run boot).

var quality: QualityManager = null
var prefs: BootPrefs = null


func _ready() -> void:
	# UX-29: register PO translations and pick the locale before any UI exists.
	var _locale: String = LocaleSelect.setup()
