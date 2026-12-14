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

def slug_part:
	gsub("/"; "-")
	| gsub("[^0-9a-zA-Z_.-]"; "_")
	| sub("^[-.]+"; "")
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
	[ "apt", "at", "dockerfile", "env", "home", "tools" ]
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

# the host tier is trusted and may set anything, except that .at, .dockerfile, and .recs only mean something for an in-tree file, and its .home is the default for a directory that names none
def host_stage($file):
	must(type == "object"; "'\($file)' must produce an object (got \(type))")
	| del(.at, .dockerfile)
	| .recs = []
	| .defaultHome = (.home // null)
	| del(.home)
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

# `.` is a file's output and $before is the config it was given (flat for the tool, and without .at, .dockerfile, and .home)
# .at, .dockerfile, and .home describe the file's own directory, so they are recorded per file and never inherited (and a .home that differs from the one the directory resolved to is refused later, by plan)
def stage($before; $dir; $hasDockerfile):
	must(type == "object"; "'\($dir)/.tainon.jq' must produce an object (got \(type))")
	| guard($before)
	| try fold_tool([ "env", "apt" ]) catch error("'\($dir)/.tainon.jq': \(.)")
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
	} as $rec
	| del(.at, .dockerfile, .home)
	| .recs = (
		$before.recs
		+ (
			if $rec.at != null or $rec.dockerfile != null or $rec.home != null then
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
# $f has pwd, uid, gid, pid, user, tty, tz, hasLocaltime, hasTimezone, and hostConfigDirs

def norm_at($at; $homeAt; $dir):
	$at
	| must(type == "string"; "'\($dir)/.tainon.jq': .at must be a string")
	| must(test("^[^,\"\\n\\r]+$"); "'\($dir)/.tainon.jq': .at contains a character that cannot go in a mount")
	| must((split("/") | index("..")) == null; "'\($dir)/.tainon.jq': .at may not contain ..")
	| if startswith("/") then . else path_join($homeAt; .) end
	| if length > 1 then sub("/+$"; "") else . end
;

# where everything is mounted: the home, the boundary directory outside every home, and anything that sets .at
# TODO verify on a real daemon that Docker mounts parents before children, which nested mounts under the home depend on
def plan_mounts($d; $recs):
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
	] as $mounts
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
	| plan_mounts($d; $recs) as $pm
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
		error("the host config directory '\($hostHit.dir)' is inside the mounted directory '\($hostHit.mount.src)', so the agent could edit it; move one of them")
	else . end
	| (
		$mounts
		| map(select(under(.src; $f.pwd)))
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
		| map(select(under(.src; $inner)))
		| sort_by(.src | length)
		| last
		| must(. != null; "internal error: '\($inner)' is not inside any mount")
	) as $innerMount
	| path_join($innerMount.dst; rel_to($innerMount.src; $inner)) as $location
	| (rel_to($homeAt; $location) // $location[1:]) as $slugRel
	| (
		($d.name | slug_part)
		+ (if $slugRel == "" then "" else "-" + ($slugRel | slug_part) end)
		| .[0:100]
	) as $slug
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
				| "'\(.src)' would be mounted at its own path, which is inside the home mount point '\($homeAt)' and shadows part of the home; set .at explicitly to silence this"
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

def run_argv($plan; $f; $image):
	[
		"run",
		"--rm",
		"--interactive",
		"--init",
		"--security-opt", "no-new-privileges",
		"--name", "tainon-\($plan.slug | slug_part)-\($plan.tool | slug_part)-\($f.pid)",
		"--label", "xyz.tianon.vc.tainon.tool=\($plan.tool)",
		"--label", "xyz.tianon.vc.tainon.dir=\($f.pwd)",
		empty
	]
	+ (if $f.tty then [ "--tty", "--env", "TERM", "--env", "COLORTERM=truecolor" ] else [] end)
	+ (if $f.tz != "" then [ "--env", "TZ=\($f.tz)" ] else [] end)
	+ (if $f.hasLocaltime then [ "--mount", "type=bind,src=/etc/localtime,dst=/etc/localtime,ro" ] else [] end)
	+ (if $f.hasTimezone then [ "--mount", "type=bind,src=/etc/timezone,dst=/etc/timezone,ro" ] else [] end)
	+ [ "--user", "\($f.uid):\($f.gid)" ]
	+ ($plan.mounts | map("--mount", "type=bind,src=\(.src),dst=\(.dst)"))
	+ ($plan.env | to_entries | map("--env", "\(.key)=\(.value)"))
	+ [ "--workdir", $plan.workdir, $image ]
;
