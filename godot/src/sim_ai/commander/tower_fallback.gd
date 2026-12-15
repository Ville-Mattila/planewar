class_name TowerFallback extends RefCounted
## 05 s7.5 Defence (spending order: defence first): when the tower the TowerPlacer asks for is not affordable, build the
## most expensive tower that is (the roster's spending keeps the pool near its reserve, a wait for the dearer tower would
## never end). Nothing affordable: the asked tower stays and the rule reports FUNDS.


## `def` when affordable, else the dearest affordable of `low` / `high` / `missile`, else `def`.
static func pick(def: int, low: int, high: int, missile: int, host: CommanderHost) -> int:
	if host.affordable(OpeningBook.Do.BUILD, def, 1):
		return def
	var best: int = _dearer(-1, low, host)
	best = _dearer(best, high, host)
	best = _dearer(best, missile, host)
	return best if best >= 0 else def


# `t` when it is affordable and costs more than `best` (-1: none yet), else `best`.
static func _dearer(best: int, t: int, host: CommanderHost) -> int:
	if t < 0 or not host.affordable(OpeningBook.Do.BUILD, t, 1):
		return best
	return t if best < 0 or host.ore_cost(t) > host.ore_cost(best) else best
