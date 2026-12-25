#!/bin/sh

set -eu

# Build the snow drift model as a macOS executable and run its tests. Set
# SNOW_DRIFT_RENDER_DIR to a folder to also get pictures of a few drifts.
test_repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
test_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/apollo-snow-drift-tests.XXXXXX")
test_binary="$test_build_dir/snow_drift_tests"
trap 'rm -f -- "$test_binary"; rmdir -- "$test_build_dir"' EXIT HUP INT TERM

xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -framework Foundation -framework CoreGraphics -framework ImageIO \
    -I "$test_repo_root/src" \
    "$test_repo_root/src/ApolloSnowDriftModel.m" \
    "$test_repo_root/tests/snow_drift_tests.m" \
    -o "$test_binary"

"$test_binary"
