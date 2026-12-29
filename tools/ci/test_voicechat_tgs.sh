#!/bin/bash
set -uo pipefail

# Checks that voicechat works on a TGS instance that has just launched the game. Run by the TGS Test Suite.
#
#   test_voicechat_tgs.sh <TGS container> <instance path>
#
# When node starts it tells the game, and the game answers with a ping that node logs. So "byond connected"
# in voicechat.log means Voicechat.sh, node, world/Topic, the socket library and the socket all work.
# Then it relays messages through coturn with a login from node, and checks that an expired one is refused.

container="$1"
log_file="$2/Configuration/EventScripts/voicechat.log"
turn_log_file="$2/Configuration/EventScripts/voicechat_turn.log"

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

# fail <why>
fail() {
	echo "::error::Voicechat: $1"
	echo "--- voicechat.log"
	voice_log || echo "(missing, Voicechat.sh never started node. Its own errors are in the TGS log)"
	echo "--- voicechat.log.old"
	in_tgs cat "$log_file.old" 2>/dev/null
	echo "--- voicechat_turn.log"
	in_tgs tail -n 100 "$turn_log_file" 2>/dev/null
	echo "--- TGS log"
	docker logs --tail 100 "$container" 2>&1
	exit 1
}

# wait_for <seconds> <what> <command...>
wait_for() {
	local deadline=$((SECONDS + $1)) what="$2"
	shift 2
	echo "Waiting until $what..."
	until "$@"; do
		if ((SECONDS >= deadline)); then
			fail "timed out waiting until $what"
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

# Relays messages between two clients with coturn's own test program. Fails if none arrive.
relay_works() {
	local output
	output="$(in_tgs timeout 20 turnutils_uclient -y -n 5 -p 3478 -u "$1" -w "$2" "${@:3}" 127.0.0.1 2>&1)" \
		&& grep -qE 'tot_recv_msgs=[1-9]' <<<"$output"
}

turn_is_running() {
	in_tgs bash -c 'cat /proc/[0-9]*/comm 2>/dev/null | grep -qx turnserver'
}

echo "Testing coturn..."
wait_for 30 "coturn is running" turn_is_running
# create_login <seconds ago>
# Prints a login made by the code of node, with the secret of the running one
create_login() {
	in_tgs bash -c 'cd "/proc/$1/cwd" && export "$(tr "\0" "\n" <"/proc/$1/environ" | grep ^TURN_SECRET=)" && node -e "
		const { startTurn, createLogin } = require(\"./voicechat/node/server/turn.js\");
		const now = Date.now() - process.argv[1] * 1000;
		Date.now = () => now;
		console.log = () => {};
		startTurn(3478, process.env.TURN_SECRET);
		const { username, credential } = createLogin(\"ci\");
		process.stdout.write(username + \" \" + credential + \"\n\");
	" "$2"' _ "$(node_pid)" "$1"
}

read -r username credential <<<"$(create_login 0)"
[ -n "${credential:-}" ] || fail "node could not create a login for coturn"
relay_works "$username" "$credential" || fail "coturn does not relay over UDP"
relay_works "$username" "$credential" -t || fail "coturn does not relay over TCP"
read -r username credential <<<"$(create_login 60)"
relay_works "$username" "$credential" && fail "coturn accepts an expired login"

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
