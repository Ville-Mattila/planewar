class_name MatchSave extends RefCounted
## The offline save container (UX-39): magic, FORMAT, a JSON header (the MatchSetup and the tick) and the `SimWorld.serialize`
## bytes (which carry the AiDriver's opaque bytes and the content hash, TA-21 / A-72). A mission adds the header's `mission` block (APP-03). The setup is what a load needs to
## rebuild the session around the world (bot slots, local slot, the AiDriver's map and teams). One FORMAT: an unknown
## one is refused, not migrated.

const MAGIC: PackedByteArray = [0x50, 0x57, 0x4D, 0x53]   # "PWMS"
const FORMAT: int = 1
const HEAD_BYTES: int = 12   ## magic 4, format u32, header length u32

var setup: MatchSetup = null
var tick: int = 0
var world_bytes: PackedByteArray = PackedByteArray()
var mission: Dictionary = {}   ## APP-03: `MissionSession.save_block`, empty for any other match


static func pack(p_setup: MatchSetup, p_tick: int, p_world: PackedByteArray, p_mission: Dictionary = {}) -> PackedByteArray:
	var fields: Dictionary = {"setup": p_setup.to_dict(), "tick": p_tick}
	if not p_mission.is_empty():
		fields["mission"] = p_mission
	var head: PackedByteArray = JSON.stringify(fields).to_utf8_buffer()
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	var _p: Error = b.put_data(MAGIC)
	b.put_u32(FORMAT)
	b.put_u32(head.size())
	_p = b.put_data(head)
	_p = b.put_data(p_world)
	return b.data_array


## Null on a short, foreign or malformed file or a FORMAT other than this one.
static func unpack(bytes: PackedByteArray) -> MatchSave:
	if bytes.size() < HEAD_BYTES or bytes.slice(0, MAGIC.size()) != MAGIC:
		return null
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	b.seek(MAGIC.size())
	var fmt: int = b.get_u32()
	var n: int = b.get_u32()
	if fmt != FORMAT or n < 2 or HEAD_BYTES + n > bytes.size():
		return null
	var parsed: Variant = JSON.parse_string(bytes.slice(HEAD_BYTES, HEAD_BYTES + n).get_string_from_utf8())
	if not parsed is Dictionary:
		return null
	var head: Dictionary = parsed
	var sv: Variant = head.get("setup")
	if not sv is Dictionary:
		return null
	var sd: Dictionary = sv
	var s: MatchSave = MatchSave.new()
	s.setup = MatchSetup.from_dict(sd)
	s.tick = head.get("tick", 0)
	s.world_bytes = bytes.slice(HEAD_BYTES + n)
	var block: Variant = head.get("mission")
	if block is Dictionary:
		s.mission = block
	return s
