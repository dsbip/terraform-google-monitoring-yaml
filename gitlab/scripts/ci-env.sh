# shellcheck shell=sh
# =============================================================================
# Environment of the jobs that use Google Cloud and the Terraform state (plan
# and apply in gitlab/.gitlab-ci.yml). Source it rather than running it:
#
#   . gitlab/scripts/ci-env.sh
#
# 1. GitLab-managed Terraform state: exports the TF_HTTP_* variables read by
#    the http backend of gitlab/deployment.
# 2. Google Cloud credentials for the google provider, from the first of
#      GCP_WORKLOAD_IDENTITY_PROVIDER   workload identity federation (no key),
#                                       with GCP_DEPLOY_SERVICE_ACCOUNT or
#                                       GCP_SERVICE_ACCOUNT
#      GOOGLE_CREDENTIALS, GOOGLE_APPLICATION_CREDENTIALS or
#      GOOGLE_OAUTH_ACCESS_TOKEN        a key file or token in CI/CD variables
#      GCP_USE_RUNNER_CREDENTIALS=true  the runner's own credentials
#
# POSIX sh only: the hashicorp/terraform image has no bash.
# =============================================================================

ci_env_fail() {
  printf 'ci-env.sh: %s\n' "$*" >&2
  exit 1
}

# --- 1. GitLab-managed Terraform state ----------------------------------------
# Environment variables rather than "terraform init -backend-config=...":
# -backend-config values are stored in the saved plan, so the apply job would
# reuse the plan job's job token, which stops working when the plan job ends.
# Variables that are already set win, e.g. TF_HTTP_ADDRESS to use another
# project's state.
if [ -z "${TF_HTTP_ADDRESS:-}" ]; then
  case "${TF_STATE_NAME:-monitoring}" in
    *[!A-Za-z0-9._-]*)
      ci_env_fail "TF_STATE_NAME may only contain letters, digits, '.', '_' and '-' (got '${TF_STATE_NAME}')"
      ;;
    *) ;;
  esac
  if [ -z "${CI_API_V4_URL:-}" ] || [ -z "${CI_PROJECT_ID:-}" ]; then
    ci_env_fail "CI_API_V4_URL and CI_PROJECT_ID are not set; outside GitLab CI/CD, set TF_HTTP_ADDRESS"
  fi
  TF_HTTP_ADDRESS="${CI_API_V4_URL}/projects/${CI_PROJECT_ID}/terraform/state/${TF_STATE_NAME:-monitoring}"
fi
export TF_HTTP_ADDRESS
export TF_HTTP_LOCK_ADDRESS="${TF_HTTP_LOCK_ADDRESS:-${TF_HTTP_ADDRESS}/lock}"
export TF_HTTP_UNLOCK_ADDRESS="${TF_HTTP_UNLOCK_ADDRESS:-${TF_HTTP_ADDRESS}/lock}"
export TF_HTTP_LOCK_METHOD="${TF_HTTP_LOCK_METHOD:-POST}"
export TF_HTTP_UNLOCK_METHOD="${TF_HTTP_UNLOCK_METHOD:-DELETE}"
export TF_HTTP_USERNAME="${TF_HTTP_USERNAME:-gitlab-ci-token}"
export TF_HTTP_PASSWORD="${TF_HTTP_PASSWORD:-${CI_JOB_TOKEN:-}}"
export TF_HTTP_RETRY_WAIT_MIN="${TF_HTTP_RETRY_WAIT_MIN:-5}"
if [ -z "${TF_HTTP_PASSWORD}" ]; then
  ci_env_fail "no credentials for the Terraform state: CI_JOB_TOKEN and TF_HTTP_PASSWORD are empty"
fi
echo "Terraform state: ${TF_HTTP_ADDRESS}"

