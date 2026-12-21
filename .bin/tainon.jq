# every decision tainon makes lives here as a pure function, and .bin/tainon is only glue
# docs: tainon.md
# tests: jq -L .bin --run-tests .bin/tainon.jqtest

# errors are plain jq errors so they can be caught (and tested), and the command line wraps its calls in guarded() to print them and exit
def guarded(f):
	try f catch (
		"error: \(.)\n"
		| halt_error(1)
	)
;

# closures (not $params), so the message is only evaluated when the check fails
def must(cond; msg):
	if cond then . else error(msg) end
;

# ---- paths ----

# $path relative to $dir (empty when they are the same), or null when $path is neither $dir nor under it
def rel_to($dir; $path):
	must([ $dir, $path | type ] == [ "string", "string" ]; "rel_to needs two strings, not \([ $dir, $path ] | tojson)")
	| if $path == $dir then
		""
	elif $dir == "/" then
		$path[1:]
	elif $path | startswith($dir + "/") then
		$path[($dir | length) + 1:]
	else
		null
	end
;

def under($dir; $path):
	rel_to($dir; $path) != null
;

def path_join($a; $b):
	if $b == "" then
		$a
	elif $a == "/" then
		"/" + $b
	else
		$a + "/" + $b
	end
;

# a path we are willing to put in a --mount: absolute, nothing that breaks its CSV (or a line), and no ".." (under() and rel_to() compare strings, so a path has to be in its canonical form)
def ok_path:
	type == "string"
	and test("^/[^,\"\\n\\r]*$")
	and ((split("/") | index("..")) == null)
;

# ---- validators (values spliced into generated files) ----

# a word that is safe to splice into a --mount field, a FROM line, or a docker argument: no leading dash, and nothing a CSV, a quoted string, or a Dockerfile expansion could act on (docker itself judges whether it is a valid reference)
def re_token:
	"^[^-[:space:][:cntrl:],\"'\\\\`$][^[:space:][:cntrl:],\"'\\\\`$]*$"
;

# passwd only forbids a colon and a newline, and real hosts have uppercase, dotted, and domain-style names
def re_user:
	"^[^:[:space:][:cntrl:]]+$"
;

# anything apt accepts as a package argument (name=version, name/release, globs) except an option, since a name is quoted and not validated any further
def re_apt:
	"^[^-[:space:][:cntrl:]][^[:space:][:cntrl:]]*$"
;

def re_env_name:
	"^[_a-zA-Z][0-9_a-zA-Z]*$"
;

# a graft path only needs to be absolute and fit on one line, since it is quoted when it is used
def re_graft:
	"^/[^\\n\\r]+$"
;

# what a name is made of, because the same text ends up in an image tag, a container name, and a hostname, and a hostname is the strictest of them (lowercase letters, digits, and single hyphens)
def slug_part:
	ascii_downcase
	| gsub("[^0-9a-z]+"; "-")
	| gsub("^-+|-+$"; "")
;

# what an explicit .name has to look like (slug_part leaves exactly this alone), and the longest slug there is
def re_name:
	"^[0-9a-z]+(-[0-9a-z]+)*$"
;

def slug_max:
	48
;

# how many trailing directories name a project that has no .name (a place like /mnt/data/org/acme/web is "acme-web")
def slug_tail:
	2
;

# a .name has to be this (a refused name is better than a fixed one, since the file is the one that has to change)
def check_name($dir):
	must(test(re_name); "'\($dir)/.tainon.jq': .name must be lowercase letters and digits with single hyphens between them (got \(tojson))")
	| must(length <= slug_max; "'\($dir)/.tainon.jq': .name may be at most \(slug_max) characters (got \(length))")
;

# the last few directories of a path ("/" between them), as one name
def slug_path:
	split("/")
	| map(slug_part | select(. != ""))
	| .[-slug_tail:]
	| join("-")
;

# the slug names a project: it is the whole of an image tag, most of a container name, and most of a hostname
# a .name renames its own directory, so a project that has one (in its own file or the nearest one above it) is that name and then the last few directories below the directory that has it ($sub, with "/" between them, and nothing for that directory itself)
# otherwise it is the home's key and then the last few directories of the project's place in that home ($rel), and the home's key is left out for the default home since it says nothing there, unless that leaves nothing (the project is the home itself)
# a long one keeps its end, because the last directory is the one that says the most
def make_slug($name; $sub; $home; $defaultHome; $rel; $dir):
	(
		if $name != null then
			[ $name, ($sub | slug_path) ]
			| map(select(. != ""))
			| join("-")
		else
			($rel | slug_path) as $path
			| ($home | slug_part) as $key
			| if $path == "" then
				$key
			elif $home == $defaultHome then
				$path
			else
				"\($key)-\($path)"
			end
		end
	)
	| .[-slug_max:]
	| gsub("^-+"; "")
	| must(. != ""; "cannot make a name for '\($dir)' (set .name in '\($dir)/.tainon.jq')")
;

# ---- command line ----

