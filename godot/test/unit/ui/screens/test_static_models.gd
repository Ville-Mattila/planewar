extends GdUnitTestSuite
## UX-25 pure models of the static screens: menu states and items, setup limits, campaign states, replay rows, params.


func test_params_come_from_the_content_file() -> void:
	assert_int(int(StaticParams.param("min_players"))).is_equal(2)
	assert_int(int(StaticParams.param("web_default_players"))).is_equal(2)
	assert_int(int(StaticParams.param("replay_cap"))).is_equal(20)
	assert_int(StaticParams.id_list("assist_ids").size()).is_equal(5)
	assert_int(StaticParams.id_list("mission_ids").size()).is_equal(3)
	assert_int(StaticParams.id_list("no_such_key").size()).is_equal(0)
	assert_float(StaticParams.param("no_such_key")).is_equal(0.0)


func test_menu_state_priority() -> void:
	assert_int(MenuModel.state_for(false, true, false, false)).is_equal(MenuModel.State.GUEST)
	assert_int(MenuModel.state_for(true, true, false, false)).is_equal(MenuModel.State.SIGNED_IN)
	assert_int(MenuModel.state_for(true, true, true, false)).is_equal(MenuModel.State.CONTINUE_AVAILABLE)
	assert_int(MenuModel.state_for(true, false, true, false)).is_equal(MenuModel.State.OFFLINE)
	assert_int(MenuModel.state_for(true, false, false, true)).is_equal(MenuModel.State.UPDATE_REQUIRED)
	assert_int(MenuModel.state_for(false, true, true, true)).is_equal(MenuModel.State.UPDATE_REQUIRED)


func test_menu_items_order_and_native_quit() -> void:
	var native: PackedStringArray = MenuModel.items(false, true)
	assert_str(native[0]).is_equal("online")
	assert_bool(native.has("quit")).is_true()
	assert_bool(native.has("about")).is_true()
	assert_bool(native.has("continue")).is_false()
	var web: PackedStringArray = MenuModel.items(false, false)
	assert_bool(web.has("quit")).is_false()
	assert_int(web.size()).is_equal(native.size() - 1)
	var saved: PackedStringArray = MenuModel.items(true, true)
	assert_str(saved[0]).is_equal("continue")
	assert_int(saved.size()).is_equal(native.size() + 1)


func test_online_disabled_offline_and_on_update() -> void:
	assert_bool(MenuModel.enabled(MenuModel.ONLINE, MenuModel.State.OFFLINE)).is_false()
	assert_bool(MenuModel.enabled(MenuModel.ONLINE, MenuModel.State.UPDATE_REQUIRED)).is_false()
	assert_bool(MenuModel.enabled(MenuModel.ONLINE, MenuModel.State.SIGNED_IN)).is_true()
	assert_bool(MenuModel.enabled(MenuModel.SKIRMISH, MenuModel.State.OFFLINE)).is_true()


func test_menu_status_keys_are_distinct_per_state() -> void:
	var seen: Dictionary = {}
	for s: MenuModel.State in [MenuModel.State.GUEST, MenuModel.State.SIGNED_IN, MenuModel.State.OFFLINE,
			MenuModel.State.CONTINUE_AVAILABLE, MenuModel.State.UPDATE_REQUIRED]:
		seen[MenuModel.status_key(s)] = true
	assert_int(seen.size()).is_equal(5)


func test_footer_params_fall_back_to_dash() -> void:
	var f: Dictionary = MenuModel.footer_params("1.0.0", "abc123", "")
	assert_str(str(f["version"])).is_equal("1.0.0")
	assert_str(str(f["hash"])).is_equal("abc123")
	assert_str(str(f["sha"])).is_equal("-")


func test_setup_limits_come_from_the_caps_profile() -> void:
	var lite: Dictionary = {"slots": 4, "units": 30, "structures": 30, "projectiles": 600, "wrecks": 60}
	assert_int(SetupModel.max_slots(lite)).is_equal(4)
	assert_int(SetupModel.max_slots({})).is_equal(2)
	assert_int(SetupModel.clamp_players(9, 4)).is_equal(4)
	assert_int(SetupModel.clamp_players(0, 4)).is_equal(2)
	assert_int(SetupModel.default_players(4)).is_equal(2)
	assert_int(SetupModel.default_players(1)).is_equal(1)


func test_setup_status_and_reason() -> void:
	assert_int(SetupModel.status(1, 4)).is_equal(SetupModel.Status.INVALID)
	assert_int(SetupModel.status(5, 4)).is_equal(SetupModel.Status.INVALID)
	assert_int(SetupModel.status(3, 4)).is_equal(SetupModel.Status.READY)
	assert_str(String(SetupModel.reason_key(1, 4))).is_equal("ui.setup.invalid.slots")
	assert_str(String(SetupModel.reason_key(2, 4))).is_empty()


