class_name FunnelSink extends RefCounted
## Where onboarding funnel events go (06 s12). Implementations keep or forward local records; this base drops them.
## No network or SDK here: a later `platform` analytics adapter implements it behind the age-band gate (NET-40).


func record(_event: Dictionary) -> void:
	pass
