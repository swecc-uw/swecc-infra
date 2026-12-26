#!/usr/bin/env bash
# List which keys differ between two env files, without printing any value.
#
#   ./scripts/config-key-changes.sh OLD_FILE NEW_FILE
#
# Workflow logs are public, and GitHub masks only the current value of a secret, so
# nothing read from OLD_FILE or NEW_FILE may be printed. Text before a "=" is not
# always a key: a value can span lines and contain "=". So a name is printed only if
# this repository already assigns it in sync-configs.yml or configs/*.env. Any other
# difference is reported without its text.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
old_file="${1:?old file required}"
new_file="${2:?new file required}"

# configs/*.env are the committed templates; the generated configs/*.txt hold secrets.
known_names() {
  cat "$ROOT/.github/workflows/sync-configs.yml" "$ROOT"/configs/*.env \
    | sed -n 's/^[[:space:]]*\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p'
}

known_names | LC_ALL=C awk '
  kind == "names" { known[$0] = 1; next }
  {
    eq = index($0, "=")
    name = eq ? substr($0, 1, eq - 1) : ""
    if (!(name in known)) { other[kind] = other[kind] $0 "\n"; next }
    seen[kind, name] = 1
    value[kind, name] = value[kind, name] substr($0, eq + 1) "\n"
  }
  END {
    for (name in known) {
      was = (("old", name) in seen)
      is = (("new", name) in seen)
      if (is && !was) print "  added: " name
      else if (was && !is) print "  removed: " name
      else if (value["old", name] "" != value["new", name] "") print "  changed: " name
    }
    if (other["old"] "" != other["new"] "")
      print "  other lines changed (not a key this repository sets, so not shown)"
  }
' kind=names - kind=old "$old_file" kind=new "$new_file" | LC_ALL=C sort