func test_lite_cap_notice_and_params() -> void:
	assert_bool(SetupModel.show_cap_notice(true)).is_true()
	assert_bool(SetupModel.show_cap_notice(false)).is_false()
	var p: Dictionary = SetupModel.cap_params({"slots": 4, "units": 30})
	assert_int(StaticParams.int_of(p, "slots", -1)).is_equal(4)
	assert_int(StaticParams.int_of(p, "units", -1)).is_equal(30)
	assert_int(StaticParams.int_of(p, "wrecks", -1)).is_equal(0)


func test_mission_state_table() -> void:
	assert_int(CampaignModel.mission_state(0, false, false)).is_equal(CampaignModel.MissionState.AVAILABLE)
	assert_int(CampaignModel.mission_state(1, false, false)).is_equal(CampaignModel.MissionState.LOCKED)
	assert_int(CampaignModel.mission_state(1, false, true)).is_equal(CampaignModel.MissionState.AVAILABLE)
	assert_int(CampaignModel.mission_state(1, true, false)).is_equal(CampaignModel.MissionState.COMPLETE)


func test_mission_states_in_order() -> void:
	var flags: PackedByteArray = PackedByteArray([1, 0, 0])
	var st: Array[CampaignModel.MissionState] = CampaignModel.states(flags)
	assert_int(st.size()).is_equal(3)
	assert_int(st[0]).is_equal(CampaignModel.MissionState.COMPLETE)
	assert_int(st[1]).is_equal(CampaignModel.MissionState.AVAILABLE)
	assert_int(st[2]).is_equal(CampaignModel.MissionState.LOCKED)
	assert_int(CampaignModel.states(PackedByteArray()).size()).is_equal(0)


func test_locked_missions_cannot_open() -> void:
	assert_bool(CampaignModel.openable(CampaignModel.MissionState.LOCKED)).is_false()
	assert_bool(CampaignModel.openable(CampaignModel.MissionState.AVAILABLE)).is_true()
	assert_bool(CampaignModel.openable(CampaignModel.MissionState.COMPLETE)).is_true()


func test_campaign_keys() -> void:
	assert_str(String(CampaignModel.assist_name_key(&"auto_dock"))).is_equal("ui.campaign.assist.auto_dock")
	assert_str(String(CampaignModel.mission_title_key(&"m2"))).is_equal("ui.campaign.mission.m2")
	assert_str(String(CampaignModel.briefing_body_key(&"m3"))).is_equal("ui.briefing.m3.body")
	assert_str(String(CampaignModel.assist_value_key(true))).is_equal("ui.campaign.assist.on")
	assert_str(String(CampaignModel.assist_value_key(false))).is_equal("ui.campaign.assist.off")
	assert_str(String(CampaignModel.state_key(CampaignModel.MissionState.COMPLETE))).is_equal("ui.campaign.state.complete")


func test_replay_list_state_and_cap() -> void:
	assert_int(ReplaysModel.list_state(0)).is_equal(ReplaysModel.ListState.EMPTY)
	assert_int(ReplaysModel.list_state(3)).is_equal(ReplaysModel.ListState.LIST)
	assert_int(ReplaysModel.visible_count(21)).is_equal(20)
	assert_int(ReplaysModel.visible_count(5)).is_equal(5)
	assert_int(ReplaysModel.visible_count(-1)).is_equal(0)


func test_replay_row_incompatible_on_protocol_or_hash() -> void:
	var ok: Dictionary = {"name": "a", "protocol": 7, "hash": "h1"}
	var old_protocol: Dictionary = {"name": "b", "protocol": 6, "hash": "h1"}
	var old_hash: Dictionary = {"name": "c", "protocol": 7, "hash": "h0"}
	assert_int(ReplaysModel.row_status(ok, 7, "h1")).is_equal(ReplaysModel.RowStatus.OK)
	assert_int(ReplaysModel.row_status(old_protocol, 7, "h1")).is_equal(ReplaysModel.RowStatus.INCOMPATIBLE_VERSION)
	assert_int(ReplaysModel.row_status(old_hash, 7, "h1")).is_equal(ReplaysModel.RowStatus.INCOMPATIBLE_VERSION)
	assert_int(ReplaysModel.row_status({}, 7, "h1")).is_equal(ReplaysModel.RowStatus.INCOMPATIBLE_VERSION)
	assert_str(ReplaysModel.row_name(ok)).is_equal("a")
	assert_str(ReplaysModel.row_name({})).is_empty()
