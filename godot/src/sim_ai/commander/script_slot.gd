class_name ScriptSlot extends RefCounted
## One bot slot's campaign script (05 s7.10): the compiled script, its run, the units its orders still hold (the military
## manager and later waves leave them alone) and the wave in flight. `run`, `held` and `wave` are S4 state.

var slot: int = -1
var book: OpeningBook
var run: BookRun
var held: PackedInt32Array = PackedInt32Array()    ## units ordered by the script that still have an order
var wave: PackedInt32Array = PackedInt32Array()    ## members of the wave step being issued (`run.issued` legs sent)


func _init(bot_slot: int, script: OpeningBook) -> void:
	slot = bot_slot
	book = script
	run = BookRun.new(script)


func reset() -> void:
	run = BookRun.new(book)
	held.clear()
	wave.clear()


func write(b: StreamPeerBuffer) -> void:
	b.put_32(slot)
	b.put_utf8_string(String(book.id))
	var rb: PackedByteArray = run.serialize()
	b.put_u32(rb.size())
	var _e: Error = b.put_data(rb)
	for list: PackedInt32Array in [held, wave]:
		b.put_u32(list.size())
		for id: int in list:
			b.put_32(id)


## Restores the state `write` put after the slot and script id; false on malformed bytes.
func read(b: StreamPeerBuffer) -> bool:
	if b.get_available_bytes() < 4:
		return false
	var len_r: int = b.get_u32()
	if len_r <= 0 or b.get_available_bytes() < len_r:
		return false
	var rb: PackedByteArray = b.get_data(len_r)[1]
	if not run.deserialize(rb):
		return false
	held.clear()
	wave.clear()
	return _read_ids(b, held) and _read_ids(b, wave)


static func _read_ids(b: StreamPeerBuffer, out: PackedInt32Array) -> bool:
	if b.get_available_bytes() < 4:
		return false
	var n: int = b.get_u32()
	if n < 0 or b.get_available_bytes() < 4 * n:
		return false
	for _i: int in n:
		var _a: bool = out.push_back(b.get_32())
	return true
