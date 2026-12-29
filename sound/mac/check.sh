#!/bin/sh
# Checks the speaker's C without a sound: the callback can't block (the compiler proves it), the
# threads don't race (ThreadSanitizer), no byte is misused, a real audio unit gets its samples, and
# headphones may vanish in any way (devices.c, with a Core Audio of its own).
set -e
cd "$(dirname "$0")"
out="${TMPDIR:-/tmp}/sound-check"
mkdir -p "$out"
flags="-std=gnu17 -g -Wall -Wextra -framework AudioToolbox -framework CoreAudio"
clang $flags -O2 -Wfunction-effects -Werror=function-effects check.c -o "$out/plain" && "$out/plain"
clang $flags -O1 -fsanitize=thread check.c -o "$out/thread" && "$out/thread"
clang $flags -O1 -fsanitize=address,undefined check.c -o "$out/address" && "$out/address"
clang $flags -O1 -fsanitize=address,undefined devices.c -o "$out/devices" && "$out/devices"
clang $flags -Wno-nonnull -framework Foundation -O1 -fsanitize=address,undefined taps.m -o "$out/taps" && "$out/taps"
