class_name FlyMockView extends SimView
## Mock SimView for Quick Fly / chooser tests (UX-23): ships set by hand.

var ids: PackedInt32Array = PackedInt32Array()
var rec: Dictionary = {}   # id -> Dictionary(def, team, pos, fuel, ammo, pilot, dock, svc)


func add_ship(id: int, def: StringName, team: int, p: Vector3, fuel: float = 1.0, ammo_n: int = 100, pilot: int = -1, dock: int = 0, svc: Vector3 = Vector3.ZERO) -> void:
	var _a: bool = ids.append(id)
	rec[id] = {"def": ContentDB.def_index(def), "team": team, "pos": p, "fuel": fuel, "ammo": ammo_n, "pilot": pilot, "dock": dock, "svc": svc}


func ships() -> PackedInt32Array:
	return ids


func alive(id: int) -> bool:
	return rec.has(id)


func def_id(id: int) -> int:
	var r: Dictionary = rec[id]
	return r["def"]


func team(id: int) -> int:
	var r: Dictionary = rec[id]
	return r["team"]


func pos(id: int) -> Vector3:
	var r: Dictionary = rec[id]
	return r["pos"]


func fuel01(id: int) -> float:
	var r: Dictionary = rec[id]
	return r["fuel"]


func ammo(id: int) -> int:
	var r: Dictionary = rec[id]
	return r["ammo"]


func possessor(id: int) -> int:
	var r: Dictionary = rec[id]
	return r["pilot"]


func dock_state(id: int) -> int:
	var r: Dictionary = rec[id]
	return r["dock"]


func service_progress(id: int) -> Vector3:
	var r: Dictionary = rec[id]
	return r["svc"]
