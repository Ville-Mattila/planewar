class_name QualityProbe extends RefCounted
## TA-31: the platform facts the tier selection reads (03 s13: `RenderingServer.get_video_adapter_name()`,
## `OS.get_processor_count()`; 06 s9.3 phone rule; 06 s9.4 Steam Deck). Plain fields so tests build any device.

const DECK_ENV: String = "SteamDeck"
## Adapter name fragments of software rasterisers: never worth more than LOW.
const SOFTWARE_ADAPTERS: PackedStringArray = ["llvmpipe", "swiftshader", "software", "softpipe", "basic render"]

var adapter_name: String = ""
var processor_count: int = 8
var is_deck: bool = false
var is_mobile: bool = false          ## Android (native) phone
var is_web: bool = false
var is_web_mobile: bool = false      ## browser on a phone or tablet


static func detect() -> QualityProbe:
	var p: QualityProbe = QualityProbe.new()
	p.adapter_name = RenderingServer.get_video_adapter_name()
	p.processor_count = OS.get_processor_count()
	p.is_deck = OS.get_environment(DECK_ENV) == "1"
	p.is_web = OS.has_feature("web")
	p.is_mobile = OS.has_feature("android") or OS.has_feature("ios")
	p.is_web_mobile = OS.has_feature("web_android") or OS.has_feature("web_ios")
	return p


func is_software() -> bool:
	var n: String = adapter_name.to_lower()
	for frag: String in SOFTWARE_ADAPTERS:
		if n.contains(frag):
			return true
	return false


## True on a phone build (native or browser): 06 s9.3 asks 10 ms, not 12, before HIGH.
func is_phone() -> bool:
	return is_mobile or is_web_mobile
