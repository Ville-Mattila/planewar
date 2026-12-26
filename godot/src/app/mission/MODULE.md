# app/mission - MODULE.md

Contract for APP-03: a campaign mission in the real match. A nested contract so `app/MODULE.md` stays <= 300 lines. A
change to "Public API" or "Invariants" is a contract change: contract tests first, same PR;
`tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | Campaign screen -> briefing -> match -> results: the mission session around `MatchController`, its HUD, the onboarding host duties, the save block and campaign progress. |
| Lane owner tier | Sonnet (Opus review) |
| May depend on | everything below `app` (`tools/deps.json`) |
| Must never touch | sim internals; `MissionRuntime` / `ScriptedDirector` rules (campaign, sim_ai own them) |
| Status | APP-03 implemented |

Host order (R0 A-196, the header of `mission_spawner.gd`): new match `build_world(mission)` -> `place_start` -> driver ->
`set_bot_script` / `add_bot` -> `register_kit_units` -> `start_tags` -> `set_features`; each tick `place_due`, trainer,
step, drain, `on_tick`, `after_tick`; a load `set_bot_script` before `SimWorld.deserialize`, then `restore`,
`resume_tags`, `set_features`.

## Public API

```gdscript
class_name MissionCatalog extends RefCounted      # screen id "m1" <-> content/campaign/m01_*.json (a file stem works too)
const DEFAULT_DIR: String;  const EXT: String;  const HIDDEN_ASSISTS: PackedStringArray;  static var dir: String    # test seam
static func stem_of(id: StringName) -> StringName;  static func screen_id(stem: StringName) -> StringName
static func load_def(id: StringName) -> MissionDef;  static func assist_options(id: StringName) -> PackedStringArray;  static func hash_of(id: StringName) -> String   # "pilot" hidden until FEAT-37
class_name MissionSetup extends RefCounted
static func build(def: MissionDef, caps_profile: StringName = &"") -> MatchSetup   # slot's team = its `teams` index; no `bots` row, no commander
static func bot_row(def: MissionDef, slot: int) -> Dictionary                    # {} when the slot has none
class_name MissionSink extends CommandSinkBase    # MissionRuntime's commands into the world
func _init(p_world: SimWorld) -> void;  func submit(cmd: Command) -> CommandResult
class_name MissionSession extends RefCounted      # runtime, spawner, scripts, trainer, prompter and save block of one mission
const TRAINER: StringName; const NO_END: int
var id: StringName; var def: MissionDef; var assists: PackedStringArray; var spawner: MissionSpawner; var runtime: MissionRuntime
var prompter: OnboardingPrompter; var funnel: FunnelLog; var last_error: String
var trainer_id: int; var offer_id: int; var released: bool; var sim_winner: int
static func open(p_id: StringName, p_assists: PackedStringArray = PackedStringArray()) -> MissionSession   # null: no file or errors
func build_world(setup: MatchSetup, content: ContentSet, debug_commands: bool) -> SimWorld
func register(d: AiDriver) -> bool;  func scripts(d: AiDriver) -> bool
func begin(mc: MatchController, content: ContentSet) -> void;  func resume(mc: MatchController, content: ContentSet, block: Dictionary) -> bool
func save_block() -> Dictionary;  func before_step(mc: MatchController) -> void;  func after_step(mc: MatchController) -> void
func result() -> MissionRuntime.Result;  func on_possess() -> void;  func on_release() -> void;  func take_offer(mc: MatchController) -> bool
func gate_objective() -> ObjectiveState;  func gate_points(o: ObjectiveState) -> PackedVector3Array
func take_pings() -> Array[Dictionary];  func take_dialogue() -> PackedStringArray;  func trainer_entity(view: SimView) -> int
class_name MissionMatchController extends MatchController   # picked by `MatchRequest` for a mission or a mission save
var mission: MissionSession
func start(p_setup: MatchSetup, content: ContentSet, debug_commands: bool = false) -> Result
func load_bytes(bytes: PackedByteArray, content: ContentSet) -> Result;  func save_bytes() -> PackedByteArray
func tick_once() -> void;  func possess(id: int) -> CommandResult;  func release() -> CommandResult
class_name MissionEntry extends RefCounted        # what the screens and LOADING ask for
static func campaign_args(ids: PackedStringArray) -> Dictionary;  static func briefing_args(mission: StringName) -> Dictionary
static func request(args: Dictionary) -> MatchRequest            # null: no such mission
class_name MissionUi extends Node                 # child of MatchHost
signal ended(summary: Dictionary)
const PROMPT_SCENE: String; const ALERT_BEAT: StringName; const TIERS: Array[StringName]
var controller: MissionMatchController; var session: MissionSession; var rig: CameraRig; var ui_host: MatchUiHost
var rings: GateRings; var mouse_get: Callable; var mouse_set: Callable; var hud: MissionHud; var prompt_view: OnboardingPromptView; var funnel_records: Array[Dictionary]; var finished: bool
func bind(mc: MissionMatchController, p_rig: CameraRig, hud_root: Control, p_ui_host: MatchUiHost) -> void
class_name MissionHud extends Control             # objectives, fail lines, dialogue, the "fly the new ship" button
signal fly_requested
var panel: PanelContainer; var offer: Button
func show_state(states: Array[ObjectiveState], fails: Array) -> void;  func row_texts() -> PackedStringArray
func show_dialogue(text: String) -> void;  func dialogue_text() -> String;  func show_offer(on: bool) -> void
class_name MissionText extends RefCounted         # ui.mission.* strings of an objective and a fail entry
static func objective(o: ObjectiveState) -> String;  static func fail(entry: Dictionary) -> String
static func total_of(o: ObjectiveState) -> int;  static func def_name(id: String) -> String
class_name MissionOutcome extends RefCounted      # the Results block and the medal (02 s16.2)
static func medal(states: Array[ObjectiveState], won: bool, elapsed_s: float, par_s: float, assisted: bool) -> StringName
static func summary(s: MissionSession) -> Dictionary        # {id, title_key, won, lost_by, objectives, time_s, par_s, medal}
class_name CampaignProgress extends RefCounted    # user://campaign.cfg: the best medal of each mission
const DEFAULT_PATH: String;  static var path: String              # test seam
static func is_complete(stem: StringName) -> bool;  static func medal_of(stem: StringName) -> StringName
static func record(stem: StringName, medal: StringName) -> Error
```

## Invariants

- M1: a mission never adds a step: everything happens immediately before a step or after its drain, and nothing is placed
  between a drain and a save.
- M2: a load calls neither `place_start` nor `set_tag`; scripts are bound before `SimWorld.deserialize`; the run after a
  load stays byte-identical to the uninterrupted one.
- M3: the `trainer` is possessed before the first step and when a new one replaces a lost one, unless the player flies
  something else or released on purpose: then it is offered. A load never re-deals the saved one.
- M4: the mission ends once: by the runtime, else by the sim's MATCH_END (winning team = the player's is a win).
- M5: the save block is `{id, hash, assists, spawner, runtime (base64), trainer, offer, released, sim_winner, prompts}`;
  a save whose `hash` is not the mission file's is refused.
- M6: while the tutorial skip is offered, holding R3 opens no ping wheel.
- M7: a first run whose mission cannot start returns to the menu with one plain line that says so.
- M9: the medal and the unlock are recorded the moment the result is WON, whatever the screen does next.
- M10: an offered trainer is taken by the button, Enter or D-pad up; the offer and the skip free a captured pointer.
- M8: skirmish and online matches take none of this code.

## Test entry points

- `godot/test/unit/app/mission/test_mission_match.gd` (controller: won, failed, save / load, trainer, MATCH_END, medals)
- `godot/test/unit/app/mission/test_mission_flow.gd` (real screens: campaign -> briefing -> match -> results, prompter,
  pause save and Continue, first run). Fixtures `m0*.json` beside them.

## Open items

- needs FEAT-37: pilot-assist wingmen (02 s16.2) are not placed by any host, so the "pilot" toggle is hidden.
- needs net (NET-40): the drained funnel records (`MissionUi.funnel_records`) have no sink.
