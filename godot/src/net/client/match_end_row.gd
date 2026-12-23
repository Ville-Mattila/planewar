class_name MatchEndRow extends RefCounted
## One player row of MATCH_END as the client reads it (04 s2.3, R0 C2-17); the fields of the sim's `PlayerResult` that
## travel on the wire (net may not reference that type).

var slot: int = 0
var score_pilot: int = 0
var score_commander: int = 0
var kills: int = 0
var deaths: int = 0
var structures_built: int = 0
var structures_destroyed: int = 0
var manual_landings: int = 0
var sorties: int = 0
var ore_mined: int = 0
var ore_spent: int = 0
var ice_delivered: int = 0
var pilot_time_s: PackedInt32Array = PackedInt32Array()   ## per ship class: dart, lancer, bomber, scout, hauler
var medals: PackedByteArray = PackedByteArray()
