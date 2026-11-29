#!/usr/bin/env bash
# Registers the MCP servers baked into the image in Cline's MCP settings and
# lists mounts outside the working directory in a Cline rule, then runs the
# given command.
#
# The MCP merge happens on every start so servers added to mcp-servers.json
# show up after a rebuild even though the settings file lives in a persistent
# volume. Fields set in mcp-servers.json win; anything else Cline keeps in a
# server's entry (OAuth tokens, "disabled") is kept, as are servers added at
# runtime with `cline mcp add`.
set -euo pipefail

warn() { echo "entrypoint: $*" >&2; }

mcp_file=/opt/cline/mcp-servers.json
mcp_settings="${CLINE_MCP_SETTINGS_PATH:-${CLINE_DIR:-$HOME/.cline}/data/settings/cline_mcp_settings.json}"

mkdir -p "$(dirname "$mcp_settings")"
[ -s "$mcp_settings" ] || echo '{}' > "$mcp_settings"

tmp="$(mktemp "$mcp_settings.XXXXXX")"
if jq --slurpfile mcp "$mcp_file" '
  .mcpServers = reduce (($mcp[0].mcpServers // {}) | to_entries[]) as $s
    (.mcpServers // {}; .[$s.key] = ((.[$s.key] // {}) + $s.value))
' "$mcp_settings" > "$tmp"; then
  # Only rewrite on a change, to stay out of the way of running sessions.
  if cmp -s "$tmp" "$mcp_settings"; then rm -f "$tmp"; else mv "$tmp" "$mcp_settings"; fi
else
  rm -f "$tmp"
  warn "could not add the image's MCP servers to $mcp_settings"
fi

# Directories mounted outside the working directory, one "<ro|rw> DIR" per
# line, from cline-docker. Claude Code took these as --add-dir; Cline has no
# such flag, so tell it about them in a global rule instead. The variable is
# fixed when the container is created, and cline-docker leaves it unset when
# the rule's directory would land in a mount.
rule="$HOME/Documents/Cline/Rules/cline-docker-mounts.md"
write_mounts_rule() {
  local mode dir
  mkdir -p "$(dirname "$rule")"
  {
    echo "# Mounted directories"
    echo
    echo "Besides the working directory, these host directories are mounted in this container and can be used by absolute path:"
    echo
    while read -r mode dir; do
      [ -n "$dir" ] || continue
      if [ "$mode" = ro ]; then echo "- $dir (read-only)"; else echo "- $dir (read-write)"; fi
    done <<< "$CLINE_DOCKER_EXTRA_DIRS"
  } > "$rule"
}
if [ -n "${CLINE_DOCKER_EXTRA_DIRS:-}" ]; then
  write_mounts_rule || warn "could not write $rule"
fi

# Collect skills from the default skills directory and from any skills/
# subdirectories found in mounted directories, then seed them into the
# config volume so Cline can load them the next time a container starts.
seed_skills() {
  local skills_dir="${CLINE_DIR:-$HOME/.cline}/skills"
  mkdir -p "$skills_dir"

  # Copy every subdirectory of SRC (each one is a skill) into skills_dir,
  # re-copying a skill when it is missing or has changed.
  copy_skills() {
    local src="$1" dir name dest
    [ -d "$src" ] || return 0
    for dir in "$src"/*/; do
      [ -d "$dir" ] || continue
      name="$(basename "$dir")"
      dest="$skills_dir/$name"
      if [ ! -d "$dest" ] || ! diff -rq "$dir" "$dest" >/dev/null 2>&1; then
        rm -rf "$dest"
        cp -r "$dir" "$dest"
      fi
    done
  }

  # Default skills directory mounted from cline-docker.sh's folder.
  if [ -n "${CLINE_DOCKER_SKILLS_DIR:-}" ]; then
    copy_skills "$CLINE_DOCKER_SKILLS_DIR"
  fi

  # Skills in skills/ subdirectories of any mounted directory.
  while IFS= read -r mount_dest; do
    [ -n "$mount_dest" ] || continue
    copy_skills "$mount_dest/skills"
  done <<< "${CLINE_DOCKER_MOUNT_DESTS:-}"
}
seed_skills

exec "$@"
