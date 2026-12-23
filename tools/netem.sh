#!/usr/bin/env bash
# tc netem on the loopback interface with the 04 s15.1 presets (NET-24), for real-transport tests on Linux.
# The numbers mirror FaultModel.preset (godot/src/net/fault_model.gd); tools/tests/test_netem.py fails when they differ.
# netem delays every packet once per direction, so the delay here is FaultModel's one-way latency_ms: half of the round
# trip 04 s15.1 states (R0 A-193).
# reorder differs: netem sends the chosen packet with no delay (about one delay early); FaultModel delivers it after
# the next one. Same number, stronger effect here: the early packet makes the snapshots it overtakes stale.
#
# usage: tools/netem.sh print PRESET              the netem arguments only; touches nothing
#        tools/netem.sh apply PRESET              install the qdisc (LAN removes it)
#        tools/netem.sh clear                     remove it (ok when none is installed)
#        tools/netem.sh run PRESET -- CMD ...     apply, run CMD as the calling user, always clear; CMD's exit code
# PRESET: LAN GOOD TARGET BAD MOBILE_SWITCH TAB_STALL. The last two also black out the link for a window counted from
# the start of CMD (tick / 30 s), so only `run` takes their blackout; `apply` installs their base link.
# env:    NETEM_DEV (default lo), NETEM_TC (default: tc, through `sudo -n` when not root)
# exit:   0 ok, 2 usage, 3 tc missing or refused (no CAP_NET_ADMIN, no sch_netem)
set -euo pipefail

DEV="${NETEM_DEV:-lo}"

die() { echo "netem.sh: $2" >&2; exit "$1"; }
usage() { die 2 "usage: netem.sh print|apply PRESET | clear | run PRESET -- CMD..."; }

# Sets ARGS (netem arguments, empty for LAN), BLACKOUT_AT_S and BLACKOUT_S (0 = none).
preset() {
	ARGS="" BLACKOUT_AT_S=0 BLACKOUT_S=0
	case "${1:-}" in
		LAN) ;;
		GOOD) ARGS="delay 20ms 5ms loss 0.5%" ;;
		TARGET) ARGS="delay 50ms 15ms loss 3% reorder 1%" ;;
		BAD) ARGS="delay 125ms 40ms loss 5% reorder 2% duplicate 0.5%" ;;
		MOBILE_SWITCH) ARGS="delay 50ms 15ms loss 3% reorder 1%" BLACKOUT_AT_S=30 BLACKOUT_S=4 ;;
		TAB_STALL) ARGS="delay 20ms 5ms loss 0.5%" BLACKOUT_AT_S=40 BLACKOUT_S=45 ;;
		*) die 2 "unknown preset '${1:-}'" ;;
	esac
}

tc_cmd() {
	local -a tc
	if [ -n "${NETEM_TC:-}" ]; then
		tc=("$NETEM_TC")
	elif [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
		tc=(sudo -n tc)
	else
		tc=(tc)
	fi
	"${tc[@]}" "$@"
}

clear_qdisc() {
	tc_cmd qdisc del dev "$DEV" root >/dev/null 2>&1 || true
	if tc_cmd qdisc show dev "$DEV" | grep -q netem; then
		die 3 "could not remove the netem qdisc on $DEV"
	fi
}

set_netem() {
	# word splitting of $1 is intended: it is the netem argument list
	# shellcheck disable=SC2086
	tc_cmd qdisc replace dev "$DEV" root netem $1 || die 3 "tc refused: netem $1 on $DEV"
}

apply() {
	tc_cmd qdisc show dev "$DEV" >/dev/null || die 3 "cannot run tc on $DEV"
	if [ -z "$ARGS" ]; then clear_qdisc; else set_netem "$ARGS"; fi
}

mode="${1:-}"
case "$mode" in
	print)
		[ $# -eq 2 ] || usage
		preset "$2"
		echo "$ARGS"
		if [ "$BLACKOUT_S" -gt 0 ]; then echo "blackout at ${BLACKOUT_AT_S}s for ${BLACKOUT_S}s"; fi
		;;
	apply)
		[ $# -eq 2 ] || usage
		preset "$2"
		apply
		tc_cmd qdisc show dev "$DEV"
		;;
	clear)
		[ $# -eq 1 ] || usage
		clear_qdisc
		;;
	run)
		[ $# -ge 4 ] && [ "$3" = "--" ] || usage
		preset "$2"
		shift 3
		trap clear_qdisc EXIT
		apply
		tc_cmd qdisc show dev "$DEV"
		if [ "$BLACKOUT_S" -gt 0 ]; then
			(
				sleep "$BLACKOUT_AT_S"
				set_netem "loss 100%"
				sleep "$BLACKOUT_S"
				set_netem "$ARGS"
			) &
			blackout=$!
			trap 'kill "$blackout" 2>/dev/null || true; wait "$blackout" 2>/dev/null || true; clear_qdisc' EXIT
		fi
		"$@"
		;;
	*) usage ;;
esac
