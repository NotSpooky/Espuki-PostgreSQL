#!/bin/sh
# Builds the tests as native programs and compares what they print with the files in tests/expected.
#
#   tests/run.sh <espuki> <IP address of a test server>
#
# The server needs the user `postgres` with the password `only-for-tests`, and the tests only make temporary tables in
# it. `UPDATE=1 tests/run.sh ...` writes the expected files again.
set -u
espuki=$1
address=$2
cd "$(dirname "$0")/.." || exit 1
build=$(mktemp -d)
trap 'rm -r "$build"' EXIT
run_test() {
  name=$1
  "$espuki" build "tests/$name.espuki" "$build/$name" > "$build/$name.log" 2>&1 || { echo "FAILED to build $name"; cat "$build/$name.log"; return 1; }
  timeout 60 "$build/$name" "$address" > "$build/$name.out" 2>&1 || echo "exit status $?" >> "$build/$name.out"
  # The address is the only part that differs between servers.
  sed "s/$address/SERVER/g" "$build/$name.out" > "$build/$name.txt"
  [ "${UPDATE:-0}" = 1 ] && cp "$build/$name.txt" "tests/expected/$name.txt"
  if diff "tests/expected/$name.txt" "$build/$name.txt"; then echo "passed $name"; else echo "FAILED $name"; return 1; fi
}
pids=""
for name in login values statements refusals transactions pool; do
  run_test "$name" &
  pids="$pids $!"
done
status=0
for pid in $pids; do wait "$pid" || status=1; done
exit "$status"
