class_name DelayedProbe extends Transport
## NET-26 test helper: the inner transport of a DelayedTransport; records (id, channel, reliable).

var sent: Array[PackedInt32Array] = []


func send(_conn: int, channel: int, bytes: PackedByteArray, reliable: bool) -> void:
	sent.append(PackedInt32Array([bytes[0], channel, int(reliable)]))
