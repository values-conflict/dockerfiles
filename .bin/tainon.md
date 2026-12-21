# tainon

Runs an LLM agent harness in a container composed from three things: a tool image (`tainon/claude`), the workbench image (`tainon/workbench`), and whatever the current directory needs (extra packages).  The home directory comes from config, not from a hard-coded path.

```console
$ tainon [--pull=always|missing|never] [--dry-run] <tool|image> [args]
```

- A first argument containing `/`, `:`, or `@` is an image reference; otherwise it is `<prefix>/<tool>`.
- A non-flag argument after the tool runs that command instead of the tool's default (`tainon claude bash`).
- `--pull` applies to the workbench and the tool image, defaults to `missing`, and never builds anything: if an image is missing and cannot be pulled, tainon says so and stops.
- `--dry-run` prints the generated Dockerfiles and the final `docker run` argv without building or running anything.
- `TAINON_PULL` and `TAINON_DRY_RUN` set the same two things from the environment.
- Run through a symlink named after a tool (`ln -s tainon ~/bin/claude`), it is that tool: no flags are parsed and every argument goes to the tool, so the environment variables are the only way to say `--pull` or `--dry-run` there.  `claude bash` and `tainon claude bash` do the same thing.
- Refuses to run as root.  Needs jq 1.7 or newer, and `docker buildx` (BuildKit), which is used only for the final image, because grafting uses `RUN --mount`.  The overlay is built with a plain `docker build`.

[`tainon`](tainon) is Bash glue (facts in, files and docker out), and every decision is a function in [`tainon.jq`](tainon.jq).  The functions are tested with [`jq -L .bin --run-tests .bin/tainon.jqtest`](tainon.jqtest).

## Images

- **workbench**: `tainon/workbench`, Debian plus git, jq, curl, a C toolchain, and Go in `/opt/go` (see `workbench/Dockerfile`).
- **tool image**: self-contained and runnable on its own, with its own `ENTRYPOINT` and `CMD`.  It says how to graft itself into another image with labels:

| label | value | meaning |
| --- | --- | --- |
| `xyz.tianon.vc.tainon.graft` | JSON array of absolute paths | what to copy into a target, including the entrypoint script |
| `xyz.tianon.vc.tainon.apt` | JSON array of package names | packages the tool needs in a target |

In a Dockerfile the JSON must be single-quoted, because otherwise the parser treats the double quotes as its own quoting syntax and strips them:

```dockerfile
LABEL xyz.tianon.vc.tainon.graft '[ "/usr/local/bin/claude", "/usr/local/bin/docker-entrypoint.sh" ]'
```

An image with no graft config (no labels, and no `.tools.<name>.graft` in the host config) cannot be composed: tainon warns and runs it as-is.

## Configuration

Every `.tainon.jq` is an ordinary jq filter over the config inherited from outside it, so it must contain at least `.` (`echo . > .tainon.jq` is the smallest valid fragment).  The chain is: built-in defaults, then the host-tier config, then each file from the home (or boundary directory) down to the directory nearest `$PWD`.

The host-tier config is `${XDG_CONFIG_HOME:-$HOME/.config}/tainon/config.jq`.  It differs per host, sees the real `env`, and defines the homes:

```jq
.homes.default = env.HOME + "/homes/main" | .home = "default"
```

Project fragments are small:

```jq
# go-rsyncfs/.tainon.jq
.apt += ["rsync", "libssl-dev"]

# a directory outside any home (a worktree) that borrows the "work" home and appears inside it at an explicit place
.home = "work" | .at = "vc/foo"

# tool-specific settings need no conditionals
.tools.claude.env.DISABLE_AUTOUPDATER = "1"
```

Every file gets `$dir`, `$pwd`, `$uid`, `$gid`, and `$tool` as named arguments.

