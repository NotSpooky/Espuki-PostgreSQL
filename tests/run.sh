#!/bin/sh
# Builds the tests as native programs and compares what they print with the files in tests/expected.
#
#   tests/run.sh <espuki> <IP address of a test server>
#
# The server needs the user `postgres` with the password `only-for-tests`, and the tests only make temporary tables in
# it. `UPDATE=1 tests/run.sh ...` writes the expected files again. The test of the encryption needs OpenSSL and Perl.
set -u
espuki=$1
address=$2
cd "$(dirname "$0")/.." || exit 1
build=$(mktemp -d)
relays=""
trap 'for relay in $relays; do kill "$relay"; done; rm -r "$build"' EXIT

# An authority that signs a certificate for `localhost`, and three relays that encrypt with it in front of the server.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj '/CN=Test authority' \
  -keyout "$build/authority.key" -out "$build/authority.pem" 2> "$build/openssl.log" &&
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj '/CN=localhost' \
    -addext 'subjectAltName=DNS:localhost' -addext 'basicConstraints=critical,CA:FALSE' \
    -CA "$build/authority.pem" -CAkey "$build/authority.key" \
    -keyout "$build/server.key" -out "$build/server.pem" 2>> "$build/openssl.log" || { cat "$build/openssl.log"; exit 1; }
for mode in strongest usual early; do
  perl tests/encrypting_relay.pl "$address" "$build/server.pem" "$build/server.key" "$mode" \
    > "$build/$mode.port" 2> "$build/$mode.log" &
  relays="$relays $!"
done
for mode in strongest usual early; do
  while [ ! -s "$build/$mode.port" ]; do sleep 0.05; done
done

run_test() {
  name=$1
  shift
  "$espuki" build "tests/$name.espuki" "$build/$name" > "$build/$name.log" 2>&1 || { echo "FAILED to build $name"; cat "$build/$name.log"; return 1; }
  timeout 60 "$build/$name" "$address" "$@" > "$build/$name.out" 2>&1 || echo "exit status $?" >> "$build/$name.out"
  # Only the address of the server and the ports of the relays differ between runs.
  sed "s/$address/SERVER/g; s/port $(cat "$build/strongest.port"):/port RELAY:/g; s/port $(cat "$build/usual.port"):/port USUAL:/g" "$build/$name.out" > "$build/$name.txt"
  [ "${UPDATE:-0}" = 1 ] && cp "$build/$name.txt" "tests/expected/$name.txt"
  if diff "tests/expected/$name.txt" "$build/$name.txt"; then echo "passed $name"; else echo "FAILED $name"; return 1; fi
}
pids=""
for name in login values statements refusals transactions pool queries migrations decimals bulk; do
  run_test "$name" &
  pids="$pids $!"
done
run_test encryption "$(cat "$build/strongest.port")" "$(cat "$build/usual.port")" "$(cat "$build/early.port")" \
  "$build/authority.pem" &
pids="$pids $!"
status=0
for pid in $pids; do wait "$pid" || status=1; done
exit "$status"
