#!/usr/bin/env bash
set -Eeuo pipefail

# usage: .lib/fetch_test.sh
# tests "fetch.sh" against a small server (of perl, which is what has the sockets) which fails the first few requests with a status of our choosing

dir="$(dirname "$(readlink -ve "$BASH_SOURCE")")"
source "$dir/fetch.sh"
export FETCH_RETRY_DELAY=1

scratch="$(mktemp -d)"
server=
stop_server() {
	if [ -n "$server" ]; then
		kill "$server" 2>/dev/null || :
		wait "$server" 2>/dev/null || :
		server=
	fi
}
cleanup() {
	stop_server
	rm -rf "$scratch"
}
trap cleanup EXIT

cat > "$scratch/server.pl" <<'EOPERL'
use strict; use warnings; use IO::Socket::INET;
my ($port, $fails, $code) = @ARGV;
my $srv = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 5, ReuseAddr => 1) or die $!;
my $n = 0;
while (my $c = $srv->accept) {
	while (my $l = <$c>) { last if $l =~ /^\r?\n$/ }
	$n++;
	if ($n <= $fails) { print $c "HTTP/1.1 $code Nope\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" }
	else { print $c "HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nok\n" }
	close $c;
	last if $n >= 50;
}
EOPERL

port=18090
url="http://127.0.0.1:$port/x"
start_server() { # failures, status
	stop_server
	perl "$scratch/server.pl" "$port" "$1" "$2" &
	server="$!"
	sleep 0.4
}

failures=0
check() { # description, expected, actual
	if [ "$2" = "$3" ]; then
		echo "ok: $1"
	else
		echo "FAIL: $1"
		echo "  expected: $2"
		echo "  actual:   $3"
		failures="$(( failures + 1 ))"
	fi
}

# (a function of its own, so that "|| rc=" makes everything in it a condition as far as "set -e" and the trap go)
run() { rc=0; out="$("$@" 2> "$scratch/err")" || rc="$?"; err="$(< "$scratch/err")"; }

start_server 0 503
run fetch "$url"
check 'a good fetch prints what is there' 'ok' "$out"
check '... and says nothing' '' "$err"

start_server 5 404
run fetch_optional "$url"
check 'something which is not there is 44 for fetch_optional' '44' "$rc"
check '... and nothing is said' '' "$err"
start_server 5 404
run fetch "$url"
check 'and an error for fetch' '1' "$rc"
check '... which says what it was' "error: fetching $url failed (HTTP 404: it is not there)" "$err"

start_server 2 503
run fetch "$url"
check 'a 503 which goes away is retried' 'ok' "$out"
check '... and the retries are said, with the URL' '2' "$(grep -c "^fetch $url: .*Will retry" <<<"$err")"

start_server 9 503
FETCH_RETRIES=2 run fetch "$url"
check 'a 503 which stays gives up' '1' "$rc"
check '... and says what it was' 'yes' "$(grep -q "^error: fetching $url failed (HTTP 503)$" <<<"$err" && echo yes || echo no)"

start_server 1 404
run fetch_optional "$url"
check 'a 404 is not retried (the second request would have been a 200)' '44' "$rc"

stop_server
run fetch "$url"
check 'a refused connection is an error (after its retries)' '1' "$rc"
check '... which names curl' 'yes' "$(grep -q "^error: fetching $url failed (curl exit code 7)$" <<<"$err" && echo yes || echo no)"

echo 'old' > "$scratch/file"
start_server 1 503
run fetch_file "$url" "$scratch/file"
check 'fetch_file puts what is there in the file' 'ok' "$(< "$scratch/file")"
check '... and leaves nothing else behind' '1' "$(find "$scratch" -name 'file*' | wc -l)"
start_server 9 500
FETCH_RETRIES=1 run fetch_file "$url" "$scratch/file"
check 'a fetch_file which fails leaves the file as it was' 'ok' "$(< "$scratch/file")"
check '... and nothing else behind' '1' "$(find "$scratch" -name 'file*' | wc -l)"

# a command which fails twice and then works, counting its tries in a file (a "run" is a subshell, where a variable would be lost)
flaky() { local n; n="$(( $(cat "$scratch/count" 2>/dev/null || echo 0) + 1 ))"; echo "$n" > "$scratch/count"; [ "$n" -gt "$1" ]; }
tries() { cat "$scratch/count"; }
rm -f "$scratch/count"; run retry flaky 2
check 'retry runs a command again until it works' '0 3' "$rc $(tries)"
check '... and says so each time' '2' "$(grep -c '^retry: .* failed with exit code 1; trying again in' <<<"$err")"
rm -f "$scratch/count"; FETCH_RETRIES=2 run retry flaky 9
check 'retry gives up with the exit code of the command (after the retries, so one more try than that)' '1 3' "$rc $(tries)"
rm -f "$scratch/count"; run retry flaky 0
check 'retry says nothing when it works' '' "$err"

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo 'all passed'
