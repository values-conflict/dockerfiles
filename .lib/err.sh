#!/usr/bin/env bash

# source this at the top of a script (after "set -Eeuo pipefail", whose "-E" is what makes the trap work inside functions, command substitutions, and subshells) to have a failure say where it was:
# the line (and the command, when that says more), its exit code, and the whole stack of functions and sourced files that led there, instead of the bare "Process completed with exit code 8" of a step
# (a command in a condition, or before "||", never fails in this sense, so the ones which are expected to fail stay quiet)
# bash runs the trap for a failure only when the script is about to exit because of it, and once for every level it passes through, so the first report of a process is the one which is full (and the deepest, since a command substitution is a process of its own), and the rest of them are short

_err_trap() {
	local rc="$1" i file="${BASH_SOURCE[1]:-?}" line="${BASH_LINENO[0]}"
	# (frame 0 is this function, and frame 1 is where the failing command is: "BASH_LINENO[i - 1]" is the line in frame i from which frame i - 1 was called)
	if [ -n "${_err_reported:-}" ]; then
		return 0
	fi
	_err_reported=1
	case "$BASH_COMMAND" in
		*'$('* | *'`'* | *'<('*)
			# the failure of a command substitution, which reported its own failure already (with the same stack: it inherited it)
			echo >&2 "  ... which failed '$BASH_COMMAND' ($file:$line, exit code $rc)"
			return 0
			;;
	esac
	local in=
	if [ "${FUNCNAME[1]:-main}" != 'main' ] && [ "${FUNCNAME[1]:-main}" != 'source' ]; then
		in=" (in ${FUNCNAME[1]})"
	fi
	echo >&2 "error: $file:$line: failed with exit code $rc$in"
	# (the line itself, since the command of a function which returned a failure is the last one it ran, and not the call: "return 1")
	local text=
	if [ -r "$file" ]; then
		text="$(sed -n "${line}p" "$file")" || text=
		text="${text#"${text%%[![:space:]]*}"}"
	fi
	if [ -n "$text" ]; then
		echo >&2 "  > $text"
	fi
	case "$BASH_COMMAND" in
		return | return\ * | exit | exit\ *) ;;
		*) if [ "$BASH_COMMAND" != "$text" ]; then echo >&2 "  command: $BASH_COMMAND"; fi ;;
	esac
	for (( i = 2; i < ${#FUNCNAME[@]}; i++ )); do
		echo >&2 "  called from ${FUNCNAME[i]} (${BASH_SOURCE[i]:-?}:${BASH_LINENO[i - 1]})"
	done
}
trap '_err_trap "$?"' ERR
