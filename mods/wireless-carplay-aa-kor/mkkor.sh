#!/bin/sh
# Host-only builder (not a head-unit script); keep the documented entry point.
case $0 in */*) here=${0%/*} ;; *) here=. ;; esac
exec sh "$here/tools/mkkor.sh" "$@"
