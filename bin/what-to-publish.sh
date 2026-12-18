#!/usr/bin/env bash
# What publishing pull request <number> at commit <sha> is to publish, decided before anything is:
#
#   bin/what-to-publish.sh <number> <sha> <main's tests.yml>
#
# A publish is the pull request at one commit, and the bottles artifacts of one run of tests.yml
# from that commit, named by their ids and digests. The publish workflow acts on what this decides:
# brew pr-pull is held to the commit and downloads the bottles, this is taken again and has to
# print the same, and bin/what-was-pulled.sh holds what pr-pull downloaded to the decided
# artifacts' bytes before anything is published. pr-pull picks its run by a rule of its own (the
# last check suite of tests.yml on the commit, whatever its conclusion), so it is the bytes, not
# the rule, that say it picked the decided artifacts.
# <sha> is the commit someone chose: the head the label saw, or the one the dispatch names. There
# is no default, because the head now is a commit nobody chose. <main's tests.yml> says which
# systems are bottled; a pull_request run runs the pull request's own copy, which may test fewer.
#
# Prints, for $GITHUB_OUTPUT:
#   publish=false            when the pull request is already closed: it was published, by an
#                            earlier run or by hand, and there is nothing left to do;
#   publish=true, sha=<sha>, run=<id>, attempt=<n>, artifacts=<JSON>, branch=<head branch>,
#   own=<true|false>         when every one of these holds, and it exits 1 naming the first that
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
#   - its test-bot jobs test the systems main's tests.yml tests, and the artifacts brew pr-pull
#     downloads from it, the newest of each name matching bottles{,_*}, are exactly bottles_<os>
#     for each of those systems, and none has expired. A job that tested no formula uploads none
#     and still succeeds, so success alone does not say there is anything to publish.
# `artifacts` lists those artifacts' names, ids and digests, sorted by name. `own` says whether the
# head branch is in this repository, so it may be deleted after.
#
# GITHUB_REPOSITORY names the tap; gh is authenticated by GH_TOKEN.
set -euo pipefail

if [[ "$#" -ne 3 ]]
then
  echo "usage: what-to-publish.sh <number> <sha> <main's tests.yml>" >&2
  exit 2
fi
number="$1"
sha="$2"
matrix="$3"
repo="${GITHUB_REPOSITORY:?names the tap}"

refuse()
{
  echo "::error::#${number} is not published: $1" >&2
  exit 1
}

[[ "${number}" =~ ^[1-9][0-9]*$ ]] || refuse "${number} is not a pull request number as written"
[[ "${sha}" =~ ^[0-9a-f]{40}$ ]] || refuse "${sha} is not a full commit name in lower case"

pr="$(gh api "repos/${repo}/pulls/${number}")"
state="$(jq -r .state <<<"${pr}")"
if [[ "${state}" != open ]]
then
  echo "::notice::#${number} is ${state}, so it was published already or is not to be" >&2
  echo "publish=false"
  exit 0
fi

draft="$(jq -r .draft <<<"${pr}")"
[[ "${draft}" == false ]] || refuse "it is a draft"
base="$(jq -r .base.ref <<<"${pr}")"
[[ "${base}" == main ]] || refuse "it is into ${base}, and a publish pushes to main"
label="$(jq -r '[.labels[].name | select(. == "CI-syntax-only" or . == "CI-no-bottles")] | first // empty' <<<"${pr}")"
[[ -z "${label}" ]] || refuse "it has ${label}, under which brew pr-pull publishes no bottles"

head="$(jq -r .head.sha <<<"${pr}")"
[[ "${head}" == "${sha}" ]] || refuse "its head is ${head}, not ${sha}, the commit that was to be published"

from="$(jq -r .head.repo.full_name <<<"${pr}")"
owner="$(jq -r .head.repo.owner.login <<<"${pr}")"
branch="$(jq -r .head.ref <<<"${pr}")"
filter="$(jq -rn --arg head "${owner}:${branch}" '$head | @uri')"
others="$(gh api "repos/${repo}/pulls?state=open&head=${filter}&per_page=100" \
  --jq "[.[] | select(.number != ${number}) | \"#\(.number)\"] | join(\", \")")"
[[ -z "${others}" ]] || refuse "${others} is open from ${owner}:${branch} too, and tests.yml runs for each"

run="$(gh api "repos/${repo}/actions/workflows/tests.yml/runs?head_sha=${sha}&per_page=100" \
  --jq '.workflow_runs | max_by(.id) // empty')"
