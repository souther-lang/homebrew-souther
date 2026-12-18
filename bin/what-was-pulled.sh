#!/usr/bin/env bash
# Holds what brew pr-pull downloaded to the artifacts bin/what-to-publish.sh decided on:
#
#   bin/what-was-pulled.sh <bottle directory> <artifacts>
#
# <artifacts> is the decision's `artifacts`, a JSON list of names, ids and digests. pr-pull picks
# its run by its own rule and unpacks each artifact it downloads into <bottle directory>, so this
# downloads each decided artifact again, requires its bytes to have the decided digest and no file
# name to be in two of them, unpacks them together, and requires <bottle directory> to hold
# exactly those files, at any depth, with exactly those bytes. It exits 1 naming the first
# difference, before anything is published.
#
# GITHUB_REPOSITORY names the tap; gh is authenticated by GH_TOKEN.
set -euo pipefail

if [[ "$#" -ne 2 ]]
then
  echo "usage: what-was-pulled.sh <bottle directory> <artifacts>" >&2
  exit 2
fi
pulled="$1"
artifacts="$2"
repo="${GITHUB_REPOSITORY:?names the tap}"

refuse()
{
  echo "::error::what pr-pull downloaded is not what was decided: $1" >&2
  exit 1
}

[[ -d "${pulled}" ]] || refuse "${pulled} is not a directory"
count="$(jq length <<<"${artifacts}")"
[[ "${count}" -gt 0 ]] || refuse "no artifact was decided"

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
mkdir "${work}/decided"

index=0
while [[ "${index}" -lt "${count}" ]]
do
  id="$(jq -r ".[${index}].id" <<<"${artifacts}")"
  name="$(jq -r ".[${index}].name" <<<"${artifacts}")"
  digest="$(jq -r ".[${index}].digest" <<<"${artifacts}")"
  gh api "repos/${repo}/actions/artifacts/${id}/zip" >"${work}/${id}.zip"
  sum="$(shasum -a 256 "${work}/${id}.zip")"
  [[ "sha256:${sum%% *}" == "${digest}" ]] ||
    refuse "artifact ${id} (${name}) is sha256:${sum%% *}, not ${digest}"
  unzip -Z1 "${work}/${id}.zip" >"${work}/entries"
  sed '/\/$/d' "${work}/entries" >>"${work}/names"
  unzip -q -n "${work}/${id}.zip" -d "${work}/decided"
  index=$((index + 1))
done

# pr-pull unpacks every artifact into one directory, so a name two artifacts hold is one file there,
# and which artifact's bytes it has is not decided.
twice="$(sort "${work}/names" | uniq -d)"
[[ -z "${twice}" ]] || refuse "more than one decided artifact holds ${twice//$'\n'/, }"

if ! difference="$(diff -r "${work}/decided" "${pulled}" 2>&1)"
then
  refuse "${difference//${work}\/decided/decided}"
fi
echo "${pulled} holds exactly the files of the ${count} decided artifacts"
