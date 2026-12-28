#!/bin/bash

# TGS custom event script, triggered by SSvoicechat through world.TgsTriggerEvent("Voicechat", ...).
# TGS always passes the game directory as the first parameter.
#
#   Voicechat.sh <game dir> start <byond port> <node port> <DreamDaemon pid>
#   Voicechat.sh <game dir> stop
#
# "start" replaces whatever is already running, so it is safe to trigger every round.
# TGS runs this from the instance's EventScripts directory, the pid file and logs are kept there.

set -u

script="$(realpath "${BASH_SOURCE[0]}")"
game_dir="${1:-}"
action="${2:-}"
byond_port="${3:-}"
node_port="${4:-}"
dd_pid="${5:-}"

pid_file="$PWD/voicechat.pid"
log_file="$PWD/voicechat.log"

die() {
	echo "voicechat: $*" >&2
	exit 1
}

log() {
	echo "[$(date '+%F %T')] $*"
}

# Stops the supervisor and node, which share a process group.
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

# Restarts node if it crashes, until it exits cleanly or DreamDaemon is gone.
supervise() {
	local failures=0 started code
	cd "$game_dir" || exit 1
	while kill -0 "$dd_pid" 2>/dev/null; do
		log "starting node"
		started=$SECONDS
		node voicechat/node/server/main.js --node-port="$node_port" --byond-port="$byond_port" --byond-pid="$dd_pid"
		code=$?
		if [ "$code" -eq 0 ]; then
			log "node stopped"
			break
		fi
		# it ran fine for a while, so this is a new problem
		if ((SECONDS - started >= 60)); then
			failures=0
		fi
		failures=$((failures + 1))
		if [ "$failures" -ge 5 ]; then
			log "node exited with code $code, giving up after $failures failures in a row"
			break
		fi
		log "node exited with code $code, restarting"
		sleep 2
	done
	# (pid file cleanup unchanged)
}

[ -d "$game_dir" ] || die "game directory '$game_dir' does not exist"

if [ "$action" = "start" ] || [ "$action" = "supervise" ]; then
	for number in "$byond_port" "$node_port" "$dd_pid"; do
		[[ "$number" =~ ^[0-9]+$ ]] || die "expected <byond port> <node port> <DreamDaemon pid>, got '$byond_port' '$node_port' '$dd_pid'"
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
		# TGS waits until every process holding this script's output closes it, so detach completely.
		setsid bash "$script" "$game_dir" supervise "$byond_port" "$node_port" "$dd_pid" </dev/null >"$log_file" 2>&1 9>&- &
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
