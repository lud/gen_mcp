run X='0':
  GEN_MCP_NODE_ID=AA0{{X}} PORT=500{{X}} iex --name genmcpdev-{{ X }}@127.0.0.1 -S mix run

_mix_deps:
  out=$(mix deps.get) && echo "all dependencies fetched" || { echo "$out"; exit 1; }

gen-entities:
  rm -vf lib/gen_mcp/entities.ex
  elixir tools/gen-rpc-schemas.exs
  mix run tools/check-entities.exs

update-schema: _mix_deps
  mix deps.get
  mix mcp.update_schema
  mix deps.get | rg modelcontextprotocol
  just gen-entities
  git status
  mix test
  just _git_status

format:
  mix format --migrate

_libdev_check:
  mix libdev.check

_git_status:
  git status

sobelow:
  mix sobelow --config

readme:
  mix rdmx.update README.md
  for f in $(rg rdmx guides -l); do mix rdmx.update "$f"; done

docs: readme
  mix docs

check: _mix_deps format gen-entities readme _libdev_check _git_status

release bump:
  #!/usr/bin/env bash
  set -euo pipefail
  notes=tmp/release-notes.md
  if [ -f "$notes" ]; then
    mix version --{{bump}} --confirm --annotation-file "$notes"
    mv "$notes" "tmp/release-notes.$(date +%Y%m%dT%H%M%S).md"
  else
    mix version --{{bump}} --confirm
  fi

push-release:
  #!/usr/bin/env bash
  set -euo pipefail
  git push --follow-tags
  tag=$(git describe --tags --abbrev=0)
  gh release create "$tag" --title "$tag" --notes "$(git cliff --latest --strip all)"