# --- 2. Google Cloud credentials ----------------------------------------------
if [ -n "${GCP_WORKLOAD_IDENTITY_PROVIDER:-}" ]; then
  # Workload identity federation. GitLab issues the job an ID token
  # (id_tokens: GCP_ID_TOKEN in gitlab/.gitlab-ci.yml); the credential
  # configuration below lets the google provider exchange it for short-lived
  # Google credentials and impersonate a service account:
  # GCP_DEPLOY_SERVICE_ACCOUNT where it is available (make it a protected
  # variable, so only protected branches get it), GCP_SERVICE_ACCOUNT
  # otherwise. Without either, the federated identity is used directly.
  if ! printf '%s\n' "${GCP_WORKLOAD_IDENTITY_PROVIDER}" |
    grep -Eq '^projects/[0-9]+/locations/global/workloadIdentityPools/[a-z0-9-]+/providers/[a-z0-9-]+$'; then
    ci_env_fail "GCP_WORKLOAD_IDENTITY_PROVIDER must look like projects/<project number>/locations/global/workloadIdentityPools/<pool id>/providers/<provider id> (got '${GCP_WORKLOAD_IDENTITY_PROVIDER}')"
  fi
  gcp_service_account="${GCP_DEPLOY_SERVICE_ACCOUNT:-${GCP_SERVICE_ACCOUNT:-}}"
  if [ -n "${gcp_service_account}" ] &&
    ! printf '%s\n' "${gcp_service_account}" | grep -Eq '^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+$'; then
    ci_env_fail "GCP_DEPLOY_SERVICE_ACCOUNT / GCP_SERVICE_ACCOUNT must be a service account email address (got '${gcp_service_account}')"
  fi
  if [ -z "${GCP_ID_TOKEN:-}" ]; then
    ci_env_fail "GCP_ID_TOKEN is empty: the job needs 'id_tokens: GCP_ID_TOKEN' (see .google-cloud in gitlab/.gitlab-ci.yml)"
  fi

  gcp_credentials_dir=$(mktemp -d) || ci_env_fail "cannot create a temporary directory"
  printf '%s' "${GCP_ID_TOKEN}" >"${gcp_credentials_dir}/id-token.jwt"
  {
    printf '{\n'
    printf '  "type": "external_account",\n'
    printf '  "audience": "//iam.googleapis.com/%s",\n' "${GCP_WORKLOAD_IDENTITY_PROVIDER}"
    printf '  "subject_token_type": "urn:ietf:params:oauth:token-type:jwt",\n'
    printf '  "token_url": "https://sts.googleapis.com/v1/token",\n'
    if [ -n "${gcp_service_account}" ]; then
      printf '  "service_account_impersonation_url": "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/%s:generateAccessToken",\n' "${gcp_service_account}"
    fi
    printf '  "credential_source": { "file": "%s" }\n' "${gcp_credentials_dir}/id-token.jwt"
    printf '}\n'
  } >"${gcp_credentials_dir}/credentials.json"
  export GOOGLE_APPLICATION_CREDENTIALS="${gcp_credentials_dir}/credentials.json"
  # The google provider would prefer these over GOOGLE_APPLICATION_CREDENTIALS.
  unset GOOGLE_CREDENTIALS GOOGLE_CLOUD_KEYFILE_JSON GCLOUD_KEYFILE_JSON GOOGLE_OAUTH_ACCESS_TOKEN
  echo "Google Cloud credentials: workload identity federation (service account: ${gcp_service_account:-none, direct resource access})"
elif [ -n "${GOOGLE_CREDENTIALS:-}${GOOGLE_APPLICATION_CREDENTIALS:-}${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then
  echo "Google Cloud credentials: GOOGLE_* CI/CD variables"
elif [ "${GCP_USE_RUNNER_CREDENTIALS:-}" = "true" ]; then
  echo "Google Cloud credentials: the runner's application default credentials"
else
  ci_env_fail "no Google Cloud credentials. Set GCP_WORKLOAD_IDENTITY_PROVIDER and GCP_SERVICE_ACCOUNT (workload identity federation), GOOGLE_CREDENTIALS (a service account key, as a File variable) or GCP_USE_RUNNER_CREDENTIALS=true. See gitlab/README.md."
fi
