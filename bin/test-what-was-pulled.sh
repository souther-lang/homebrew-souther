#!/usr/bin/env bash
# Holds bin/what-was-pulled.sh to what it says, with the artifacts GitHub serves written here: a
# bottle directory holding exactly the decided artifacts' files passes, and each way it can differ
# from them is refused. CI runs this on every change.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "${scratch}"' EXIT

# gh, answering `gh api <path>` from $ANSWERS/<path with / as _>.
mkdir "${scratch}/bin"
cat >"${scratch}/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == api ]] || { echo "fake gh: only api" >&2; exit 2; }
path="$(tr '/' '_' <<< "$2")"
[[ -f "${ANSWERS}/${path}" ]] || { echo "fake gh: nothing for $2" >&2; exit 1; }
cat "${ANSWERS}/${path}"
EOF
chmod +x "${scratch}/bin/gh"

repo=souther-lang/homebrew-souther
cases=0
failures=0

# Two artifacts as GitHub serves them, each a zip of one system's bottle and its JSON.
served="${scratch}/served"
mkdir -p "${served}" "${scratch}/macos" "${scratch}/linux"
printf 'mac bottle' >"${scratch}/macos/souther--1.0.arm64_tahoe.bottle.tar.gz"
printf '{"mac": 1}' >"${scratch}/macos/souther--1.0.arm64_tahoe.bottle.json"
printf 'linux bottle' >"${scratch}/linux/souther--1.0.x86_64_linux.bottle.tar.gz"
printf '{"linux": 1}' >"${scratch}/linux/souther--1.0.x86_64_linux.bottle.json"
(cd "${scratch}/macos" && zip -q "${scratch}/macos.zip" ./*)
(cd "${scratch}/linux" && zip -q "${scratch}/linux.zip" ./*)
mv "${scratch}/macos.zip" "${served}/repos_${repo//\//_}_actions_artifacts_71_zip"
mv "${scratch}/linux.zip" "${served}/repos_${repo//\//_}_actions_artifacts_72_zip"
mac_sum="$(shasum -a 256 "${served}/repos_${repo//\//_}_actions_artifacts_71_zip")"
linux_sum="$(shasum -a 256 "${served}/repos_${repo//\//_}_actions_artifacts_72_zip")"
decided="$(jq -nc --arg mac "sha256:${mac_sum%% *}" --arg linux "sha256:${linux_sum%% *}" '[
  {name: "bottles_macos-26", id: 71, digest: $mac},
  {name: "bottles_ubuntu-latest", id: 72, digest: $linux}]')"

# An artifact holding a file in a directory, and one holding a file the macOS artifact holds too.
mkdir -p "${scratch}/nested/logs" "${scratch}/again"
printf 'a log' >"${scratch}/nested/logs/test.log"
cp "${scratch}/macos/souther--1.0.arm64_tahoe.bottle.json" "${scratch}/again/"
(cd "${scratch}/nested" && zip -q -r "${scratch}/nested.zip" logs)
(cd "${scratch}/again" && zip -q "${scratch}/again.zip" ./*)
mv "${scratch}/nested.zip" "${served}/repos_${repo//\//_}_actions_artifacts_73_zip"
mv "${scratch}/again.zip" "${served}/repos_${repo//\//_}_actions_artifacts_74_zip"
nested_sum="$(shasum -a 256 "${served}/repos_${repo//\//_}_actions_artifacts_73_zip")"
again_sum="$(shasum -a 256 "${served}/repos_${repo//\//_}_actions_artifacts_74_zip")"
with_nested="$(jq -c --arg sum "sha256:${nested_sum%% *}" '. + [{name: "bottles_logs", id: 73, digest: $sum}]' \
  <<<"${decided}")"
mkdir -p "${scratch}/sibling/logs"
printf 'another log' >"${scratch}/sibling/logs/other.log"
(cd "${scratch}/sibling" && zip -q -r "${scratch}/sibling.zip" logs)
mv "${scratch}/sibling.zip" "${served}/repos_${repo//\//_}_actions_artifacts_75_zip"
sibling_sum="$(shasum -a 256 "${served}/repos_${repo//\//_}_actions_artifacts_75_zip")"
with_siblings="$(jq -c --arg sum "sha256:${sibling_sum%% *}" '. + [{name: "bottles_more", id: 75, digest: $sum}]' \
  <<<"${with_nested}")"
with_again="$(jq -c --arg sum "sha256:${again_sum%% *}" '. + [{name: "bottles_again", id: 74, digest: $sum}]' \
  <<<"${decided}")"

# Sets up a bottle directory as pr-pull leaves it: both artifacts unpacked into one directory.
pulled()
{
  local made="${scratch}/pulled${cases}"
  mkdir -p "${made}"
  cp "${scratch}/macos/"* "${scratch}/linux/"* "${made}/"
  printf -v "$1" '%s' "${made}"
}

# <case> <expected status> <expected text> <bottle directory> <artifacts>
expect()
{
  local status said
  set +e
  said="$(ANSWERS="${served}" PATH="${scratch}/bin:${PATH}" GITHUB_REPOSITORY="${repo}" \
    "${here}/what-was-pulled.sh" "$4" "$5" 2>&1)"
  status=$?
  set -e
  [[ "${status}" -eq "$2" && "${said}" == *"$3"* ]] && return
  echo "FAIL: $1: ended ${status}, said: ${said}" >&2
  failures=$((failures + 1))
}

dir=''
cases=1
pulled dir
expect "exactly the decided files" 0 "holds exactly the files of the 2 decided artifacts" \
  "${dir}" "${decided}"

cases=2
pulled dir
printf 'another linux bottle' >"${dir}/souther--1.0.x86_64_linux.bottle.tar.gz"
expect "a file with other bytes" 1 "souther--1.0.x86_64_linux.bottle.tar.gz" "${dir}" "${decided}"

cases=3
pulled dir
printf 'x' >"${dir}/souther--1.0.x86_64_linux.bottle.extra"
expect "a file no decided artifact holds" 1 "Only in ${dir}" "${dir}" "${decided}"

cases=4
pulled dir
rm "${dir}/souther--1.0.arm64_tahoe.bottle.json"
expect "a decided file missing" 1 "Only in decided" "${dir}" "${decided}"

cases=5
pulled dir
tampered="$(jq -c '.[1].digest = "sha256:0"' <<<"${decided}")"
expect "an artifact whose bytes are not its digest" 1 "is sha256:${linux_sum%% *}, not sha256:0" \
  "${dir}" "${tampered}"

cases=6
pulled dir
expect "no artifact decided" 1 "no artifact was decided" "${dir}" '[]'

cases=7
expect "no bottle directory" 1 "is not a directory" "${scratch}/nowhere" "${decided}"

cases=8
pulled dir
mkdir "${dir}/logs"
printf 'another log' >"${dir}/logs/test.log"
expect "a file in a directory with other bytes" 1 "logs/test.log" "${dir}" "${with_nested}"

cases=9
pulled dir
cp -R "${scratch}/nested/logs" "${dir}/"
expect "a file in a directory as decided" 0 "holds exactly the files of the 3 decided artifacts" \
  "${dir}" "${with_nested}"

cases=11
pulled dir
cp -R "${scratch}/nested/logs" "${dir}/"
cp "${scratch}/sibling/logs/other.log" "${dir}/logs/"
expect "two artifacts holding one directory" 0 "holds exactly the files of the 4 decided artifacts" \
  "${dir}" "${with_siblings}"

cases=10
pulled dir
expect "two artifacts holding one name" 1 \
  "more than one decided artifact holds souther--1.0.arm64_tahoe.bottle.json" "${dir}" "${with_again}"

set +e
GITHUB_REPOSITORY="${repo}" "${here}/what-was-pulled.sh" "${scratch}" >/dev/null 2>&1
usage=$?
set -e
if [[ "${usage}" -ne 2 ]]
then
  echo "FAIL: no artifacts given: ended ${usage}, not as a usage error" >&2
  failures=$((failures + 1))
fi

if [[ "${failures}" -ne 0 ]]
then
  echo "${failures} of what what-was-pulled.sh holds did not answer as it has to" >&2
  exit 1
fi
echo "what-was-pulled.sh passes exactly the decided files, and refuses each way to differ from them"
