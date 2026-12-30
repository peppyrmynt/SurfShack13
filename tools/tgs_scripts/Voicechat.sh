#!/bin/bash

# TGS custom event script, triggered by SSvoicechat through world.TgsTriggerEvent("Voicechat", ...).
# TGS always passes the game directory as the first parameter.
#
#   Voicechat.sh <game dir> start <byond port> <node port> <DreamDaemon pid> <turn port> [public ip]
#   Voicechat.sh <game dir> stop
#
# Runs the voicechat server (node), and the TURN relay (coturn) for players who can't connect directly.
# "start" replaces whatever is already running, so it is safe to trigger every round.
# TGS runs this from the instance's EventScripts directory, the pid file and logs are kept there.

set -u

script="$(realpath "${BASH_SOURCE[0]}")"
game_dir="${1:-}"
action="${2:-}"
byond_port="${3:-}"
node_port="${4:-}"
dd_pid="${5:-}"
turn_port="${6:-}"
public_ip="${7:-}"

pid_file="$PWD/voicechat.pid"
log_file="$PWD/voicechat.log"
turn_log_file="$PWD/voicechat_turn.log"
# In a TGS instance this is Configuration/GameStaticFiles/config/turnserver.conf
turn_base_conf="config/turnserver.conf"
# the above with the secret added
turn_conf="$PWD/voicechat_turn.conf"
turn_pid_file="$PWD/voicechat_turn.pid"

die() {
	echo "voicechat: $*" >&2
	exit 1
}

log() {
	echo "[$(date '+%F %T')] $*"
}

# Stops the supervisor, node and coturn, which share a process group.
stop_running() {
	local pid
	pid="$(cat "$pid_file" 2>/dev/null)"
	# The pid may have been reused since, only ever signal our own supervisor.
	if [[ "$pid" =~ ^[0-9]+$ ]] && tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline" | grep -q 'Voicechat\.sh .* supervise '; then
		kill -TERM -- "-$pid" 2>/dev/null
		for _ in {1..50}; do
			kill -0 -- "-$pid" 2>/dev/null || break
			sleep 0.1
		done
		if kill -0 -- "-$pid" 2>/dev/null; then
			echo "voicechat: did not stop when asked, killing it"
			kill -KILL -- "-$pid" 2>/dev/null
		fi
	fi
	rm -f "$pid_file"
}

# keep_running <name> <command...>
# Restarts the command if it crashes, until it exits cleanly or DreamDaemon is gone.
keep_running() {
	local name="$1" failures=0 started code
	shift
	while kill -0 "$dd_pid" 2>/dev/null; do
		log "starting $name for DreamDaemon $dd_pid"
		started=$SECONDS
		"$@"
		code=$?
		if [ "$code" -eq 0 ]; then
			log "$name stopped"
			break
		fi
		# it ran fine for a while, so this is a new problem
		if ((SECONDS - started >= 60)); then
			failures=0
		fi
		failures=$((failures + 1))
		if [ "$failures" -ge 5 ]; then
			log "$name exited with code $code, giving up after $failures failures in a row"
			break
		fi
		log "$name exited with code $code, restarting"
		sleep 2
	done
}

# Prints the addresses for coturn to relay from. If we are behind NAT it can't find out the public one by itself.
turn_address_options() {
	local addresses local_ip
	addresses="$(hostname -I 2>/dev/null | tr ' ' '\n' | grep -E '^[0-9]+(\.[0-9]+){3}$')"
	if ! [[ "$public_ip" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || [ -z "$addresses" ]; then
		return
	fi
	if grep -qxF "$public_ip" <<<"$addresses"; then
		echo "--relay-ip=$public_ip"
		return
	fi
	local_ip="$(head -n 1 <<<"$addresses")"
	echo "--relay-ip=$local_ip"
	echo "--external-ip=$public_ip/$local_ip"
	# relayed players reach each other through this address, turnserver.conf denies private ones
	echo "--allowed-peer-ip=$local_ip"
}

# Runs node, and coturn next to it if it is installed and configured. coturn stops when node does.
supervise() {
	local node_options=() turn_options turn_secret
	cd "$game_dir" || exit 1
	if ! command -v turnserver >/dev/null; then
		log "coturn is not installed, players who can't connect directly won't hear each other"
	elif ! [ -r "$turn_base_conf" ]; then
		# without its settings coturn would relay traffic for anyone
		log "$turn_base_conf is missing, copy it from the repository. Not starting coturn, players who can't connect directly won't hear each other"
	else
		mapfile -t turn_options < <(turn_address_options)
		log "coturn options: ${turn_options[*]:-none, the public address is not known}"
		# node signs logins with this, coturn checks them. Not passed as an option, as anyone on the machine can see those
		turn_secret="$(head -c 32 /dev/urandom | od -An -v -tx1 | tr -d ' \n')"
		rm -f "$turn_conf"
		(umask 077 && { cat "$turn_base_conf" && printf '\nstatic-auth-secret=%s\n' "$turn_secret"; } >"$turn_conf")
		keep_running coturn turnserver -c "$turn_conf" --listening-port="$turn_port" \
			--pidfile="$turn_pid_file" --log-file=stdout "${turn_options[@]}" >"$turn_log_file" 2>&1 &
		node_options=(--turn-port="$turn_port")
		export TURN_SECRET="$turn_secret"
	fi

	keep_running node node voicechat/node/server/main.js --node-port="$node_port" --byond-port="$byond_port" --byond-pid="$dd_pid" "${node_options[@]}"

	# everything we started is in our process group, and so are we
	trap '' TERM
	kill -TERM 0
	wait
}

[ -d "$game_dir" ] || die "game directory '$game_dir' does not exist"

if [ "$action" = "start" ] || [ "$action" = "supervise" ]; then
	for number in "$byond_port" "$node_port" "$dd_pid" "$turn_port"; do
		[[ "$number" =~ ^[0-9]+$ ]] || die "expected <byond port> <node port> <DreamDaemon pid> <turn port>, got '$byond_port' '$node_port' '$dd_pid' '$turn_port'"
	done
fi

case "$action" in
	start)
		command -v node >/dev/null || die "node is not installed, or not in the PATH of TGS"
		# TGS can run events concurrently
		exec 9>"$pid_file.lock"
		flock 9
		stop_running
		[ -f "$log_file" ] && mv -f "$log_file" "$log_file.old"
		[ -f "$turn_log_file" ] && mv -f "$turn_log_file" "$turn_log_file.old"
		# TGS waits until every process holding this script's output closes it, so detach completely.
		setsid bash "$script" "$game_dir" supervise "$byond_port" "$node_port" "$dd_pid" "$turn_port" "$public_ip" </dev/null >"$log_file" 2>&1 9>&- &
		echo $! >"$pid_file"
		echo "voicechat: started, logging to $log_file"
		;;
	stop)
		exec 9>"$pid_file.lock"
		flock 9
		stop_running
		;;
	supervise)
		supervise
		;;
	*)
		die "unknown action '$action'"
		;;
esac