| key | meaning | allowed in-tree |
| --- | --- | --- |
| `.home` | the name of a home (a key of `.homes`); in the host-tier config, the default for directories outside every home | yes, names only |
| `.homes` | map of home name to host path | host-tier only |
| `.at` | where this directory appears in the container (relative is under the home mount point, `$dir` mirrors the host path); defaults to its natural location | yes |
| `.env` | passed with `--env`; `.env.USER` and `.env.HOME` are also used for passwd | yes, validated |
| `.apt` | extra packages in the project overlay image | yes |
| `.dockerfile` | override for the overlay Dockerfile (default: `.tainon.dockerfile` next to the `.tainon.jq`) | yes |
| `.name` | what this project is called in image tags, container names, and hostnames, instead of a name made from its place (lowercase letters and digits with single hyphens, at most 48 characters); a directory below it with a `.tainon.jq` of its own is this name and its place below it, and a nearer `.name` replaces it | yes, validated |
| `.tools.<name>.env` / `.apt` | per-tool values: the `env` is folded over the shared `.env` as each file is applied (so the nearest file wins, and within one file the tool-specific value wins), and the packages are installed in that tool's own final layer instead of the shared overlay | yes |
| `.tools.<name>.image` / `.graft` | map a tool name to an image and how to graft it, winning over its labels | host-tier only |
| `.prefix` | image prefix for the workbench and tool names (default `tainon`) | host-tier only |

`.at`, `.dockerfile`, `.home`, and `.name` describe a file's own directory, so each is recorded per file and its value is never copied down the chain.  A subdirectory still gets the effect, by position:

- `.at`: it is inside its parent's mount, so it appears at the parent's place plus its own path (copying the value would mount it on the same destination as its parent).  An `.at` of its own is one more mount.
- `.dockerfile`: the nearest one in the chain is the one used.
- `.home`: outside every home, the innermost file that names one decides, and a nested one moves the boundary, so the files above it stop applying (including their `.at` and `.name`).
- `.name`: the nearest one at or above is the start of the name, and the path below it follows (see the slug below).

`.at` defaults to the home mount (`/home/user`) for the home itself, to its place under the home for a fragment inside a home (no extra mount), and to `$dir` for the boundary directory of a worktree outside every home.  The home default stays `/home/user` whatever the username, because tools key per-project state by absolute path.

### Which home

- **Inside a home** (the deepest home containing `$PWD`): nothing else is required.  The files above the home are never run, and an explicit `.home` in any file of the chain that disagrees is an error.
- **Outside every home**: at least one `.tainon.jq` must exist in `$PWD` or an ancestor (subdirectories inherit it).  The home name is the innermost explicit `.home`, otherwise the host-tier `.home`, otherwise an error.  The directory of the innermost file naming a home, or else of the nearest file, is mounted at its `.at`.  Each such file is run once only to learn which home it names (and again in the chain, with the config it really gets).
- The workdir is the mount point of the directory plus `$PWD` relative to it.

## Trust

The agent can write every `.tainon.jq` and `.tainon.dockerfile` under any directory mounted read-write, so anything that widens privileges must not come from in-tree files.

- **Host tier**: unrestricted, and must live outside every mount.  tainon checks both the config directory and wherever `config.jq` really resolves to (it may be a symlink), and refuses otherwise.
- **In-tree tier**: after each file runs, every key outside the whitelist above is reset to its value from before that file.  Per tool only `env` and `apt` are taken, so a file that deletes `.tools` cannot wipe the host tier's `image` and `graft` mappings.
- **Environment**: in-tree files run under `env -i`, so `env` cannot copy host variables (API keys, say) into the container.
- **Homes**: in-tree files can only name a home, never give a path, so the host-tier `.homes` map is the allowlist.  Residual risk: an agent that controls a worktree can name any other home the operator defined.
- **Names**: an in-tree `.name` can make a project share a tag with another one, and projects with the same name share their images on purpose.  Builds always run and layers are addressed by content, so nothing stays poisoned, but a launch of the other project in the seconds between a build and its `docker run` (which is by tag) could get the wrong image.
- **`.tainon.dockerfile`** runs only inside `docker build` with no context and no host mounts, must be relative with no `..`, and must resolve inside its own directory.
- **Paths**: every host path that is compared (`$PWD`, the homes, the host config, `.tainon.dockerfile`) is resolved physically first, and only resolved paths are compared as strings.  A symlink out of a home therefore means "outside the home" (inside the container the link would dangle anyway).
- **Validation** is about producing well-formed files, not about privilege, since `.tainon.dockerfile` already allows an arbitrary `RUN`.  Image references and tool names only have to be safe to splice (docker judges whether they are valid), package names and graft paths are quoted when they are used, usernames only have to fit a passwd line, and mount paths must have no commas, quotes, newlines, or `..`.

