#!/bin/sh

#Project dependencies file
#Final authority on what's required to fully build the project

# byond version
export BYOND_MAJOR=516
export BYOND_MINOR=1667

#rust_g git tag
export RUST_G_VERSION=3.3.0

#node version
export NODE_VERSION_LTS=22.11.0

# SpacemanDMM git tag
export SPACEMAN_DMM_VERSION=suite-1.11

# Python version for mapmerge and other tools
export PYTHON_VERSION=3.9.0

#dreamluau repo
export DREAMLUAU_REPO="tgstation/dreamluau"

#dreamluau git tag
export DREAMLUAU_VERSION=0.1.2

# Rust version for building dreamluau, its meowtonin dependency does not compile on newer ones.
# Remove this once dreamluau is updated
export DREAMLUAU_RUST_VERSION=1.85.1

#hypnagogic repo
export CUTTER_REPO=spacestation13/hypnagogic

#hypnagogic git tag
export CUTTER_VERSION=v4.0.0
