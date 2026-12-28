#!/bin/bash
set -uo pipefail

# Checks that voicechat works on a TGS instance that has just launched the game. Run by the TGS Test Suite.
#
#   test_voicechat_tgs.sh <TGS container> <instance path>
#
# When node starts it tells the game, and the game answers with a ping that node logs. So "byond connected"
# in voicechat.log means Voicechat.sh, node, world/Topic, the socket library and the socket all work.

container="$1"
log_file="$2/Configuration/EventScripts/voicechat.log"

in_tgs() {
	docker exec "$container" "$@"
}

voice_log() {
	in_tgs cat "$log_file" 2>/dev/null
}

count_connections() {
	voice_log | grep -c '^byond connected$'
}

node_pid() {
	# the container may not have ps or pkill
	in_tgs bash -c 'for p in /proc/[0-9]*; do
		tr "\0" " " 2>/dev/null <"$p/cmdline" | grep -q "^[^ ]*node voicechat/node/server/main\.js " && echo "${p#/proc/}"
	done; true'
}

# TGS also runs the game briefly to validate a deployment, don't mistake that log for the launched game's
game_is_running() {
	local dd_pid
	dd_pid="$(voice_log | sed -n 's/.*starting node for DreamDaemon \([0-9]*\)$/\1/p' | tail -n 1)"
	[ -n "$dd_pid" ] && in_tgs test -d "/proc/$dd_pid"
}

# wait_for <seconds> <what> <command...>
wait_for() {
	local deadline=$((SECONDS + $1)) what="$2"
	shift 2
	echo "Waiting until $what..."
	until "$@"; do
		if ((SECONDS >= deadline)); then
			echo "::error::Voicechat: timed out waiting until $what"
			echo "--- voicechat.log"
			voice_log || echo "(missing, Voicechat.sh never started node. Its own errors are in the TGS log)"
			echo "--- voicechat.log.old"
			in_tgs cat "$log_file.old" 2>/dev/null
			echo "--- TGS log"
			docker logs --tail 100 "$container" 2>&1
			exit 1
		fi
		sleep 2
	done
}

connected() {
	game_is_running && (($(count_connections) >= 1))
}

reconnected() {
	(($(count_connections) > connections_before))
}

wait_for 300 "node and the game are connected" connected

connections_before="$(count_connections)"
old_pid="$(node_pid)"
if ! [[ "$old_pid" =~ ^[0-9]+$ ]]; then
	echo "::error::Voicechat: expected exactly one node process, found: '${old_pid//$'\n'/ }'"
	exit 1
fi

echo "Killing node ($old_pid)..."
in_tgs bash -c "kill -KILL $old_pid" || exit 1
wait_for 60 "node is restarted and connected again" reconnected

echo "Voicechat works"
voice_log
