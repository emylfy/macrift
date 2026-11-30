#!/usr/bin/env bash
set -euo pipefail
wait_for_ci=false
if [[ "${1:-}" == --wait ]]; then wait_for_ci=true; shift; fi
commit="${1:?commit required}"
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || exit 2
for (( attempt=0; attempt<60; attempt++ )); do
    result=$(gh run list --repo emylfy/macrift --workflow ci.yml --branch main --event push --commit "$commit" --limit 1 --json headSha,status,conclusion --jq '.[0] | [.headSha,.status,.conclusion] | @tsv')
    if [[ "$result" == "$commit"$'\tcompleted\tsuccess' ]]; then exit 0; fi
    if [[ "$result" == "$commit"$'\tcompleted\t'* ]] || ! $wait_for_ci; then
        printf 'Required CI did not succeed for %s: %s\n' "$commit" "$result" >&2
        exit 1
    fi
    sleep 5
done
printf 'Timed out waiting for CI\n' >&2
exit 1
