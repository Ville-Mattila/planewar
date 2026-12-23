class_name ScriptPlace extends RefCounted
## A place of a campaign script step (05 s7.10): a mission entity tag (`tag:<name>`), `enemy_start` (the nearest start
## slot of another team: public lobby and map data) or an s7.3 location token (`SiteToken`).

const TAG_PREFIX: String = "tag:"
const ENEMY_START: String = "enemy_start"

var tag: StringName = &""          ## "" unless the place is a mission tag
var enemy_start: bool = false
var token: SiteToken = null
var written: String = ""       ## as the script wrote it (log lines)


## Null for text outside the grammar.
static func parse(text: String) -> ScriptPlace:
	var p: ScriptPlace = ScriptPlace.new()
	p.written = text
	if text.begins_with(TAG_PREFIX):
		p.tag = StringName(text.substr(TAG_PREFIX.length()))
		return p if p.tag != &"" else null
	if text == ENEMY_START:
		p.enemy_start = true
		return p
	p.token = SiteToken.parse(text)
	return p if p.token != null else null
