#!/usr/bin/env bash
# Holds bin/what-to-publish.sh to what it says, with GitHub's answers written here as GitHub gives
# them (runs newest first): a pull request that is to be published is, with everything the later
# steps act on, and each thing that is not to be refused is refused, for the reason it names. CI
# runs this on every change.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

# gh, answering `gh api [--paginate] <path> [--jq <filter>]` from $ANSWERS/<path with / ? & = as _>.json.
mkdir "$scratch/bin"
cat > "$scratch/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = api ] || { echo "fake gh: only api" >&2; exit 2; }
shift
[ "$1" != --paginate ] || shift
file="$ANSWERS/$(tr '/?&=' '____' <<< "$1").json"
[ -f "$file" ] || { echo "fake gh: nothing for $1" >&2; exit 1; }
if [ "${2:-}" = --jq ]; then jq -r "$3" "$file"; else cat "$file"; fi
EOF
chmod +x "$scratch/bin/gh"

repo=souther-lang/homebrew-souther
api="repos_${repo//\//_}"
sha=0123456789abcdef0123456789abcdef01234567
other=fedcba9876543210fedcba9876543210fedcba98
failures=0

# A run of tests.yml on $sha: <id> <event> <status> <conclusion> [<from> <branch> <made for> <made at>],
# <made for> being the pull requests GitHub lists on it as JSON.
run() {
  local prs='[{"number": 6, "base": {"ref": "main"}}]'
  [ -z "${7:-}" ] || prs="$7"
  jq -nc --argjson id "$1" --arg event "$2" --arg status "$3" --arg conclusion "$4" \
    --arg from "${5:-$repo}" --arg branch "${6:-bump}" --argjson prs "$prs" \
    --arg made "${8:-2026-12-18T10:00:00Z}" '{
      id: $id, event: $event, status: $status,
      conclusion: (if $conclusion == "" then null else $conclusion end),
      head_repository: {full_name: $from}, head_branch: $branch, pull_requests: $prs,
      created_at: $made}'
}

# Writes the answers of one case into a directory of its own and prints it. Each answer is a
# variable with the value of a pull request that is to be published; a case names what differs.
answers() {
  local dir="$scratch/$1"; shift
  local state=open draft=false base=main labels='[]' head="$sha" owner=souther-lang others=0
  local runs jobs=2 bottles=2 rebased='[]'
  runs="[$(run 7 pull_request completed success), $(run 5 pull_request completed failure)]"
  [ "$#" -eq 0 ] || local "$@"
  mkdir -p "$dir"
  jq -n --arg state "$state" --argjson draft "$draft" --arg base "$base" --argjson labels "$labels" \
    --arg head "$head" --arg owner "$owner" '{
      number: 6, state: $state, draft: $draft, base: {ref: $base},
      labels: [$labels[] | {name: .}],
      head: {sha: $head, ref: "bump", repo: {full_name: "\($owner)/homebrew-souther", owner: {login: $owner}}}}' \
    > "$dir/${api}_pulls_6.json"
  jq -n --argjson n "$others" '[{number: 6}] + [range($n) | {number: (8 + .)}]' \
    > "$dir/${api}_pulls_state_open_head_${owner}%3Abump_per_page_100.json"
  jq -n --argjson runs "$runs" '{workflow_runs: $runs}' \
    > "$dir/${api}_actions_workflows_tests.yml_runs_head_sha_${sha}_per_page_100.json"
  jq -n --argjson at "$rebased" '[{event: "labeled", created_at: "2026-12-18T11:00:00Z"}] +
      [$at[] | {event: "base_ref_changed", created_at: .}]' \
    > "$dir/${api}_issues_6_timeline_per_page_100.json"
  jq -n --argjson n "$jobs" '{jobs: ([range($n) | {name: "test-bot (os \(.))"}] + [{name: "publish-decision"}])}' \
    > "$dir/${api}_actions_runs_7_jobs_per_page_100.json"
  jq -n --argjson n "$bottles" '{artifacts: [range($n) | {name: "bottles_os\(.)"}, {name: "bottles_os\(.)"}]}' \
    > "$dir/${api}_actions_runs_7_artifacts_per_page_100.json"
  echo "$dir"
}

