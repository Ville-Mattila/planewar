class_name RosterRow extends RefCounted
## One line of the Roster panel (06 s7.7 ROSTER row): a player slot with its team, doctrine, what it flies, connection,
## the Auto economy tag and `player_score`. Filled by `RosterModel.build`; the view only draws it.

enum Connection { CONNECTED, DISCONNECTED, BOT, ELIMINATED }

var slot: int = 0
var team: int = 0
var name: String = ""              ## lobby name; "" = the view shows the "Player N" / "Bot N" key
var doctrine: StringName = &""
var flying_id: int = 0             ## EntityId of the possessed unit, 0 = commanding
var flying_def: int = -1           ## its def ordinal, -1 when not flying
var connection: Connection = Connection.CONNECTED
var auto_economy: bool = false     ## the Adjutant `economy` profile is on (visible to opponents)
var pilot_score: int = 0
var commander_score: int = 0
var is_local: bool = false
var is_friendly: bool = false
var pickable: bool = false         ## a friendly teammate flying a unit: picking the row possesses it