# "claude" is a tool (run as <prefix>/claude), and anything containing "/", ":", or "@" is an image reference whose last path component names the tool
def base_config($ref; $user):
	(
		if $ref | test("[/:@]") then
			{
				tool: (
					$ref
					# the digest goes first, then everything up to the last component (a registry port is never in it), then the tag
					| sub("@.*$"; "")
					| split("/")
					| last
					| sub(":.*$"; "")
				),
				cliImage: $ref,
			}
		else
			{ tool: $ref, cliImage: null }
		end
	)
	+ {
		prefix: "tainon",
		env: { USER: $user },
		apt: [],
		tools: {},
	}
;

# ---- the .tainon.jq chain ----

# keys an in-tree (agent-writable) file may influence, and everything else is reset to its value from before the stage (a set, so the order does not matter, and it is alphabetical)
def intree_keys:
	[ "apt", "at", "dockerfile", "env", "home", "mount", "name", "tools" ]
;

# only the named keys of an object
def only($keys):
	with_entries(select(IN(.key; $keys[])))
;

# `.` is what a file produced, and $before is what it was given: the file keeps the keys it is allowed to set, and everything else is exactly as it was
def guard($before):
	($before | del(.[intree_keys[]]))
	+ only(intree_keys)
;

# the config for this one tool: its entry in .tools (only the keys the tier may set) is folded over the top level and removed, so nothing after this has to know about .tools
def fold_tool($keys):
	.tool as $tool
	| must($tool | type == "string"; "the config has no tool")
	| (
		(.tools // {})
		| must(type == "object"; ".tools must be an object")
		| .[$tool] // {}
		| must(type == "object"; ".tools.\($tool) must be an object")
		| only($keys)
	) as $t
	| if $t.env == null then
		.
	else
		.env = (
			(.env // {})
			| must(type == "object"; ".env must be an object")
			+ ($t.env | must(type == "object"; ".tools.\($tool).env must be an object"))
		)
	end
	| if $t.apt == null then
		.
	else
		.toolApt = (
			(.toolApt // [])
			+ ($t.apt | must(type == "array"; ".tools.\($tool).apt must be an array of strings"))
		)
	end
	| if $t.image == null then . else .image = $t.image end
	| if $t.graft == null then . else .graft = $t.graft end
	| del(.tools)
;

# a place in the container that a file wrote down, recorded with the directory it was written for
def is_place:
	type == "object"
	and keys == [ "dir", "path" ]
	and (.path | type == "string")
	and (.dir == null or (.dir | type == "string"))
;

# a relative place in .mount is relative to what wrote it (the directory of the file, so "./library" in music/.tainon.jq is music/library, as .dockerfile is), and .mount is merged down the chain, so each relative string is recorded here as { dir, path } with its writer's directory (null for the host tier, whose relative places are under the home mount point), and plan works out where that directory is in the container
# an object is only kept when it is exactly what the file was given ($given is the .mount it started with), so a file cannot make up another directory to be relative to
def mark_places($dir; $given):
	if (.mount | type) != "object" then
		.
	else
		(if ($given | type) == "object" then $given else {} end) as $was
		| .mount |= with_entries(
			.key as $name
			| .value |= (
				if type == "string" and (startswith("/") | not) then
					{ $dir, path: . }
				elif type == "object" then
					must(. == $was[$name]; ".mount.\($name) must be true, false, or a path in the container")
				else
					.
				end
			)
		)
	end
;

# the host tier is trusted and may set anything, except that .at, .dockerfile, .name, and .recs only mean something for an in-tree file, and its .home is the default for a directory that names none
def host_stage($file):
	must(type == "object"; "'\($file)' must produce an object (got \(type))")
	| del(.at, .dockerfile, .name)
	| .recs = []
	| .defaultHome = (.home // null)
	| del(.home)
	| try mark_places(null; {}) catch error("'\($file)': \(.)")
	| fold_tool([ "env", "apt", "image", "graft" ])
;

# the host tier's homes as a flat list (name, path, name, path, and so on), which is what Bash walks to resolve each path
def homes_list:
	(.homes // {})
	| must(type == "object"; ".homes must be an object")
	| to_entries[]
	| .key as $name
	| $name, (.value | must(type == "string"; ".homes.\($name) must be a path"))
;

# `.` is a file's output and $before is the config it was given (flat for the tool, and without .at, .dockerfile, .home, and .name)
# .at, .dockerfile, .home, and .name describe the file's own directory, so they are recorded per file and their values are never copied down (a subdirectory gets their effect by position, from the records, in discover and plan; a .home that differs from the one the directory resolved to is refused later, by plan, and so is a bad .name)
def stage($before; $dir; $hasDockerfile):
	must(type == "object"; "'\($dir)/.tainon.jq' must produce an object (got \(type))")
	| guard($before)
	| try fold_tool([ "env", "apt" ]) catch error("'\($dir)/.tainon.jq': \(.)")
	| try mark_places($dir; $before.mount) catch error("'\($dir)/.tainon.jq': \(.)")
	| {
		$dir,
		at: (.at // null),
		dockerfile: (
			.dockerfile
			// (if $hasDockerfile then ".tainon.dockerfile" else null end)
		),
		home: (
			.home // null
			| must(. == null or type == "string"; "'\($dir)/.tainon.jq': .home must be a string")
		),
		name: (
			.name // null
			| must(. == null or type == "string"; "'\($dir)/.tainon.jq': .name must be a string")
		),
	} as $rec
	| del(.at, .dockerfile, .home, .name)
	| .recs = (
		$before.recs
		+ (
			if $rec.at != null or $rec.dockerfile != null or $rec.home != null or $rec.name != null then
				[ $rec ]
			else
				[]
			end
		)
	)
;

# ---- home discovery ----
#
# $f.pwd is the resolved $PWD
# $f.homes is { name: { path: <resolved, or null>, file: <has a .tainon.jq> } }
# $f.walk is [ { dir, home } ] for every .tainon.jq from $PWD upward, innermost first (home is the name a file sets itself, or null; only looked up outside every home, because inside one the home is known from $PWD alone)
# $f.defaultHome and $f.hostConfigFile come from the host-tier config

# the deepest home whose path contains $pwd, as { key, value }, or null
def inside_home($homes; $pwd):
	$homes
	| to_entries
	| map(select(.value.path != null and under(.value.path; $pwd)))
	| sort_by(.value.path | length)
	| last
;

# TODO a --home <name|path> operator override (the command line is the operator, so a path is fine there) would replace the home selection below, and is cheap to add once this takes a name or a path, but wait for a real need
# TODO let the host-tier config restrict which home names a given directory may use, since an agent that controls a worktree can name any home the operator defined
def discover($f):
	$f.pwd as $pwd
	| inside_home($f.homes; $pwd) as $inside
	| if $inside != null then
		# inside a home nothing else is required, and the home is the deepest one containing $PWD (plan checks that no file in the chain names a different one)
		$inside.key as $name
		| $inside.value.path as $home
		| {
			mode: "inside",
			$name,
			$home,
			boundary: $home,
			chain: (
				$f.walk
				| map(select(under($home; .dir)) | .dir)
				| reverse
			),
		}
	else
		# outside every home a fragment in $PWD or an ancestor is how a directory opts in
		if ($f.walk | length) == 0 then
			error("'\($pwd)' is outside every home and has no .tainon.jq in it or any parent: this directory has not opted in (try: echo . > .tainon.jq)")
		else
			(
				$f.walk
				| map(select(.home != null))
				| first
			) as $explicit
			| ($explicit // $f.walk[0]) as $boundary
			| ($explicit.home // $f.defaultHome) as $name
			| if $name == null or $name == "" then
				error("no .tainon.jq names a home and the host config has no default .home: add .home = \"<name>\" to '\($boundary.dir)/.tainon.jq', or a default .home to '\($f.hostConfigFile)'")
			else
				$f.homes[$name] as $h
				| if $h == null then
					error("home '\($name)' is not defined in .homes in '\($f.hostConfigFile)'")
				elif $h.path == null then
					error("home '\($name)' does not map to a directory on this host (see .homes in '\($f.hostConfigFile)')")
				else
					{
						mode: "outside",
						$name,
						home: $h.path,
						boundary: $boundary.dir,
						chain: (
							(if $h.file then [ $h.path ] else [] end)
							+ (
								$f.walk
								| map(select(under($boundary.dir; .dir)))
								| map(.dir)
								| reverse
							)
						),
					}
				end
			end
		end
	end
;

# ---- the plan ----
#
# `.` is the config after the whole chain ran, $d comes from discover, and $f holds the facts Bash gathered
# $f has pwd, uid, gid, pid, host, user, tty, tz, hasLocaltime, hasTimezone, and hostConfigDirs

# a place in the container: relative is under $base (the home mount point, or the place of a file's directory), and $what says whose value this is (for the error)
# the result is canonical (no "." or empty segments, no trailing slash), because paths are compared as strings
def norm_dst($path; $base; $what):
	$path
	| must(type == "string"; "\($what) must be a string")
	| must(test("^[^,\"\\n\\r]+$"); "\($what) contains a character that cannot go in a mount")
	| must((split("/") | index("..")) == null; "\($what) may not contain ..")
	| if startswith("/") then . else path_join($base; .) end
	| "/" + (split("/") | map(select(. != "" and . != ".")) | join("/"))
;

def norm_at($at; $homeAt; $dir):
	norm_dst($at; $homeAt; "'\($dir)/.tainon.jq': .at")
;

# ---- named mounts ----
#
# the host tier says what can be mounted (.mounts: a name to { src, dst, rw }), and an in-tree file only picks from that (.mount: a name to true, to the place it wants in the container, or to false to switch it off), so an agent can never name a host path or ask for write access

def mount_keys:
	[ "dst", "rw", "src" ]
;

# one entry of the host's catalog, held to its shape
def mount_entry($name):
	must(type == "object"; ".mounts.\($name) must be an object (src, and optionally dst and rw)")
	| must((keys - mount_keys) == []; ".mounts.\($name) has keys it does not take (\(keys - mount_keys | map(tojson) | join(", "))); it takes \(mount_keys | join(", "))")
	| must(.src | ok_path; ".mounts.\($name).src must be an absolute path with no commas, quotes, newlines, or ..")
	| must(.dst == null or (.dst | type == "string"); ".mounts.\($name).dst must be a path in the container")
	| must(.rw == null or (.rw | type == "boolean"); ".mounts.\($name).rw must be true or false (a mount is read-only unless it says rw: true)")
;

# what this config mounts, as [ { name, src, dst, dstWhat, rw } ] in name order: the project's place wins over the host's, and dst is null when neither says (then it is the same as src)
# the whole catalog is checked, not just what was chosen (so a mistake in the host config shows at once), and a name has to be in it
def mount_specs($hostFile):
	(.mounts // {} | must(type == "object"; ".mounts must be an object (a map of names to mounts)")) as $catalog
	| (.mount // {} | must(type == "object"; ".mount must be an object that picks mounts by name, like .mount.docs = true")) as $chosen
	| ($catalog | with_entries(.key as $name | .value |= mount_entry($name))) as $checked
	| $chosen
	| to_entries
	| map(
		.key as $name
		| .value as $want
		| must($want == null or ($want | type == "boolean" or type == "string" or is_place); ".mount.\($name) must be true, false, or a path in the container")
		| select($want != null and $want != false)
		| must(
			$checked[$name] != null;
			".mount.\($name) names a mount that the host config ('\($hostFile)') does not define in .mounts (\(if ($checked | length) == 0 then "it defines none" else "it defines: \($checked | keys | join(", "))" end))"
		)
		| $checked[$name] as $entry
		| (($want | type) == "string" or ($want | is_place)) as $own
		| {
			$name,
			src: $entry.src,
			dst: (if $own then $want else $entry.dst end),
			dstWhat: (if $own then ".mount.\($name)" else ".mounts.\($name).dst" end),
			rw: ($entry.rw // false),
		}
	)
	| sort_by(.name)
;

# the host path of each chosen mount (name, path, name, path, and so on), which is what Bash walks to resolve each one
def mount_srcs($hostFile):
	[ mount_specs($hostFile)[] | .name, .src ]
;

# where everything is mounted: the home, the boundary directory outside every home, anything that sets .at, and the named mounts (from mount_specs, with $resolved mapping each name to its host path as Bash resolved it, or null when it is not there)
def plan_mounts($d; $recs; $named; $resolved):
	($recs | map({ key: .dir, value: . }) | from_entries) as $byDir
	| (
		$byDir[$d.home].at
		// "/home/user"
		| must(type == "string" and startswith("/"); "the home's .at must be an absolute path")
	) as $homeAtRaw
	| norm_at($homeAtRaw; "/"; $d.home) as $homeAt
	| $byDir[$d.boundary].at as $boundaryAt
	| [
		{ src: $d.home, dst: $homeAt, role: "home" },
		(
			if $d.mode == "outside" then
				{
					src: $d.boundary,
					dst: (
						if $boundaryAt != null then
							norm_at($boundaryAt; $homeAt; $d.boundary)
						else
							$d.boundary
						end
					),
					role: "boundary",
					defaulted: ($boundaryAt == null),
				}
			else
				empty
			end
		),
		(
			$recs[]
			| select(.at != null and .dir != $d.home and ($d.mode != "outside" or .dir != $d.boundary))
			| { src: .dir, dst: norm_at(.at; $homeAt; .dir), role: "extra" }
		),
		empty
	] as $fixed
	# the named mounts go on top of those, and a place a file wrote relative to its own directory is below where that directory is in the container (the deepest mount that holds it, as for the workdir below)
	| (
		$fixed
		+ [
			(
				$named[]
				| . as $n
				| {
					src: ($resolved[$n.name] // error("mount '\($n.name)': '\($n.src)' does not exist on this host (.mounts.\($n.name).src)")),
					dst: (
						if ($n.dst | is_place) then
							norm_dst(
								$n.dst.path;
								(
									if $n.dst.dir == null then
										$homeAt
									else
										$n.dst.dir as $dir
										| $fixed
										| map(select(under(.src; $dir)))
										| sort_by(.src | length)
										| last
										| must(. != null; "internal error: '\($dir)' is not inside any mount")
										| path_join(.dst; rel_to(.src; $dir))
									end
								);
								$n.dstWhat
							)
						elif $n.dst != null then
							norm_dst($n.dst; $homeAt; $n.dstWhat)
						else
							norm_dst($n.src; $homeAt; ".mounts.\($n.name).src")
						end
					),
					role: "mount",
					name: $n.name,
					ro: ($n.rw | not),
					defaulted: ($n.dst == null),
				}
			),
			empty
		]
	) as $mounts
	| (
		$mounts
		| map(.src, .dst)
		| map(select(ok_path | not))
		| first
	) as $badPath
	| (
		$mounts
		| group_by(.dst)
		| map(select(length > 1))
		| first
	) as $dupe
	| if $badPath != null then
		error("path \($badPath | tojson) cannot be used in a mount (commas, quotes, newlines, and .. are not allowed)")
	elif $dupe != null then
		error("two mounts at the same destination '\($dupe[0].dst)': \($dupe | map("'\(.src)'") | join(", "))")
	else
		{ $homeAt, $mounts }
	end
;

def plan($d; $f):
	. as $cfg
	| (
		$cfg.tool
		| must(type == "string" and test(re_token); "invalid tool name \(tojson)")
	) as $tool
	| $cfg.recs as $recs

	# a file in the chain may only name the home the directory resolved to (so an agent cannot redirect later launches), wherever it sits in the chain
	| (
		$recs
		| map(select(.home != null and .home != $d.name))
		| first
	) as $badHome
	| if $badHome != null then
		error("'\($badHome.dir)/.tainon.jq' names home '\($badHome.home)', but '\($f.pwd)' resolves to home '\($d.name)' ('\($d.home)'); remove or correct the name")
	else . end

	# mounts
	| mount_specs($f.hostConfigFile) as $named
	| plan_mounts($d; $recs; $named; $f.mountSrcs // {}) as $pm
	| $pm.mounts as $mounts
	| $pm.homeAt as $homeAt
	# the host config is the directory it is in and wherever it really lives (it may be a symlink), and neither may be somewhere the agent can write
	| $f.hostConfigDirs as $hostDirs
	| (
		$mounts
		| map(
			. as $m
			| $hostDirs[]
			| select(under($m.src; .))
			| { mount: $m, dir: . }
		)
		| first
	) as $hostHit
	| if $hostHit != null then
		error("the host config directory '\($hostHit.dir)' is inside the mounted directory '\($hostHit.mount.src)', so the agent could \(if $hostHit.mount.ro == true then "read" else "edit" end) it; move one of them")
	else . end
	# (a named mount is never where you work or what a project is named for, so a read-only view of a directory cannot take the workdir from the mount that really is it)
	| (
		$mounts
		| map(select(.role != "mount" and under(.src; $f.pwd)))
		| sort_by(.src | length)
		| last
		| must(. != null; "internal error: '\($f.pwd)' is not inside any mount")
	) as $workMount
	| path_join($workMount.dst; rel_to($workMount.src; $f.pwd)) as $workdir

	# user and environment
	| (
		$cfg.env // {}
		| must(type == "object"; ".env must be an object")
		| to_entries
		| map(
			select(.value != null)
			| . as $e
			| {
				key: ($e.key | must(test(re_env_name); "invalid environment variable name \(tojson)")),
				value: (
					$e.value
					| if type == "string" then
						.
					elif type == "number" or type == "boolean" then
						tostring
					else
						error(".env.\($e.key) must be a string (got \(type))")
					end
					| must(test("[\\n\\r]") | not; ".env.\($e.key) contains a newline")
				),
			}
		)
		| from_entries
	) as $envPairs
	| ({ HOME: $homeAt, USER: $f.user } + $envPairs) as $envv
	| ($envv.USER | must(test(re_user); "invalid username \(tojson) (.env.USER must match '\(re_user)')")) as $userName
	| ($envv.HOME | must(test("^/[^:\\n\\r,\"]*$"); "invalid HOME \(tojson)")) as $userHome

	# packages
	| (
		$cfg.apt // []
		| must(type == "array" and all(type == "string"); ".apt must be an array of strings")
		| unique
		| map(must(test(re_apt); "invalid package name \(tojson)"))
	) as $apt
	| (
		$cfg.toolApt // []
		| must(type == "array" and all(type == "string"); ".tools.\($tool).apt must be an array of strings")
		| unique
		| map(must(test(re_apt); "invalid package name \(tojson)"))
	) as $toolApt

	# Dockerfiles: the nearest wins, and they do not compose
	| (
		$recs
		| map(
			select(.dockerfile != null)
			| . as $r
			| (
				$r.dockerfile
				| must(
					type == "string" and (startswith("/") | not) and ((split("/") | index("..")) == null);
					"'\($r.dir)/.tainon.jq': .dockerfile must be a relative path without .."
				)
			) as $rel
			| $r + { path: path_join($r.dir; $rel) }
		)
	) as $dockerfiles
	| ($dockerfiles | last) as $dockerfile
	| $dockerfiles[:-1] as $dockerfilesIgnored

	# images and tags
	| ($cfg.prefix // "tainon" | must(test(re_token); "invalid image prefix \(tojson)")) as $prefix
	| (
		$cfg.cliImage // $cfg.image // "\($prefix)/\($tool)"
		| must(type == "string" and test(re_token); "invalid image reference \(tojson)")
	) as $image
	| (($d.chain | last) // $d.home) as $inner
	| (
		$mounts
		| map(select(.role != "mount" and under(.src; $inner)))
		| sort_by(.src | length)
		| last
		| must(. != null; "internal error: '\($inner)' is not inside any mount")
	) as $innerMount
	| path_join($innerMount.dst; rel_to($innerMount.src; $inner)) as $location
	| (rel_to($homeAt; $location) // $location[1:]) as $slugRel
	# a .name renames its own directory, and what is below it by position: the nearest one at or above the project is the base, and the directories between them follow it
	# (every .name in the chain is checked, so a bad one cannot hide behind a nearer one, and only a directory that is really above the project counts, which leaves out the home's own file for a worktree outside the home)
	| ($recs | map(select(.name != null) | . as $r | $r.name | check_name($r.dir))) as $namesChecked
	| ($recs | map(select(.name != null and under(.dir; $inner))) | last) as $base
	| make_slug(
		$base.name;
		(if $base == null then "" else (rel_to($base.dir; $inner) // "") end);
		$d.name;
		$f.defaultHome;
		$slugRel;
		$inner
	) as $slug

	# the container and its hostname name the session, so they follow where it was launched ($PWD) by the same rules, while the image above follows the config (a directory with no file of its own has the config of the one above it, so it shares that image, but it is still a different session)
	| (rel_to($homeAt; $workdir) // $workdir[1:]) as $runRel
	| ($recs | map(select(.name != null and under(.dir; $f.pwd))) | last) as $runBase
	| make_slug(
		$runBase.name;
		(if $runBase == null then "" else (rel_to($runBase.dir; $f.pwd) // "") end);
		$d.name;
		$f.defaultHome;
		$runRel;
		$f.pwd
	) as $runSlug
	| (($apt | length) > 0 or $dockerfile != null) as $overlay
	| {
		$tool,
		$image,
		# TODO make the workbench swappable from the host tier only (a top-level .workbench image reference defaulting to this, layered by .tools.<name>.workbench like image and graft, never in-tree since a project that needs another base has .tainon.dockerfile): the overlay tag below is tool-independent, so a non-default workbench has to add a sanitized name to it, the dry run's approximated overlay environment has to use the tool's workbench, and the README needs a short contract for a workbench (Debian with apt 2.7 or newer for apt-get dist-clean, GNU tar with --sort, touch -h, printf, and /etc/passwd) with a clear error when it is missing
		workbench: "\($prefix)/workbench",
		$apt,
		$toolApt,
		graft: ($cfg.graft // null),
		dockerfile: ($dockerfile.path // null),
		$overlay,
		$slug,
		$runSlug,
		overlayTag: "tainon:\($slug)",
		finalTag: (
			if $overlay then
				"tainon:\($slug)-\($tool)"
			else
				"tainon:workbench-\($tool)"
			end
		),
		$mounts,
		$workdir,
		env: ($envv + { USER: $userName, HOME: $userHome }),
		user: { name: $userName, uid: $f.uid, gid: $f.gid, home: $userHome },
		warnings: [
			(
				if ($dockerfiles | length) > 1 then
					"more than one .tainon.dockerfile in the chain (Dockerfiles do not compose): using '\($dockerfile.path)', ignoring \($dockerfilesIgnored | map("'\(.path)'") | join(", "))"
				else
					empty
				end
			),
			(
				if $dockerfile != null and ($apt | length) > 0 then
					".apt is ignored because '\($dockerfile.path)' is in use (.tainon.dockerfile and .apt do not compose)"
				else
					empty
				end
			),
			(
				$mounts[]
				| select(.defaulted == true and under($homeAt; .dst))
				| if .role == "mount" then
					"mount '\(.name)' ('\(.src)') would be mounted at its own path, which is inside the home mount point '\($homeAt)' and shadows part of the home; set .mounts.\(.name).dst (or .mount.\(.name) in a project) explicitly to silence this"
				else
					"'\(.src)' would be mounted at its own path, which is inside the home mount point '\($homeAt)' and shadows part of the home; set .at explicitly to silence this"
				end
			),
			# a named mount over the directory you launched from hides it (its own files, a CLAUDE.md, a .tainon.jq), however its dst was chosen, since only a defaulted one is caught above
			(
				$mounts[]
				| select(.role == "mount" and under(.dst; $workdir))
				| "the working directory '\($workdir)' is inside mount '\(.name)' ('\(.src)' at '\(.dst)', \(if .ro == true then "read-only" else "read-write" end)), so what is on the host at '\($f.pwd)' is hidden behind it; give the mount another dst (or launch from elsewhere) to silence this"
			),
			empty
		],
	}
;

# ---- shell ----

# shell code (for eval) that sets one variable per key of an object: a string or number is quoted as needed, a boolean is 1 or empty (so [ -n "$name" ] works), null is empty, and an array becomes a Bash array
def sh_vars:
	to_entries[]
	| .key as $name
	| .value
	| if type == "array" then
		if length == 0 then
			"\($name)=()"
		else
			"\($name)=( \(map(@sh) | join(" ")) )"
		end
	elif type == "boolean" then
		"\($name)=\(if . then 1 else "" end)"
	elif . == null then
		"\($name)="
	else
		"\($name)=\(@sh)"
	end
;

# the home name a file sets for itself, or an empty string (what a file outside every home is run for)
def home_name:
	must(type == "object"; "it must produce an object")
	| .home // ""
	| must(type == "string"; ".home must be a string")
;

# ---- Dockerfiles ----

# the value of a double-quoted ENV: Dockerfile escaping rules
def dq:
	"\""
	+ (
		gsub("\\\\"; "\\\\")
		| gsub("\""; "\\\"")
		| gsub("\\$"; "\\$")
	)
	+ "\""
;

# every variable in one ENV instruction (one build step), always in the quoted "KEY=VALUE" form
def env_block:
	map("\t\(.key)=\(.value | dq)") as $pairs
	| [
		"ENV \\",
		(
			$pairs
			| to_entries[]
			| .value + (if .key < ($pairs | length) - 1 then " \\" else "" end)
		),
		empty
	]
;

def env_map:
	. // []
	| map(
		. as $e
		| ($e | index("=")) as $i
		| { key: $e[:$i], value: $e[$i + 1:] }
	)
	| from_entries
;

def label_key($name):
	"xyz.tianon.vc.tainon.\($name)"
;

def label_json($labels; $name):
	$labels[label_key($name)] // null
	| if . == null then
		null
	else
		try fromjson catch error("label '\(label_key($name))' is not valid JSON")
	end
;

# what to graft from a tool image: jq (host-tier) wins over the labels, and packages are a union
# TODO an xyz.tianon.vc.tainon.hooks label: scripts inside the graft to run in the target during the build
def graft_spec($plan; $toolInspect):
	($toolInspect.Config.Labels // {}) as $labels
	| {
		graft: ($plan.graft // label_json($labels; "graft")),
		apt: ((label_json($labels; "apt") // []) + $plan.toolApt | unique),
	}
	| .graft |= (
		if . == null then
			null
		else
			must(
				type == "array" and all(type == "string" and test(re_graft));
				"graft paths must be an array of absolute paths"
			)
		end
	)
	| .apt |= map(must(type == "string" and test(re_apt); "invalid package name \(tojson)"))
;

def apt_block($packages):
	[
		"RUN set -eux; \\",
		"\tapt-get install --update -y --no-install-recommends \\",
		($packages[] | "\t\t\(@sh) \\"),
		"\t; \\",
		"\tapt-get dist-clean",
		empty
	]
;

# TODO chain .tainon.dockerfile files (built in sequence with one cached tag per level) instead of the nearest one winning and a warning for the rest: either each starts with ARG BASE and FROM $BASE, or buildx --build-context swaps the FROM of an unmodified file (docker-image://<previous level>), which matches the FROM name literally, so it needs a hard-coded name or a parse of the final stage's FROM (replacing every FROM would break COPY --from) and only works where buildx is installed, and the same trick would swap the workbench per tool
# TODO give each level of the chain its own apt-get install layer (a tag per level that sets .apt) instead of one layer for the union, so packages a home sets are a shared cache hit for every project in it
def overlay_dockerfile($plan):
	[
		"FROM \($plan.workbench)",
		"USER root",
		"",
		apt_block($plan.apt)[],
		"",
		empty
	]
	| join("\n")
;

# "/usr/local/bin/claude" is under "/usr", "/usr/local", and "/usr/local/bin"
def ancestors:
	split("/")
	| .[1:-1]
	| . as $parts
	| [ range(1; ($parts | length) + 1) ]
	| map("/" + ($parts[:.] | join("/")))
;

def passwd_lines($u):
	(
		[
			"root:x:0:0:root:/root:/bin/bash",
			"nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin",
			empty
		]
		| map(select((split(":")[0] != $u.name) and (split(":")[2] != ($u.uid | tostring))))
	)
	+ [ "\($u.name):x:\($u.uid):\($u.gid)::\($u.home):/bin/bash" ]
;

def group_lines($u):
	(
		[
			"root:x:0:",
			"nogroup:x:65534:",
			empty
		]
		| map(select((split(":")[0] != $u.name) and (split(":")[2] != ($u.gid | tostring))))
	)
	+ [ "\($u.name):x:\($u.gid):" ]
;

# the Dockerfile that grafts the tool onto the target, ordered for cache: packages, passwd, ENV, graft, and then ENTRYPOINT and CMD
# TODO an xyz.tianon.vc.tainon.env label (a JSON object of the variables that must travel) would replace carrying the tool image's whole ENV, and the TODO emitted below
# TODO offer --mount type=image as an alternative applier: the build would only install packages, and --env and --entrypoint would be passed at run time (mounts shadow their destination, so tools would want file-level paths or a private prefix like /opt/<tool> instead of /usr/local)
# TODO real layer grafting (docker save, rewrite, docker load) instead of a RUN that copies files, and sharing one identical graft layer across images via the containerd image store (blobs are shared, whether unpacked snapshots are is unverified)
# TODO verify on a real daemon that grafted layers are byte-identical across targets, whether BuildKit leaves the empty bind mountpoint behind, and whether RUN --mount needs a syntax directive on this Docker (preferably not, since that makes BuildKit fetch a frontend image)
def final_dockerfile($plan; $spec; $toolInspect; $targetInspect; $target):
	($toolInspect.Config.Env | env_map) as $toolEnv
	| ($targetInspect.Config.Env | env_map) as $targetEnv
	| (($targetEnv.PATH // "") | split(":") | map(select(. != ""))) as $targetPath
	| (($toolEnv.PATH // "") | split(":") | map(select(. != ""))) as $toolPath
	| (
		if (($toolPath - $targetPath) | length) > 0 then
			($targetPath + ($toolPath - $targetPath) | join(":"))
		else
			null
		end
	) as $newPath
	| (
		(
			$toolEnv
			| del(.PATH)
			| to_entries
			| map(select($targetEnv[.key] != .value))
		)
		+ (if $newPath != null then [ { key: "PATH", value: $newPath } ] else [] end)
		| map(.value |= must(test("[\\n\\r]") | not; "environment value contains a newline"))
	) as $envLines
	| ($spec.graft | map(.[1:])) as $tarPaths
	| ($spec.graft | map([ . ] + ancestors) | add | unique) as $touchPaths
	| [
		"FROM \($target)",
		"USER root",
		"",
		(
			if ($spec.apt | length) > 0 then
				apt_block($spec.apt)[],
				""
			else
				empty
			end
		),
		"# the user, group, uid, gid, and home all come from the config, and replace the image's wholesale",
		"RUN set -eux; \\",
		"\tprintf '%s\\n' \(passwd_lines($plan.user) | map(@sh) | join(" ")) > /etc/passwd; \\",
		"\tprintf '%s\\n' \(group_lines($plan.user) | map(@sh) | join(" ")) > /etc/group; \\",
		"\ttouch -h -d @0 /etc/passwd /etc/group",
		"",
		(
			if ($envLines | length) > 0 then
				"# TODO carry only the variables a tool image says must travel: this copies its whole ENV as-is, including whatever its base image set (PYTHON_VERSION, NODE_VERSION, LANG, etc) and its build-time variables (CLAUDE_VERSION, CLAUDE_SHA256, etc), which can clobber the target's values and change this layer on every tool bump (PATH is already merged instead of replaced)",
				($envLines | env_block[]),
				""
			else
				empty
			end
		),
		"# graft the tool's files with normalized ownership and mtimes so the layer is the same bytes whatever the target",
		"RUN --mount=type=bind,from=\($plan.image),source=/,target=/tainon-graft \\",
		"\tset -eux; \\",
		"\ttar --directory /tainon-graft --create --file - --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \\",
		"\t\t\($tarPaths | map(@sh) | join(" ")) \\",
		"\t\t| tar --directory / --extract --file - --no-overwrite-dir; \\",
		"\ttouch -h -d @0 \($touchPaths | map(@sh) | join(" "))",
		"",
		"ENTRYPOINT \(($toolInspect.Config.Entrypoint // []) | tojson)",
		"CMD \(($toolInspect.Config.Cmd // []) | tojson)",
		"",
		empty
	]
	| join("\n")
;

# ---- docker run ----

# the container is named for what it runs and where, and the PID of this process (which "docker run" keeps) makes it unique, so several can run in one directory
def run_name($plan; $f):
	"tainon-\($plan.runSlug)-\($plan.tool | slug_part)-\($f.pid)"
;

# the kernel allows a hostname 64 bytes (the whole of it, dots and all) and DNS allows a label of it 63, and a slug is kept to this much of itself before its host starts to lose labels
def hostname_max:
	64
;

def label_max:
	63
;

def slug_floor:
	16
;

# the hostname is the container's name with the host's own hostname after it, as if that were its domain: tainon-acme-claude-586251.alpha.example.org
# so its first label is the "docker ps" name (the hostname is what a tool shows, and Claude's web interface does), "hostname -s" is exactly that, and a tainon started inside a tainon container nests, since it reads the parent's hostname as its host
# the end of a slug says the most, so to fit hostname_max the host loses labels from the right (never the first) while that leaves the slug its floor, then the first label is cut if it must be, then the slug loses its start, and the tool and PID are never cut
def run_hostname($plan; $f):
	(
		($f.host // "")
		| split(".")
		| map(slug_part | .[0:label_max] | gsub("-+$"; ""))
		| map(select(. != ""))
	) as $labels
	| "-\($plan.tool | slug_part)-\($f.pid)" as $tail
	| (("tainon-" | length) + ($tail | length)) as $fixed
	| ($plan.runSlug | length | [., slug_floor] | min) as $want
	| (
		[ range($labels | length; 0; -1) ]
		| map(select((($labels[:.] | join(".") | length) + 1 + $fixed + $want) <= hostname_max))
		| first // ([ ($labels | length), 1 ] | min)
	) as $keep
	| (
		$labels[:$keep]
		| join(".")
		| .[0:([ hostname_max - 1 - $fixed - $want, 0 ] | max)]
		| gsub("[-.]+$"; "")
	) as $host
	| (
		[ (if $host == "" then label_max else hostname_max - 1 - ($host | length) end) - $fixed, 0 ]
		| max
	) as $room
	| (
		$plan.runSlug
		| if length > $room then .[length - $room:] else . end
		| gsub("^-+"; "")
	) as $slug
	| "tainon-\($slug)\($tail)" as $own
	| (if $host == "" then $own else "\($own).\($host)" end)
	| .[0:(if $host == "" then label_max else hostname_max end)]
	| gsub("[-.]+$"; "")
;

def run_argv($plan; $f; $image):
	[
		"run",
		"--rm",
		"--interactive",
		"--init",
		"--security-opt", "no-new-privileges",
		"--name", run_name($plan; $f),
		"--hostname", run_hostname($plan; $f),
		"--label", "xyz.tianon.vc.tainon.tool=\($plan.tool)",
		"--label", "xyz.tianon.vc.tainon.dir=\($f.pwd)",
		empty
	]
	+ (if $f.tty then [ "--tty", "--env", "TERM", "--env", "COLORTERM=truecolor" ] else [] end)
	+ (if $f.tz != "" then [ "--env", "TZ=\($f.tz)" ] else [] end)
	+ (if $f.hasLocaltime then [ "--mount", "type=bind,src=/etc/localtime,dst=/etc/localtime,ro" ] else [] end)
	+ (if $f.hasTimezone then [ "--mount", "type=bind,src=/etc/timezone,dst=/etc/timezone,ro" ] else [] end)
	+ [ "--user", "\($f.uid):\($f.gid)" ]
	+ ($plan.mounts | map("--mount", "type=bind,src=\(.src),dst=\(.dst)\(if .ro == true then ",ro" else "" end)"))
	+ ($plan.env | to_entries | map("--env", "\(.key)=\(.value)"))
	+ [ "--workdir", $plan.workdir, $image ]
;
