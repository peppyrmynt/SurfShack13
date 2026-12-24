#!/bin/bash

./InstallDeps.sh

set -e
set -x

#load dep exports
#need to switch to game dir for Dockerfile weirdness
original_dir=$PWD
cd "$1"
. dependencies.sh
cd "$original_dir"


# update rust-g
if [ ! -d "rust-g" ]; then
	echo "Cloning rust-g..."
	git clone https://github.com/tgstation/rust-g
	cd rust-g
	~/.cargo/bin/rustup target add i686-unknown-linux-gnu
else
	echo "Fetching rust-g..."
	cd rust-g
	git fetch
	~/.cargo/bin/rustup target add i686-unknown-linux-gnu
fi

echo "Deploying rust-g..."
git checkout "$RUST_G_VERSION"
env PKG_CONFIG_ALLOW_CROSS=1 ~/.cargo/bin/cargo build --ignore-rust-version --release --target=i686-unknown-linux-gnu
mv target/i686-unknown-linux-gnu/release/librust_g.so "$1/librust_g.so"
cd ..

#
cd "$original_dir"
# update dreamluau
if [ ! -d "dreamluau" ]; then
	echo "Cloning dreamluau..."
	git clone "https://github.com/$DREAMLUAU_REPO"
	cd dreamluau
else
	echo "Fetching dreamluau..."
	cd dreamluau
	git fetch
fi

echo "Deploying DreamLuaU..."
git checkout "$DREAMLUAU_VERSION"
# The old meowtonin dependency fails to compile with newer never-type inference.
# Install a compatible compiler just for DreamLuaU; do not change rust-g's toolchain.
~/.cargo/bin/rustup toolchain install "$DREAMLUAU_RUST_VERSION" --profile minimal --target i686-unknown-linux-gnu
env PKG_CONFIG_ALLOW_CROSS=1 ~/.cargo/bin/cargo "+$DREAMLUAU_RUST_VERSION" build --locked --release --target=i686-unknown-linux-gnu
mv target/i686-unknown-linux-gnu/release/libdreamluau.so "$1/libdreamluau.so"
cd ..

# compile tgui
echo "Compiling tgui..."
cd "$1"
env TG_BOOTSTRAP_CACHE="$original_dir" TG_BOOTSTRAP_NODE_LINUX=1 CBT_BUILD_MODE="TGS" tools/bootstrap/node tools/build/build.js

# voice chat shit
echo "Building socket lib..."
cd "$1/voicechat/pipes/unix"
make TGS_INSTANCE_ROOT="$TGS_INSTANCE_ROOT" BYOND_VERSION="$3"

echo "Testing Python voicechat..."
cd "$1"
python3 -m unittest discover -s voicechat/tests -v
