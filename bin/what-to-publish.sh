#!/usr/bin/env bash
# What publishing pull request <number> at commit <sha> is to publish, decided before anything is:
#
#   bin/what-to-publish.sh <number> <sha>
#
# A publish is the pull request at one commit, and the bottles one run of tests.yml built from that
# commit. The publish workflow acts on what this decides: brew pr-pull is held to the commit, and
# picks its run by the same rule as this, the newest run of tests.yml on the commit; this is taken
# again once the bottles are downloaded, and nothing is published unless it names the same run.
# <sha> is the commit someone chose: the head the label saw, or the one the dispatch names. There
# is no default, because the head now is a commit nobody chose.
#
# Prints, for $GITHUB_OUTPUT:
#   publish=false            when the pull request is already closed: it was published, by an
#                            earlier run or by hand, and there is nothing left to do;
#   publish=true, sha=<sha>, run=<id>, branch=<head branch>, own=<true|false>
#                            when every one of these holds, and it exits 1 naming the first that
#                            does not:
#   - <number> is a pull request number as written, and <sha> a full commit name as GitHub writes
#     it, so the same publish is always named the same way;
#   - the pull request is not a draft, and is into main, which is where a publish pushes;
#   - it has neither CI-syntax-only nor CI-no-bottles, under which brew pr-pull publishes no
#     bottles;
#   - its head is <sha>;
#   - it is the only open pull request from its head branch;
#   - the newest run of tests.yml on <sha> was made for this pull request: a pull_request run from
#     its head repository and branch, listing it as into main when the branch is in this
#     repository (GitHub lists no pull request on a run from a fork), and made after its base was
#     last changed, since a run is built on the base it had;
#   - that run completed and succeeded;
#   - it has a test-bot job, and uploaded a bottles artifact for each of them and for nothing else.
#     A job that tested no formula uploads none and still succeeds, so success alone does not say
#     there is anything to publish.
# `own` says whether the head branch is in this repository, so it may be deleted after.
#
# GITHUB_REPOSITORY names the tap; gh is authenticated by GH_TOKEN.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: what-to-publish.sh <number> <sha>" >&2
  exit 2
fi
number="$1"
sha="$2"
repo="$GITHUB_REPOSITORY"

refuse() {
  echo "::error::#$number is not published: $1" >&2
  exit 1
}

[[ "$number" =~ ^[1-9][0-9]*$ ]] || refuse "$number is not a pull request number as written"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || refuse "$sha is not a full commit name in lower case"

pr="$(gh api "repos/$repo/pulls/$number")"
state="$(jq -r .state <<< "$pr")"
if [ "$state" != open ]; then
  echo "::notice::#$number is $state, so it was published already or is not to be" >&2
  echo "publish=false"
  exit 0
fi

[ "$(jq -r .draft <<< "$pr")" = false ] || refuse "it is a draft"
base="$(jq -r .base.ref <<< "$pr")"
[ "$base" = main ] || refuse "it is into $base, and a publish pushes to main"
label="$(jq -r '[.labels[].name | select(. == "CI-syntax-only" or . == "CI-no-bottles")] | first // empty' <<< "$pr")"
[ -z "$label" ] || refuse "it has $label, under which brew pr-pull publishes no bottles"

head="$(jq -r .head.sha <<< "$pr")"
[ "$head" = "$sha" ] || refuse "its head is $head, not $sha, the commit that was to be published"

from="$(jq -r .head.repo.full_name <<< "$pr")"
owner="$(jq -r .head.repo.owner.login <<< "$pr")"
branch="$(jq -r .head.ref <<< "$pr")"
filter="$(jq -rn --arg head "$owner:$branch" '$head | @uri')"
others="$(gh api "repos/$repo/pulls?state=open&head=$filter&per_page=100" \
  --jq "[.[] | select(.number != $number) | \"#\(.number)\"] | join(\", \")")"
[ -z "$others" ] || refuse "$others is open from $owner:$branch too, and tests.yml runs for each"

run="$(gh api "repos/$repo/actions/workflows/tests.yml/runs?head_sha=$sha&per_page=100" \
  --jq '.workflow_runs | max_by(.id) // empty')"
[ -n "$run" ] || refuse "tests.yml has not run on $sha"
id="$(jq -r .id <<< "$run")"
event="$(jq -r .event <<< "$run")"
status="$(jq -r .status <<< "$run")"
conclusion="$(jq -r .conclusion <<< "$run")"
[ "$event" = pull_request ] || refuse "run $id of tests.yml on $sha, the newest, was made by $event"
[ "$(jq -r '"\(.head_repository.full_name):\(.head_branch)"' <<< "$run")" = "$from:$branch" ] ||
  refuse "run $id of tests.yml on $sha, the newest, is not from $from:$branch"
if [ "$from" = "$repo" ]; then
  jq -e --argjson n "$number" 'any(.pull_requests[]; .number == $n and .base.ref == "main")' \
    <<< "$run" > /dev/null || refuse "run $id of tests.yml on $sha, the newest, was not made for #$number into main"
fi
rebased="$(gh api --paginate "repos/$repo/issues/$number/timeline?per_page=100" \
  --jq '.[] | select(.event == "base_ref_changed") | .created_at' | sort | tail -n 1)"
made="$(jq -r .created_at <<< "$run")"
[[ -z "$rebased" || "$rebased" < "$made" ]] ||
  refuse "its base was changed at $rebased, after run $id of tests.yml was made at $made"
[ "$status" = completed ] || refuse "run $id of tests.yml on $sha is $status"
[ "$conclusion" = success ] || refuse "run $id of tests.yml on $sha ended in $conclusion"

jobs="$(gh api "repos/$repo/actions/runs/$id/jobs?per_page=100" \
  --jq '[.jobs[] | select(.name | startswith("test-bot"))] | length')"
bottles="$(gh api "repos/$repo/actions/runs/$id/artifacts?per_page=100" \
  --jq '[.artifacts[] | select(.name | startswith("bottles")) | .name] | unique | length')"
[ "$jobs" -gt 0 ] || refuse "run $id of tests.yml has no test-bot job"
[ "$bottles" -eq "$jobs" ] ||
  refuse "run $id of tests.yml uploaded bottles for $bottles of its $jobs test-bot jobs"

own=false
[ "$from" = "$repo" ] && own=true
echo "publish=true"
echo "sha=$sha"
echo "run=$id"
echo "branch=$branch"
echo "own=$own"
