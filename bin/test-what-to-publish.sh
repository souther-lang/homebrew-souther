#!/usr/bin/env bash
# Holds bin/what-to-publish.sh to what it says, with GitHub's answers written here as GitHub gives
# them (runs newest first): a pull request that is to be published is, with everything the later
# steps act on, and each thing that is not to be refused is refused, for the reason it names. CI
# runs this on every change.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "${scratch}"' EXIT

# gh, answering `gh api [--paginate] <path> [--jq <filter>]` from $ANSWERS/<path with / ? & = as _>.json.
mkdir "${scratch}/bin"
cat >"${scratch}/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == api ]] || { echo "fake gh: only api" >&2; exit 2; }
shift
[[ "$1" != --paginate ]] || shift
path="$(tr '/?&=' '____' <<< "$1")"
file="${ANSWERS}/${path}.json"
[[ -f "${file}" ]] || { echo "fake gh: nothing for $1" >&2; exit 1; }
if [[ "${2:-}" == --jq ]]; then jq -r "$3" "${file}"; else cat "${file}"; fi
EOF
chmod +x "${scratch}/bin/gh"

repo=souther-lang/homebrew-souther
api="repos_${repo//\//_}"
sha=0123456789abcdef0123456789abcdef01234567
other=fedcba9876543210fedcba9876543210fedcba98
upper="$(tr a-f A-F <<<"${sha}")"
cases=0
failures=0

# Sets <variable> to a run of tests.yml on $sha:
#   run <variable> <id> <event> <status> <conclusion> [<from> <branch> <made for> <attempt>]
# <made for> being the pull requests GitHub lists on it as JSON. It sets a variable rather than
# printing, so that a failure is not lost in a command substitution.
run()
{
  local prs='[{"number": 6, "base": {"ref": "main"}}]' json
  [[ -z "${8:-}" ]] || prs="$8"
  json="$(jq -nc --argjson id "$2" --arg event "$3" --arg status "$4" --arg conclusion "$5" \
    --arg from "${6:-${repo}}" --arg branch "${7:-bump}" --argjson prs "${prs}" \
    --argjson attempt "${9:-1}" '{
      id: $id, run_attempt: $attempt, event: $event, status: $status,
      conclusion: (if $conclusion == "" then null else $conclusion end),
      head_repository: {full_name: $from}, head_branch: $branch, pull_requests: $prs,
      created_at: "2026-12-18T10:00:00Z"}')"
  printf -v "$1" '%s' "${json}"
}
passed='' older='' oldest='' failed='' going='' pushed='' forked='' elsewhere='' foreign='' oldbase=''
retried=''
run retried 7 pull_request completed success "${repo}" bump '' 2
run passed 7 pull_request completed success
run older 5 pull_request completed failure
run oldest 3 pull_request completed failure
run failed 7 pull_request completed failure
run going 9 pull_request in_progress ''
run pushed 9 push completed success
run forked 7 pull_request completed success someone/homebrew-souther bump '[]'
other_fork=''
run other_fork 7 pull_request completed success another/homebrew-souther bump '[]'
run elsewhere 7 pull_request completed success "${repo}" bump2
run foreign 7 pull_request completed success "${repo}" bump '[{"number": 9, "base": {"ref": "main"}}]'
run oldbase 7 pull_request completed success "${repo}" bump '[{"number": 6, "base": {"ref": "release"}}]'

# The jobs of tests.yml as GitHub names them, and the artifacts they upload.
macos='test-bot (macos-26)'
linux='test-bot (ubuntu-latest, ghcr.io/homebrew/brew:main, --privileged)'
matrix="$(jq -nc --arg macos "${macos}" --arg linux "${linux}" '[$linux, $macos, "publish-decision"]')"
# main's tests.yml, its matrix written as tests.yml writes it: one os listed, one included.
main_tests='jobs:
  test-bot:
    strategy:
      matrix:
        os: [ macos-26 ]
        include:
          - os: ubuntu-latest
            container:
              image: ghcr.io/homebrew/brew:main'
one_system='jobs:
  test-bot:
    strategy:
      matrix:
        os: [ macos-26 ]'
# The same two systems written the other way round, with an include that adds to a listed os and
# one that names none.
reordered='jobs:
  test-bot:
    strategy:
      matrix:
        os: [ ubuntu-latest ]
        include:
          - os: macos-26
          - os: ubuntu-latest
            container:
              image: ghcr.io/homebrew/brew:main
          - experimental: true'
# tests.yml as it is on this branch, which is main's once merged.
real_tests="$(<"${here}/../.github/workflows/tests.yml")"
no_system='jobs:
  test-bot:
    runs-on: ubuntu-latest'
