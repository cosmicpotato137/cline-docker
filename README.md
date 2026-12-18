# Cline Docker

This repo lowers the security risk of [Cline CLI](https://docs.cline.bot/cline-cli/getting-started) sessions by running them in a Docker container with controlled file and folder mounts. It was inspired when I noticed some sessions crawling through my disk in search of related files, but ending up in directories I didn't want them looking.

## Install

Put a symlink to this script on your PATH (e.g. `ln -s "$PWD/cline-docker.sh" /usr/local/bin/cline-docker`). The script follows the symlink to find the folder it really lives in, which holds the Dockerfile, .env and mounts.conf. If you copy or hard-link the script instead, it looks for those files next to the copy and won't find them: set `CLINE_DOCKER_DIR` to the folder that holds them.

## Safety

Only directories and regular files can be mounted. A read-write mount may not include this script's directory or any mounts.conf in use, because containers should not be able to modify their own permissions or entrypoints. Similarly, no mount may access a symlink inside a read-write mount, since an earlier session could have planted it.

Cline approves every tool call by default, and it has no root-owned settings file that could stop a session from approving its own actions. To have Cline ask before each tool call, create the container with `-- --auto-approve false`.

## Container Lifecycle

Each container is tied to the folder in which this script is run. The first run builds the image if it doesn't exist yet and creates that folder's container with the options given. The container runs in the background until you remove it with `docker rm -f <name>`.

Every subsequent run in the same folder enters the same container with `docker exec`, using the options it was created with. Any other options passed then are ignored, with a warning. Updating the container requires removing it and running again. Exiting a session leaves the container and anything installed in it intact.

With `--rm`, a new container is always created from the options given, whether or not the folder already has one, and it is removed when the session ends.

Cline runs in its sandbox mode (`CLINE_SANDBOX=1`), so each session runs inside its own `cline` process rather than in Cline's background hub daemon, and ends when you exit it. That rules out `--zen`, which hands a task to the hub; create a container with `-e CLINE_SANDBOX=0` if you need it. Whenever the hub does run, its PID and port are recorded inside the container (`CLINE_HUB_DISCOVERY_PATH`), not in the config volume, since they mean nothing to other containers sharing it.

## Mounts

DEST defaults to `/workspace/<basename of PATH>`; a relative DEST is placed under /workspace. DEST must be `/workspace` or a path under `/workspace` or `/home/node`. Cline works in the working directory; directories mounted outside it are listed for Cline in a global rule (`~/Documents/Cline/Rules/cline-docker-mounts.md` in the container), since Cline has no `--add-dir`. Arguments after `--` go to cline, e.g.

    cline-docker -w ~/code/app -r ~/Documents/specs:specs -- -P anthropic

A mounts.conf may be passed with -m, but defaults to the mounts.conf next to this script. The file can contain one `<ro|rw> PATH[:DEST]` per line. Blank lines and lines starting with `#` are ignored. Relative paths resolve against the file's directory. See mounts.conf.example.

## Auth

Until you pick a provider, Cline uses its own `cline` provider and opens on a sign-in screen. Either:

- sign in there, or run `cline auth` in `cline-docker --shell` (signing in with Cline uses a device code, so it works from inside the container); or
- pass an API key from the host and select its provider, e.g. `ANTHROPIC_API_KEY=... cline-docker -- -P anthropic`.

CLINE_API_KEY, ANTHROPIC_API_KEY, OPENAI_API_KEY, OPENROUTER_API_KEY, AI_GATEWAY_API_KEY and V0_API_KEY are passed to each session when set, as is a .env file next to this script. Keys in the environment aren't saved, but Cline won't switch providers because of them: select one with `-P`, which is stored on the container like any other argument after `--`. `cline auth --provider anthropic --apikey ... --modelid ...` saves a key in Cline's settings instead.

Auth, settings, MCP servers and session history persist in a config volume per mount set (`cline-docker-config-<hash>`), so a session can't leave hooks or MCP servers behind for a later session with different access.

## MCP servers

mcp-servers.json is baked into the image and merged into Cline's MCP settings each time a container starts, so servers added to it show up after a rebuild. Fields set there win; OAuth tokens and on/off toggles Cline stores for the same server are kept, as are servers added at runtime with `cline mcp add`. Entries use Cline's format, where each server has a `transport` of type `stdio`, `sse` or `streamableHttp`. A single invalid entry makes Cline ignore every server, so check them with `cline config mcp` in `cline-docker --shell` after a change.

## Skills

Skills live in `.agents/skills` folders, one [Cline skill](https://docs.cline.bot/customization/skills) per subfolder (a folder with a `SKILL.md`). Cline reads `.agents/skills` only in the working directory and in `~`, so the others are mounted where Cline finds them:

- `~/.agents/skills`: global skills, mounted **read-only** at `~/.cline/skills`.
- Each skill in every other `.agents/skills` inside a mounted directory, at any depth (`node_modules` and `.git` are skipped): mounted with the mode of the mount it sits in, so skills in an `rw` mount stay editable. Each skill is mounted at `~/.agents/skills/<skill>` in the container, because Cline has no `--add-dir`. A skill whose name is already taken is skipped with a warning, and so is a symlinked skill folder.
- `./.agents/skills` in the folder you run `cline-docker` from, when no mount already holds it: mounted read-only at `/workspace/.cline/skills`.

These mounts are fixed when the container is created, down to the individual skill. To pick up a skill created later, remove the container and run again. Changes inside an already-mounted skill show up immediately. Skills found inside mounts don't change the config volume, so adding one keeps your login.

## Environment

- `CLINE_DOCKER_DIR` (directory with the Dockerfile; default: the directory of this script, symlinks followed)
- `CLINE_DOCKER_IMAGE` (default: `cline-docker`)
- `CLINE_DOCKER_VOLUME` (config volume shared by every container; default: one per mount set)
