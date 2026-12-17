#!/bin/sh
set -eu
account_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
account_build=$(mktemp -d "${TMPDIR:-/tmp}/apollo-duo-account.XXXXXX")
trap 'rm -rf -- "$account_build"' EXIT HUP INT TERM
xcrun --sdk macosx clang -fobjc-arc -Wall -Wextra -Werror -fsanitize=address,undefined \
    -framework Foundation -framework CoreGraphics -I"$account_root/src" \
    "$account_root/src/ApolloDuoAccountNavigation.m" "$account_root/tests/duo_account_navigation_tests.m" \
    -o "$account_build/duo_account_navigation_tests"
"$account_build/duo_account_navigation_tests"