# Sets <variable> to an artifact of run 7: artifact <variable> <name> <id> [<created at> <expired>]
artifact()
{
  local json
  json="$(jq -nc --arg name "$2" --argjson id "$3" --arg made "${4:-2026-12-18T10:05:00Z}" \
    --argjson expired "${5:-false}" \
    '{name: $name, id: $id, digest: "sha256:\($id)", created_at: $made, expired: $expired}')"
  printf -v "$1" '%s' "${json}"
}
mac_bottles='' linux_bottles='' newer_linux='' stale_linux='' unused='' backup='' windows=''
artifact mac_bottles bottles_macos-26 71
artifact linux_bottles bottles_ubuntu-latest 72
artifact newer_linux bottles_ubuntu-latest 82 2026-12-18T10:20:00Z
artifact stale_linux bottles_ubuntu-latest 72 2026-12-18T10:05:00Z true
artifact unused bottles-not-used 73
artifact backup bottlesBackup 74
artifact windows bottles_windows-latest 75
plain=''
artifact plain bottles 76
uploaded="[${linux_bottles}, ${mac_bottles}]"

# Writes GitHub's answers into <dir>. Each answer is a variable with the value of a pull request
# that is to be published; <name>=<value> arguments say what differs.
answers()
{
  local dir="$1"
  shift
  local state=open draft=false base=main labels='[]' head="${sha}" owner=souther-lang others=0
  local runs="[${passed}, ${older}]" rebased='[]' number=6 given="${sha}"
  local tests="${main_tests}" jobs="${matrix}" artifacts="${uploaded}"
  [[ "$#" -eq 0 ]] || local "$@"
  mkdir -p "${dir}"
  printf '%s\n' "${tests}" >"${dir}/tests.yml"
  jq -n --arg state "${state}" --argjson draft "${draft}" --arg base "${base}" \
    --argjson labels "${labels}" --arg head "${head}" --arg owner "${owner}" '{
      number: 6, state: $state, draft: $draft, base: {ref: $base},
      labels: [$labels[] | {name: .}],
      head: {sha: $head, ref: "bump",
             repo: {full_name: "\($owner)/homebrew-souther", owner: {login: $owner}}}}' \
    >"${dir}/${api}_pulls_6.json"
  jq -n --argjson n "${others}" '[{number: 6}] + [range($n) | {number: (8 + .)}]' \
    >"${dir}/${api}_pulls_state_open_head_${owner}%3Abump_per_page_100.json"
  jq -n --argjson runs "${runs}" '{workflow_runs: $runs}' \
    >"${dir}/${api}_actions_workflows_tests.yml_runs_head_sha_${sha}_per_page_100.json"
  jq -n --argjson at "${rebased}" '[{event: "labeled", created_at: "2026-12-18T11:00:00Z"}] +
      [$at[] | {event: "base_ref_changed", created_at: .}]' \
    >"${dir}/${api}_issues_6_timeline_per_page_100.json"
  jq -n --argjson names "${jobs}" '{jobs: [$names[] | {name: .}]}' \
    >"${dir}/${api}_actions_runs_7_jobs_per_page_100.json"
  jq -n --argjson artifacts "${artifacts}" '{artifacts: $artifacts}' \
    >"${dir}/${api}_actions_runs_7_artifacts_per_page_100.json"
  printf '%s\n%s\n' "${number}" "${given}" >"${dir}/arguments"
}

# <case> <expected status> <expected output, whole when the status is 0> [<name>=<value> ...],
# where number= and given= name the pull request and commit the script is given.
expect()
{
  local name="$1" want="$2" text="$3" dir out err status number given
  shift 3
  cases=$((cases + 1))
  dir="${scratch}/case${cases}"
  answers "${dir}" "$@"
  {
    read -r number
    read -r given
  } <"${dir}/arguments"
  set +e
  out="$(ANSWERS="${dir}" PATH="${scratch}/bin:${PATH}" GITHUB_REPOSITORY="${repo}" \
    "${here}/what-to-publish.sh" "${number}" "${given}" "${dir}/tests.yml" 2>"${dir}/err")"
  status=$?
  set -e
  err="$(<"${dir}/err")"
  if [[ "${want}" -eq 0 ]]
  then
    [[ "${status}" -eq 0 && "${out}" == "${text}" ]] && return
  else
    [[ "${status}" -eq "${want}" && "${err}" == *"${text}"* ]] && return
  fi
  echo "FAIL: ${name}: ended ${status}, printed: ${out}, said: ${err}" >&2
  failures=$((failures + 1))
}

decided='[{"name":"bottles_macos-26","id":71,"digest":"sha256:71"},{"name":"bottles_ubuntu-latest","id":72,"digest":"sha256:72"}]'
published="publish=true
sha=${sha}
run=7
attempt=1
artifacts=${decided}
branch=bump
own=true"

expect "a branch of this repository" 0 "${published}"
expect "this branch's own tests.yml" 0 "${published}" tests="${real_tests}"
expect "main's matrix written another way" 0 "${published}" tests="${reordered}"
expect "base changes listed out of order" 1 "its base was changed at 2026-12-18T10:30:00Z" \
  rebased='["2026-12-18T10:30:00Z", "2026-12-18T09:00:00Z"]'
