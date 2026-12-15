class_name QualityBudget extends RefCounted
## TA-31: light and puff caps of a tier (03 s13 local lights, 07 s6 explosion lights and puff cap). Published by
## `QualityManager.budget` for the art-side consumers (ART-19); not applied to nodes here.

var local_lights: int = 0
var explosion_lights: int = 0
var puff_cap: int = 0


static func from_dict(d: Dictionary) -> QualityBudget:
	var b: QualityBudget = QualityBudget.new()
	b.local_lights = roundi(Def.num(d.get("local_lights", 0)))
	b.explosion_lights = roundi(Def.num(d.get("explosion_lights", 0)))
	b.puff_cap = roundi(Def.num(d.get("puff_cap", 0)))
	return b
