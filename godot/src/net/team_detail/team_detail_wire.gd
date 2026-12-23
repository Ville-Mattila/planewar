class_name TeamDetailWire extends RefCounted
## One TEAM_DETAIL (0x92) message as its entries (04 s3.7): each entry is the exact wire bytes of one row, kept per
## section in wire order. `TeamDetailCodec` validates and splits; the typed reads are `TeamDetailState`'s.

const FACTORIES: int = 0
const ORDERS: int = 1
const PADS: int = 2
const SUPPLY: int = 3
const FIELDS: int = 4
const PLAYERS: int = 5
const SECTIONS: int = 6

var tick: int = 0
var full: bool = false
var sections: Array[Array] = [[], [], [], [], [], []]


func clear() -> void:
	tick = 0
	full = false
	for s: Array in sections:
		s.clear()


func add(section: int, bytes: PackedByteArray) -> void:
	sections[section].append(bytes)


func count(section: int) -> int:
	return sections[section].size()


func entry(section: int, k: int) -> PackedByteArray:
	return sections[section][k]