expect "a later attempt of the run" 0 "${published/attempt=1/attempt=2}" runs="[${retried}]"
expect "the newest artifact of a name" 0 "${published/\"id\":72,\"digest\":\"sha256:72\"/\"id\":82,\"digest\":\"sha256:82\"}" \
  artifacts="[${linux_bottles}, ${newer_linux}, ${mac_bottles}]"
expect "an artifact pr-pull does not download" 0 "${published}" \
  artifacts="[${linux_bottles}, ${backup}, ${mac_bottles}]"
expect "a fork's branch" 0 "${published/own=true/own=false}" owner=someone runs="[${forked}]"
expect "base changed before the run" 0 "${published}" rebased='["2026-12-18T09:00:00Z"]'
expect "runs listed out of order" 0 "${published}" runs="[${older}, ${passed}, ${oldest}]"
expect "already closed" 0 "publish=false" state=closed

expect "a number written with a leading zero" 1 "not a pull request number" number=06
expect "a short commit name" 1 "not a full commit name" given="${sha:0:12}"
expect "a commit name in upper case" 1 "not a full commit name" given="${upper}"
expect "a draft" 1 "it is a draft" draft=true
expect "into another branch" 1 "into release" base=release
expect "labelled to publish no bottles" 1 "it has CI-no-bottles" labels='["pr-pull", "CI-no-bottles"]'
expect "labelled for syntax only" 1 "it has CI-syntax-only" labels='["CI-syntax-only"]'
expect "pushed after the named commit" 1 "its head is ${other}" head="${other}"
expect "another open pull request from the branch" 1 "#8 is open from souther-lang:bump" others=1
expect "never tested" 1 "has not run" runs='[]'
expect "newest run made by a push" 1 "was made by push" runs="[${pushed}, ${passed}]"
expect "newest run from another branch" 1 "is not from ${repo}:bump" runs="[${elsewhere}]"
expect "newest run from another fork's branch of the same name" 1 \
  "is not from someone/homebrew-souther:bump" owner=someone runs="[${other_fork}]"
expect "newest run made for another pull request" 1 "was not made for #6 into main" \
  runs="[${foreign}]"
expect "newest run made while it was into another branch" 1 "was not made for #6 into main" \
  runs="[${oldbase}]"
expect "base changed after the run" 1 "its base was changed at 2026-12-18T10:30:00Z" \
  rebased='["2026-12-18T09:00:00Z", "2026-12-18T10:30:00Z"]'
expect "newest run still going" 1 "is in_progress" runs="[${going}, ${passed}]"
expect "newest run failed" 1 "ended in failure" runs="[${failed}]"
expect "main's tests.yml naming no system" 1 "names no os for the test-bot job" tests="${no_system}"
expect "main bottling fewer systems than the run tested" 1 \
  "makes [\"bottles_macos-26\",\"bottles_ubuntu-latest\"], and main's tests.yml makes [\"bottles_macos-26\"]" \
  tests="${one_system}"
expect "no test-bot job" 1 "run 7 of tests.yml has no test-bot job" jobs='["publish-decision"]'
expect "a test-bot job not saying its os" 1 "does not say its os" jobs='["test-bot", "publish-decision"]'
fewer="$(jq -c '[.[0], .[2]]' <<<"${matrix}")"
expect "a pull request testing fewer systems than main" 1 \
  "makes [\"bottles_ubuntu-latest\"], and main's tests.yml makes" \
  jobs="${fewer}" artifacts="[${linux_bottles}]"
expect "an artifact named bottles alone" 1 "has bottles [\"bottles\"," \
  artifacts="[${plain}, ${linux_bottles}, ${mac_bottles}]"
expect "one job bottled nothing" 1 'has bottles ["bottles_macos-26"]' artifacts="[${mac_bottles}]"
expect "a name pr-pull does not download in place of one" 1 'has bottles ["bottles_macos-26"]' \
  artifacts="[${unused}, ${mac_bottles}]"
expect "bottles no job made" 1 "has bottles" artifacts="[${linux_bottles}, ${mac_bottles}, ${windows}]"
expect "bottles that expired" 1 "expired: bottles_ubuntu-latest" \
  artifacts="[${stale_linux}, ${mac_bottles}]"

set +e
GITHUB_REPOSITORY="${repo}" "${here}/what-to-publish.sh" 6 "${sha}" >/dev/null 2>&1
usage=$?
set -e
if [[ "${usage}" -ne 2 ]]
then
  echo "FAIL: no commit named: ended ${usage}, not as a usage error" >&2
  failures=$((failures + 1))
fi

if [[ "${failures}" -ne 0 ]]
then
  echo "${failures} of what what-to-publish.sh decides did not answer as it has to" >&2
  exit 1
fi
echo "what-to-publish.sh publishes what it is to, and refuses each of what it is not to"
