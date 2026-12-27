#!/usr/bin/env bash
set -Eeuo pipefail

# usage: .lib/err_test.sh
# tests "err.sh" by running scripts which fail in the ways scripts do, and looking at what they say

dir="$(dirname "$(readlink -ve "$BASH_SOURCE")")"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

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

# usage: script 'body'   (runs it as a script of its own, with err.sh, and sets "rc" and "err")
script() {
	{
		echo '#!/usr/bin/env bash'
		echo 'set -Eeuo pipefail'
		echo "source '$dir/err.sh'"
		echo "$1"
	} > "$scratch/s.sh"
	rc=0
	bash "$scratch/s.sh" > /dev/null 2> "$scratch/err" || rc="$?"
	err="$(sed -e "s|$scratch/||g" "$scratch/err")"
}

script 'inner() { false; }
outer() { local x; x="$(inner)"; }
outer'
check 'a failure deep in functions and a command substitution' '1' "$rc"
check '... says where, with the source line and the stack, once, and the command substitution short' "error: s.sh:4: failed with exit code 1 (in inner)
  > inner() { false; }
  command: false
  called from outer (s.sh:5)
  called from main (s.sh:6)
  ... which failed 'x=\"\$(inner)\"' (s.sh:5, exit code 1)" "$err"

script 'ok() { :; }
ok
exit 3'
check 'an exit is not a failure to report' '3 ' "$rc $err"

script 'inner() { false; }
if inner; then :; fi
inner || true
x="$(inner)" || x=handled
r=0; inner || r=$?
echo "$x $r" >&2'
check 'failures which are handled stay quiet' '0 handled 1' "$rc $err"

script 'fails() { return 7; }
fails'
check 'a function which returns a failure shows the line of the call, and not "return"' "error: s.sh:5: failed with exit code 7
  > fails" "$err"

script 'false | cat
echo not reached'
check 'a failed pipeline is reported (pipefail)' '1' "$rc"

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo 'all passed'
