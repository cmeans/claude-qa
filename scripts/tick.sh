#!/usr/bin/env bash
# usage: tick.sh <pr> <owner/repo> [boxes...]  -- ticks checkboxes in the PR body, then lists them all.
# A box is a step number (3 = "3. - [ ]") or p and a position (p2 = the 2nd plain "- [ ]" box from the
# top, ticked ones counted, so positions don't shift as boxes are ticked). With no boxes it only lists.
# Boxes inside ``` or ~~~ code blocks are ignored. If any box named isn't there, nothing is changed.
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: tick.sh <pr> <owner/repo> [boxes...]  (3 = step 3, p2 = 2nd plain box)"; exit 1; }
pr=$1; repo=$2; shift 2
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "REFUSED: repo must be owner/name, got '$repo'"; exit 1; }
for n in "$@"; do [[ "$n" =~ ^p?[1-9][0-9]*$ ]] || { echo "REFUSED: '$n' isn't a step number or p<position>"; exit 1; }; done
[ "$(gh api user --jq .login)" = "cmeans" ] || { echo WRONG IDENTITY; exit 1; }

# boxes list: one "<box> [ ] <text>" line per box. boxes tick "<boxes>": the body with those ticked.
boxes() {
  awk -v mode="$1" -v want=" ${2:-} " '
    /^[ \t]*(```|~~~)/ {
      f = $0; sub(/^[ \t]*/, "", f); f = substr(f, 1, 3)
      if (fence == "") fence = f; else if (fence == f) fence = ""
    }
    {
      id = ""
      if (fence == "" && /^[0-9]+\. - \[[ xX]\]/) { id = $0; sub(/\..*/, "", id) }
      else if (fence == "" && /^[ \t]*[-*+] \[[ xX]\]/) id = "p" (++plain)
      if (mode == "list") {
        if (id != "") { t = substr($0, index($0, "[")); sub(/\r$/, "", t); print id " " substr(t, 1, 70) }
      } else {
        if (id != "" && index(want, " " id " ") && substr($0, index($0, "["), 3) == "[ ]") sub(/\[ \]/, "[x]")
        print
      }
    }'
}

body=$(gh pr view "$pr" --repo "$repo" --json body --jq .body)
if [ $# -gt 0 ]; then
  have=" $(printf '%s\n' "$body" | boxes list | cut -d' ' -f1 | tr '\n' ' ')"
  for n in "$@"; do
    case "$have" in *" $n "*) ;; *) echo "REFUSED: no box $n in #$pr, nothing changed. Boxes:$have"; exit 1;; esac
  done
  file=~/.cache/claude-qa/pr-${repo##*/}-$pr-body.md
  printf '%s\n' "$body" | boxes tick "$*" > "$file"
  gh pr edit "$pr" --repo "$repo" --body-file "$file" >/dev/null
  body=$(gh pr view "$pr" --repo "$repo" --json body --jq .body)
fi
printf '%s\n' "$body" | boxes list
