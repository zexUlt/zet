#!/usr/bin/env bash
# Whether a scheduled run has anything new to test: it has when trunk has
# moved since the last scheduled run of the same workflow that ran to an end.
# Success and failure count; a cancelled or timed out run proved nothing, and
# the next schedule runs in full.
#
# Prints `due=true` or `due=false`. When trunk has not moved and that run
# failed, it prints `due=false` and exits 1: the jobs skip, but the run fails,
# so that the run list and the fuzz soak badge, which reads scheduled runs,
# keep showing a failure nothing has fixed. Each such run is itself a failed
# scheduled run at the same commit, so the failure carries on until trunk
# moves; a dispatch is not a scheduled run and does not end it.
#
# The lookup failing is not a reason to skip a night: it prints `due=true`.
#
# Usage: tools/ci_schedule_due.sh REPO WORKFLOW_FILE SHA
#   REPO           owner/name
#   WORKFLOW_FILE  the file name under .github/workflows/, e.g. fuzz-soak.yml
#   SHA            the commit this run tests
# Needs gh and a token that can read actions (GH_TOKEN).
set -uo pipefail

if [ $# -ne 3 ]; then
    echo "usage: $0 REPO WORKFLOW_FILE SHA" >&2
    exit 2
fi
repo=$1 workflow=$2 sha=$3

# The run in progress is not completed, so it is not among these.
if ! last=$(gh api "repos/$repo/actions/workflows/$workflow/runs?event=schedule&branch=trunk&status=completed&per_page=50" \
        --jq '[.workflow_runs[] | select(.conclusion == "success" or .conclusion == "failure")][0]
              | select(. != null) | [.head_sha, .conclusion, .html_url] | @tsv'); then
    echo "::warning::could not list the scheduled runs of $workflow; running everything"
    echo due=true
    exit 0
fi

if [ -z "$last" ]; then
    echo "no finished scheduled run of $workflow to compare with" >&2
    echo due=true
    exit 0
fi

IFS=$'\t' read -r last_sha conclusion url <<<"$last"

if [ "$last_sha" != "$sha" ]; then
    echo "trunk moved since $url: $last_sha -> $sha" >&2
    echo due=true
    exit 0
fi

echo due=false
if [ "$conclusion" = failure ]; then
    echo "::error::trunk is still at $sha, as in $url, which failed; nothing new to test"
    exit 1
fi
echo "::notice::trunk is still at $sha, as in $url, which passed; nothing new to test"
