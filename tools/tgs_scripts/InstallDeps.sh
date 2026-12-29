#!/bin/bash

set +e
has_git="$(command -v git)"
has_curl="$(command -v curl)"
has_cargo="$(command -v ~/.cargo/bin/cargo)"
has_sudo="$(command -v sudo)"
has_ytdlp="$(command -v yt-dlp)"
has_pip3="$(command -v pip3)"
has_setsid="$(command -v setsid)"
has_flock="$(command -v flock)"
has_turnserver="$(command -v turnserver)"
set -e
set -x

# apt packages, libssl needed by rust-g but not included in TGS barebones install
# setsid and flock (util-linux) are needed by Voicechat.sh
if ! ( [ -x "$has_git" ] && [ -x "$has_curl" ] && [ -x "$has_pip3" ] && [ -x "$has_setsid" ] && [ -x "$has_flock" ] && [ -f "/usr/lib/i386-linux-gnu/libssl.so" ] ); then
	echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
	echo "!!! HEY YOU THERE, READING THE TGS LOGS READ THIS!!!"
	echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
	echo "We are about to try installing native dependencies, we will use 'sudo' if possible for this, but it may fail because the tgstation-server user doesn't have passwordless sudo."
	echo "WE DO NOT RECOMMEND GRANTING PASSWORDLESS SUDO!!! Instead, install all the dependencies yourself with the following command:"
	echo "............................................................................................................................................"
	echo "sudo apt-get install -y lib32z1 git pkg-config libssl-dev:i386 libssl-dev zlib1g-dev:i386 curl:i386 libclang-dev g++-multilib python3 python3-pip npm make util-linux"
	echo "............................................................................................................................................"
	echo "Attempting to install apt dependencies..."
	if ! [ -x "$has_sudo" ]; then
		dpkg --add-architecture i386
		apt-get update
		apt-get install -y lib32z1 git pkg-config libssl-dev:i386 libssl-dev zlib1g-dev:i386 curl:i386 libclang-dev g++-multilib python3 python3-pip npm make util-linux
	else
		sudo dpkg --add-architecture i386
		sudo apt-get update
		sudo apt-get install -y lib32z1 git pkg-config libssl-dev:i386 libssl-dev zlib1g-dev:i386 curl:i386 libclang-dev g++-multilib python3 python3-pip npm make util-linux
	fi
fi

# install cargo if needed
if ! [ -x "$has_cargo" ]; then
	echo "Installing rust..."
	curl https://sh.rustup.rs -sSf | sh -s -- -y
	. ~/.profile
fi

# install or update yt-dlp when not present, or if it is present with pip3,
# which we assume was used to install it
if ! [ -x "$has_ytdlp" ]; then
	echo "Installing yt-dlp with pip3..."
	pip3 install yt-dlp --break-system-packages
else
	echo "Ensuring yt-dlp is up-to-date with pip3..."
	pip3 install yt-dlp -U --break-system-packages
fi

# coturn relays voicechat for players who can't connect directly
install_coturn() {
	${has_sudo:+sudo} apt-get update && ${has_sudo:+sudo} apt-get install -y coturn || return 1
	# Voicechat.sh runs its own. Debian also starts one right away, which anyone can send traffic through until it is configured
	if [ -d /run/systemd/system ]; then
		${has_sudo:+sudo} systemctl disable --now coturn
	fi
}

# only warn if this fails, the game works without it and must still launch
if ! [ -x "$has_turnserver" ] && ! install_coturn; then
	echo "Could not install coturn. Install it yourself with the following command:"
	echo "sudo apt-get install -y coturn && sudo systemctl disable --now coturn"
fi