## Images tainon builds

- The overlay (when the config has `.apt` or a `.tainon.dockerfile`) is `tainon:<slug>`, and the final image with the tool grafted on is `tainon:<slug>-<tool>` (or `tainon:workbench-<tool>`).  `<slug>` belongs to the directory of the innermost `.tainon.jq`.  If that directory or one above it (in the chain) has a `.name`, the slug is the nearest such name, then the last two directories between that one and this one: `proj` for the named directory itself, `proj-bar-baz` for `bar/baz` below it, and just the nearer name when a nearer file has its own.  Otherwise it is the last two directories of that file's directory (relative to the home mount point, or the whole path outside every home), lowercased with everything else as `-`, behind the home's key unless that is the default home: `/foo/bar/baz/buzz` in `default` is `tainon:baz-buzz`, in a home `work` it is `tainon:work-baz-buzz`, and the home's own directory is `tainon:default`.  A slug is at most 48 characters and keeps its end.  The image follows the config, so a directory with no `.tainon.jq` of its own shares the image of the one above it.
- The container is named `tainon-<where>-<tool>-<pid>` (the PID of the `tainon` process, which `docker run` keeps because it is exec'd, and `NNN` in a `--dry-run`).  `<where>` is made by the rules of the slug above, but from `$PWD` and not from the innermost `.tainon.jq`, because a container is a session and sessions in different directories of one home should not look alike: `$PWD` in `default` at `/foo/bar/baz/buzz/src` is `buzz-src` whether or not any of those directories has a file, while its image is still `tainon:default` when none does.  It is labeled `xyz.tianon.vc.tainon.tool` and `xyz.tianon.vc.tainon.dir`, so several can run in one directory and `docker ps --filter label=...` finds them by exact directory.
- Its hostname is that name with the host's own hostname (`uname -n`) after it, as if that were its domain: `tainon-acme-claude-586251.alpha.example.org`.  The first label is the `docker ps` name, so the hostname a tool shows (Claude's web interface does) is that name with the host behind it, `hostname -s` is exactly the name, and `hostname -d` is the host.  A tainon started inside a tainon container reads the container's hostname as its host, so the names nest: `tainon-b-claude-2.tainon-a-claude-1.alpha.example.org`.  Every label is lowercase letters, digits, and hyphens.
- A hostname is at most 64 bytes in all (the kernel's limit, dots included) and each label 63, so to fit, the host loses labels from the right (never the first) while that leaves `<where>` 16 characters, then the first label is cut if it must be, then `<where>` loses its start; the tool and PID are never cut.  A host short enough, as most are, shows whole.
- Tags are reused and builds always run: the layer cache is the staleness check.  A build prints nothing unless it fails, and then you get all of its output.  Replaced images are left dangling for the ordinary `docker image prune`.
- The final Dockerfile is ordered for cache: packages, passwd and group (replaced wholesale from the config), `ENV`, the graft, then `ENTRYPOINT` and `CMD`, copied from the tool image.  Use `--dry-run` to see it.
- The graft is `tar` with normalized ownership and timestamps run from a `RUN --mount=type=bind,from=<tool image>` step, so the layer is the same bytes whatever the target.
- The tool image's `ENV` is carried over as-is (with its `PATH` entries appended to the target's), as a single quoted `ENV` instruction.

## Errors and warnings

Errors stop before anything is built:

- running as root
- outside every home with no `.tainon.jq` in `$PWD` or an ancestor (the fix is `echo . > .tainon.jq`)
- outside every home with no home named anywhere and no default `.home` in the host-tier config
- a home name missing from `.homes`, or its path missing on this host
- a file naming a different home than the one containing `$PWD`
- two mounts at the same destination, or the host config directory inside a mount
- invalid `.env`, `.apt`, graft, or `.dockerfile` values
- an image missing that `--pull` says not to pull (or the pull fails)
- a `.tainon.jq` that fails to evaluate

Warnings keep going:

- the tool image has no graft config, so it runs as-is and any `.apt` or `.dockerfile` is ignored
- more than one `.tainon.dockerfile` in the chain (the nearest wins), or `.apt` set alongside one (`.apt` is ignored)
- a defaulted `.at` for a directory outside every home lands inside the home mount point, shadowing part of it
