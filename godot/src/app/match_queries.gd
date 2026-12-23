class_name MatchQueries extends RefCounted
## Static `SimView` lookups the shipped app code needs. Not a `dev_match*` file: those are left out of every export, so
## nothing exported may name them (test_export_deps).


## First live finished structure of `def_id` owned by `slot`; 0 when none.
static func own_structure(view: SimView, slot: int, def_id: int) -> int:
	for id: int in view.structures():
		if view.alive(id) and view.owner(id) == slot and view.def_id(id) == def_id and (view.flags(id) & EntityStore.F_BUILDING) == 0:
			return id
	return 0
