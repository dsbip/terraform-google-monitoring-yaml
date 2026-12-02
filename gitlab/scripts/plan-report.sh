#!/bin/sh
# =============================================================================
# Usage: plan-report.sh <saved plan> <report file>
#
# Writes the GitLab Terraform report of a saved plan: how many resources it
# creates, updates and deletes, as {"create":N,"update":N,"delete":N}. GitLab
# shows it in the merge request. A replaced resource counts as one create and
# one delete, as in GitLab's own report.
#
# The JSON form of a plan contains the values of sensitive variables, so it is
# only written to a temporary directory and removed again; the report holds
# nothing but the three numbers. terraform console does the counting, so no
# jq is needed (the hashicorp/terraform image has none).
# =============================================================================
set -eu

if [ "$#" -ne 2 ]; then
  echo "usage: plan-report.sh <saved plan> <report file>" >&2
  exit 2
fi
plan=$1
report=$2

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

terraform show -json "${plan}" >"${work}/plan.json"

# terraform console runs in the empty temporary directory (and without the
# deployment's TF_DATA_DIR or workspace), so it loads no configuration and no
# state. It prints the resulting string in quotes.
counts=$(
  unset TF_DATA_DIR TF_WORKSPACE
  cd "${work}" &&
    echo 'format("%d %d %d", [for action in ["create", "update", "delete"] : try(length([for change in jsondecode(file("plan.json")).resource_changes : change if contains(change.change.actions, action)]), 0)]...)' |
    terraform console | tr -d '"\r'
)

# Expect exactly three numbers.
case "${counts}" in
  *[!0-9\ ]* | "")
    echo "plan-report.sh: unexpected output from terraform console: ${counts}" >&2
    exit 1
    ;;
  *) ;;
esac
# shellcheck disable=SC2086 # split the three numbers into $1 $2 $3
set -- ${counts}
if [ "$#" -ne 3 ]; then
  echo "plan-report.sh: unexpected output from terraform console: ${counts}" >&2
  exit 1
fi

printf '{"create":%s,"update":%s,"delete":%s}\n' "$1" "$2" "$3" >"${report}"
echo "Plan report: $1 to create, $2 to update, $3 to delete"