[[ -n "${run}" ]] || refuse "tests.yml has not run on ${sha}"
id="$(jq -r .id <<<"${run}")"
event="$(jq -r .event <<<"${run}")"
status="$(jq -r .status <<<"${run}")"
conclusion="$(jq -r .conclusion <<<"${run}")"
built="$(jq -r '"\(.head_repository.full_name):\(.head_branch)"' <<<"${run}")"
[[ "${event}" == pull_request ]] || refuse "run ${id} of tests.yml on ${sha}, the newest, was made by ${event}"
[[ "${built}" == "${from}:${branch}" ]] ||
  refuse "run ${id} of tests.yml on ${sha}, the newest, is not from ${from}:${branch}"
if [[ "${from}" == "${repo}" ]]
then
  jq -e --argjson n "${number}" 'any(.pull_requests[]; .number == $n and .base.ref == "main")' \
    <<<"${run}" >/dev/null || refuse "run ${id} of tests.yml on ${sha}, the newest, was not made for #${number} into main"
fi
rebased="$(gh api --paginate "repos/${repo}/issues/${number}/timeline?per_page=100" \
  --jq '.[] | select(.event == "base_ref_changed") | .created_at' | sort | tail -n 1)"
made="$(jq -r .created_at <<<"${run}")"
[[ -z "${rebased}" || "${rebased}" < "${made}" ]] ||
  refuse "its base was changed at ${rebased}, after run ${id} of tests.yml was made at ${made}"
[[ "${status}" == completed ]] || refuse "run ${id} of tests.yml on ${sha} is ${status}"
[[ "${conclusion}" == success ]] || refuse "run ${id} of tests.yml on ${sha} ended in ${conclusion}"

attempt="$(jq -r .run_attempt <<<"${run}")"

# The bottles main's tests.yml makes: bottles_<os> for each os of the test-bot job's matrix, listed
# or included.
wanted="$(ruby -ryaml -rjson -e '
  matrix = YAML.safe_load(File.read(ARGV[0])).dig("jobs", "test-bot", "strategy", "matrix") || {}
  systems = Array(matrix["os"]) + Array(matrix["include"]).map { |entry| entry["os"] }
  puts JSON.generate(systems.compact.uniq.map { |os| "bottles_#{os}" }.sort)
' "${matrix}")"
[[ "${wanted}" != "[]" ]] || refuse "${matrix} names no os for the test-bot job"

# The bottles the run's test-bot jobs make, a job's os being its name's first word in parentheses.
# The jobs endpoint gives the jobs of the run's latest attempt.
jobs="$(gh api "repos/${repo}/actions/runs/${id}/jobs?per_page=100" \
  --jq '[.jobs[] | select(.name | startswith("test-bot")) | .name]')"
[[ "${jobs}" != "[]" ]] || refuse "run ${id} of tests.yml has no test-bot job"
tested="$(jq -c '[.[] | capture("^test-bot \\((?<os>[^,)]+)[,)]") | "bottles_\(.os)"] | sort' \
  <<<"${jobs}")"
named="$(jq length <<<"${tested}")"
counted="$(jq length <<<"${jobs}")"
[[ "${named}" -eq "${counted}" ]] ||
  refuse "run ${id} of tests.yml has a test-bot job whose name does not say its os: ${jobs}"
[[ "${tested}" == "${wanted}" ]] ||
  refuse "run ${id} of tests.yml makes ${tested}, and main's tests.yml makes ${wanted}"

# The artifacts brew pr-pull downloads: of those matching bottles{,_*}, the newest of each name.
listed="$(gh api --paginate "repos/${repo}/actions/runs/${id}/artifacts?per_page=100" \
  --jq '.artifacts[] | select(.name == "bottles" or (.name | startswith("bottles_")))')"
pulled="$(jq -sc 'group_by(.name) | map(max_by(.created_at)) | sort_by(.name)' <<<"${listed}")"
names="$(jq -c '[.[].name]' <<<"${pulled}")"
[[ "${names}" == "${wanted}" ]] ||
  refuse "run ${id} of tests.yml has bottles ${names}, and its test-bot jobs make ${wanted}"
expired="$(jq -r '[.[] | select(.expired) | .name] | join(", ")' <<<"${pulled}")"
[[ -z "${expired}" ]] || refuse "run ${id} of tests.yml has bottles that expired: ${expired}"
artifacts="$(jq -c 'map({name, id, digest})' <<<"${pulled}")"

own=false
[[ "${from}" == "${repo}" ]] && own=true
echo "publish=true"
echo "sha=${sha}"
echo "run=${id}"
echo "attempt=${attempt}"
echo "artifacts=${artifacts}"
echo "branch=${branch}"
echo "own=${own}"