# <case> <expected status> <expected output, whole when the status is 0> <answers> [<number> [<sha>]]
expect() {
  local out err status
  set +e
  out="$(ANSWERS="$4" PATH="$scratch/bin:$PATH" GITHUB_REPOSITORY="$repo" \
    "$here/what-to-publish.sh" "${5:-6}" "${6:-$sha}" 2> "$scratch/err")"
  status=$?
  set -e
  err="$(cat "$scratch/err")"
  if [ "$2" -eq 0 ]; then
    [ "$status" -eq 0 ] && [ "$out" = "$3" ] && return
  else
    [ "$status" -eq "$2" ] && grep -qF -- "$3" <<< "$err" && return
  fi
  echo "FAIL: $1: ended $status, printed: $out, said: $err" >&2
  failures=$((failures + 1))
}

fork_run="$(run 7 pull_request completed success someone/homebrew-souther bump '[]')"

expect "a branch of this repository" 0 "publish=true
sha=$sha
run=7
branch=bump
own=true" "$(answers own)"
expect "a fork's branch" 0 "publish=true
sha=$sha
run=7
branch=bump
own=false" "$(answers fork owner=someone runs="[$fork_run]")"
expect "base changed before the run" 0 "publish=true
sha=$sha
run=7
branch=bump
own=true" "$(answers early rebased='["2026-12-18T09:00:00Z"]')"
expect "runs listed out of order" 0 "publish=true
sha=$sha
run=7
branch=bump
own=true" "$(answers unordered runs="[$(run 5 pull_request completed failure), $(run 7 pull_request completed success), $(run 3 pull_request completed failure)]")"
expect "already closed" 0 "publish=false" "$(answers closed state=closed)"

expect "a number written with a leading zero" 1 "not a pull request number" "$(answers zero)" 06
expect "a short commit name" 1 "not a full commit name" "$(answers short)" 6 "${sha:0:12}"
expect "a commit name in upper case" 1 "not a full commit name" \
  "$(answers upper)" 6 "$(tr a-f A-F <<< "$sha")"
expect "a draft" 1 "it is a draft" "$(answers draft draft=true)"
expect "into another branch" 1 "into release" "$(answers base base=release)"
expect "labelled to publish no bottles" 1 "it has CI-no-bottles" \
  "$(answers nobottles labels='["pr-pull", "CI-no-bottles"]')"
expect "pushed after the label" 1 "its head is $other" "$(answers moved head="$other")"
expect "another open pull request from the branch" 1 "#8 is open from souther-lang:bump" \
  "$(answers twice others=1)"
expect "never tested" 1 "has not run" "$(answers untested runs='[]')"
expect "newest run made by a push" 1 "was made by push" \
  "$(answers pushed runs="[$(run 9 push completed success), $(run 7 pull_request completed success)]")"
expect "newest run from another branch" 1 "is not from $repo:bump" \
  "$(answers elsewhere runs="[$(run 7 pull_request completed success "$repo" bump2)]")"
expect "newest run made for another pull request" 1 "was not made for #6 into main" \
  "$(answers foreign runs="[$(run 7 pull_request completed success "$repo" bump '[{"number": 9, "base": {"ref": "main"}}]')]")"
expect "newest run made while it was into another branch" 1 "was not made for #6 into main" \
  "$(answers oldbase runs="[$(run 7 pull_request completed success "$repo" bump '[{"number": 6, "base": {"ref": "release"}}]')]")"
expect "base changed after the run" 1 "its base was changed at 2026-12-18T10:30:00Z" \
  "$(answers rebased rebased='["2026-12-18T09:00:00Z", "2026-12-18T10:30:00Z"]')"
expect "newest run still going" 1 "is in_progress" \
  "$(answers going runs="[$(run 9 pull_request in_progress ''), $(run 7 pull_request completed success)]")"
expect "newest run failed" 1 "ended in failure" \
  "$(answers failed runs="[$(run 7 pull_request completed failure)]")"
expect "no test-bot job" 1 "has no test-bot job" "$(answers jobless jobs=0 bottles=0)"
expect "one job bottled nothing" 1 "bottles for 1 of its 2" "$(answers unbottled bottles=1)"
expect "bottles no job made" 1 "bottles for 3 of its 2" "$(answers overbottled bottles=3)"

set +e
GITHUB_REPOSITORY="$repo" "$here/what-to-publish.sh" 6 >/dev/null 2>&1
[ "$?" -eq 2 ] || { echo "FAIL: no commit named: not refused as a usage error" >&2; failures=$((failures + 1)); }
set -e

if [ "$failures" -ne 0 ]; then
  echo "$failures of what what-to-publish.sh decides did not answer as it has to" >&2
  exit 1
fi
echo "what-to-publish.sh publishes what it is to, and refuses each of what it is not to"
