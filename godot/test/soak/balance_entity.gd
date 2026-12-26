class_name BalanceEntity
extends RefCounted
## GD-24: what BalanceProbe remembers about one entity id, so a DEATH or HIT that names an already freed id can still
## be attributed.

var id: int = 0
var kind: int = -1            ## EntityStore.K_*
var def_id: int = 0
var def_name: StringName = &""
var team: int = -1
var owner: int = -1           ## player slot, -1 unknown / neutral
var born_tick: int = 0
var hit_tick: int = -1        ## latest tick with an enemy HIT on it
var hit_by: StringName = &""  ## source class of that hit (BalanceCombat)
var sortie_start: int = -1    ## tick of the launch of the running sortie, -1 none
var returning: bool = false   ## its head order is a system RETURN that was already classified
