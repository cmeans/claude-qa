#!/usr/bin/env bash
# usage: qa-signoff.sh <pr> <sha7> "<audit comment>" <owner/repo>  -- final act of a passing round.
#        qa-signoff.sh --test                                -- send one test notification only.
# Checks the live head, draft state, labels, CI and QA checkboxes (none unticked, except the boxes
# listed in QA_UNTICKED_OK), posts the audit comment, moves QA Active to
# Ready for QA Signoff, then notifies through ntfy. Exit 0 = done, 1 = refused, nothing changed
# on the label, 3 = labeled, but the notification failed: tell the maintainer.
# Message text is the repo name, PR number and label only: never a PR title, which is untrusted text.
set -euo pipefail
topic_file="$HOME/.config/claude-qa/ntfy-topic"

notify() { # message, click URL
  local topic
  topic=$(cat "$topic_file") || return 1
  curl -fsS --max-time 15 -o /dev/null \
    -H "Title: QA signoff" -H "Priority: high" -H "Tags: white_check_mark" -H "Click: $2" \
    -d "$1" "https://ntfy.sh/$topic"
}

if [ "${1:-}" = "--test" ]; then
  notify "Test from QA: signoff notifications work" "https://github.com/pulls" \
    && echo "test sent" || { echo "NOTIFY FAILED"; exit 3; }
  exit 0
fi

[ $# -eq 4 ] || { echo "usage: qa-signoff.sh <pr> <sha7> \"<audit comment>\" <owner/repo>"; exit 1; }
pr=$1; sha=$2; comment=$3; repo=$4
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "REFUSED: repo must be owner/name, got '$repo'"; exit 1; }
[ "$(gh api user --jq .login)" = "cmeans" ] || { echo "REFUSED: not the cmeans account"; exit 1; }

state=$(gh pr view "$pr" --repo "$repo" --json state,isDraft,headRefOid,mergeable,labels \
  --jq '"\(.state)|\(.isDraft)|\(.mergeable)|\(.headRefOid[0:7])|" + ([.labels[].name] | join(","))')
IFS='|' read -r st draft mergeable head labels <<<"$state"
has() { case ",$labels," in *",$1,"*) return 0;; *) return 1;; esac; }
# Unticked boxes in the live body, as tick.sh names them (3 = step 3, p2 = 2nd plain box), minus any
# in QA_UNTICKED_OK (space-separated boxes left open on purpose, e.g. a step for Muse).
unticked() {
  local list n out=""
  list=$("$(dirname "${BASH_SOURCE[0]}")/tick.sh" "$pr" "$repo") || return 1
  for n in $(printf '%s\n' "$list" | sed -nE 's/^(p?[0-9]+) \[ \].*/\1/p'); do
    case " ${QA_UNTICKED_OK:-} " in *" $n "*) ;; *) out="${out:+$out }$n";; esac
  done
  echo "$out"
}
why=""
[ "$st" = OPEN ] || why="state is $st"
[ "$draft" = false ] || why="${why:+$why; }PR is a draft"
[ "$head" = "$sha" ] || why="${why:+$why; }head is $head, not $sha"
has "QA Active" || why="${why:+$why; }no QA Active"
for l in "Dev Active" "QA Invalidated" "CI Failed" "Merge conflict"; do
  if has "$l"; then why="${why:+$why; }$l is on"; fi
done
[ "$mergeable" != CONFLICTING ] || why="${why:+$why; }merge conflict"
bad=$(gh pr checks "$pr" --repo "$repo" | cut -f1,2 | grep -vE '\b(pass|skipping)$' | grep -vE '^(QA Gate|on-label|qa-approved)\s' || true)
[ -z "$bad" ] || why="${why:+$why; }CI not green: $(echo "$bad" | tr '\n' ';')"
open=$(unticked) || { echo "REFUSED #$pr: couldn't read its checkboxes"; exit 1; }
[ -z "$open" ] || why="${why:+$why; }unticked boxes: $open"
[ -z "$why" ] || { echo "REFUSED #$pr at $head: $why [labels: $labels]"; exit 1; }

gh pr comment "$pr" --repo "$repo" --body "$comment" >/dev/null

# The comment took a moment: last look at the head and QA Active, then the label.
[ "$(gh api user --jq .login)" = "cmeans" ] || { echo "REFUSED: not the cmeans account"; exit 1; }
again=$(gh pr view "$pr" --repo "$repo" --json isDraft,headRefOid,labels \
  --jq '.headRefOid[0:7] + "|" + (.isDraft|tostring) + "|" + ([.labels[].name] | join(","))')
case "$again" in
  "$sha|false|"*QA\ Active*) ;;
  *) echo "REFUSED before the label: $again (the audit comment is already posted)"; exit 1;;
esac
open=$(unticked) || { echo "REFUSED before the label: couldn't read the checkboxes (the audit comment is already posted)"; exit 1; }
[ -z "$open" ] || { echo "REFUSED before the label: unticked boxes $open (the audit comment is already posted)"; exit 1; }
gh pr edit "$pr" --repo "$repo" --remove-label "QA Active" --add-label "Ready for QA Signoff" >/dev/null
echo "LABELED #$pr at $sha"

if notify "${repo##*/} #$pr Ready for QA Signoff" "https://github.com/$repo/pull/$pr"; then
  echo "notified"
else
  echo "NOTIFY FAILED for #$pr: tell the maintainer directly"; exit 3
fi
