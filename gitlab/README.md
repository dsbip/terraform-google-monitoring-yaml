# Running the module from GitLab CI/CD

This folder deploys the monitoring resources from a GitLab pipeline. Every
merge request checks the YAML file and shows what would change. A manual job on
the default branch applies the change.

- [Can the existing structure be used?](#can-the-existing-structure-be-used)
- [What is in this folder](#what-is-in-this-folder)
- [How the pipeline works](#how-the-pipeline-works)
- [Setup](#setup)
- [CI/CD variables](#cicd-variables)
- [GitLab roles](#gitlab-roles)
- [Security](#security)
- [Working locally](#working-locally)
- [Variations](#variations)
- [Troubleshooting](#troubleshooting)

## Can the existing structure be used?

Partly. The module is used unchanged, as are the YAML format, `structure.yaml`,
the examples and the tests. Terraform runs the same way in GitLab as anywhere
else. GitLab needs four more things, all provided by this folder:

| Missing piece | Why | Provided by |
|---|---|---|
| A pipeline definition | GitLab does not read `.github/workflows/`. | [`.gitlab-ci.yml`](.gitlab-ci.yml) |
| A configuration to deploy | The examples use placeholder project IDs and are meant to be read, not deployed. | [`deployment/`](deployment) |
| Shared state with locking | Each CI job starts on a clean machine, so local state would be lost. | GitLab-managed Terraform state, set up by [`scripts/ci-env.sh`](scripts/ci-env.sh) |
| Google Cloud credentials | A job has no Google identity of its own. | Workload identity federation (no key to store), a service account key, or the runner's identity |

The module and the examples are untouched, so the GitHub setup keeps working
next to this one.

## What is in this folder

| Path | Purpose |
|---|---|
| [`.gitlab-ci.yml`](.gitlab-ci.yml) | The pipeline. |
| [`deployment/monitoring.yaml`](deployment/monitoring.yaml) | **The resources to deploy. Edit this file.** It is a commented starter with placeholder project IDs. |
| [`deployment/dashboards/`](deployment/dashboards) | Dashboard JSON files referenced from `monitoring.yaml`. |
| [`deployment/main.tf`](deployment/main.tf), [`variables.tf`](deployment/variables.tf), [`outputs.tf`](deployment/outputs.tf), [`versions.tf`](deployment/versions.tf) | Root configuration: calls the module at the repository root (`source = "../.."`) and stores its state in GitLab. |
| [`deployment/.terraform.lock.hcl`](deployment/.terraform.lock.hcl) | Pins the google provider version (8.12.0) and its checksums for Linux, macOS and Windows. |
| [`deployment/tests/monitoring_yaml.tftest.hcl`](deployment/tests/monitoring_yaml.tftest.hcl) | Checks `monitoring.yaml` with a mocked provider, so it needs no credentials. |
| [`scripts/ci-env.sh`](scripts/ci-env.sh) | Sets the state backend and the Google Cloud credentials for the plan and apply jobs. |
| [`scripts/plan-report.sh`](scripts/plan-report.sh) | Counts the resources a plan creates, updates and deletes, for the merge request widget. |

## How the pipeline works

| Stage | Job | Runs | Uses Google Cloud |
|---|---|---|---|
| validate | `fmt` | every pipeline | no |
| validate | `module-tests` | every pipeline | no |
| validate | `check-config` | every pipeline | no |
| plan | `plan` | merge requests (if credentials are available to them, see [Security](#security)) and the default branch | read only |
| apply | `apply` | default branch, started by hand | yes |

- **`fmt`** runs `terraform fmt -check` on the whole repository.
- **`module-tests`** runs the module's own test suite (36 tests, mocked provider).
- **`check-config`** validates `gitlab/deployment` and its `monitoring.yaml` with a
  mocked provider. A mistake in the YAML fails this job with the module's
  messages, each with the path of the bad value:

  ```text
  - monitoring.app.alert_policies.error-logs.channels: 'oncall' is neither a [CHANNEL_ID] of monitoring.app.notification_channels, ...
  ```

- **`plan`** runs `terraform plan` against Google Cloud. The full plan is in the job
  log, and the merge request widget shows how many resources it adds, changes
  and deletes. The plan is also saved as an artifact for the apply job.
- **`apply`** applies exactly the saved plan. The pipeline waits until someone
  starts it. If the state changed after the plan was made, Terraform refuses
  ("Saved plan is stale") and you run the pipeline again.

The usual flow:

1. Change `gitlab/deployment/monitoring.yaml` on a branch and open a merge request.
2. Review the merge request, including the plan job's log.
3. Merge. The default-branch pipeline plans the merged result.
4. Check that plan and start `apply`.

A merge request gets merge request pipelines. Other branches get branch
pipelines, so nothing runs twice. A [scheduled pipeline](https://docs.gitlab.com/ci/pipelines/schedules/)
on the default branch only plans, which makes it a drift check: changes made by
hand in the Google Cloud console show up in its plan.

## Setup

### 1. Put the repository in GitLab

Create an empty GitLab project and push this repository to it:

```sh
git remote add gitlab https://gitlab.example.com/<group>/<project>.git
git push gitlab main
```

You can also import it (**New project > Import project > Repository by URL**);
because the GitHub repository is private, the import needs a GitHub token.

### 2. Point GitLab at the pipeline file

**Settings > CI/CD > General pipelines > CI/CD configuration file**:
`gitlab/.gitlab-ci.yml`.

Alternatively, keep the default and add a root `.gitlab-ci.yml` that includes it:

```yaml
include:
  - local: gitlab/.gitlab-ci.yml
```

### 3. Turn on the Terraform state

**Settings > General > Visibility, project features, permissions**: turn on
**Infrastructure**. On GitLab Self-Managed, an administrator must also have
set up Terraform state storage. The state, named `monitoring`, is created by
the first apply and listed under **Operate > Terraform states**.

### 4. Give the pipeline access to Google Cloud

Pick one option.

#### Option A: workload identity federation (recommended)

GitLab gives each job a short-lived ID token, and Google Cloud exchanges it
for credentials. No key is stored anywhere. The commands below create:

- a workload identity pool and provider that accept tokens from this GitLab
  project only;
- a **deployer** service account, usable from protected branches only;
- a read-only **planner** service account for plans in merge requests
  (optional, see [Security](#security)).

```sh
ADMIN_PROJECT=my-admin-project      # project that holds the pool and the service accounts
GITLAB_URL=https://gitlab.com       # your GitLab instance, without a trailing slash
GITLAB_PROJECT_ID=12345678          # Settings > General > Project ID

PROJECT_NUMBER=$(gcloud projects describe "$ADMIN_PROJECT" --format='value(projectNumber)')
POOL=projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/gitlab

gcloud services enable iam.googleapis.com cloudresourcemanager.googleapis.com \
  iamcredentials.googleapis.com sts.googleapis.com --project="$ADMIN_PROJECT"

gcloud iam workload-identity-pools create gitlab \
  --project="$ADMIN_PROJECT" --location=global --display-name="GitLab"

gcloud iam workload-identity-pools providers create-oidc gitlab-monitoring \
  --project="$ADMIN_PROJECT" --location=global --workload-identity-pool=gitlab \
  --issuer-uri="$GITLAB_URL" \
  --attribute-mapping="google.subject=assertion.sub,attribute.project_id=assertion.project_id,attribute.ref_protected=assertion.ref_protected" \
  --attribute-condition="assertion.project_id=='$GITLAB_PROJECT_ID'"

# Deployer: only jobs on protected branches (and tags) of the project may use it.
gcloud iam service-accounts create gitlab-monitoring-deployer --project="$ADMIN_PROJECT"
gcloud iam service-accounts add-iam-policy-binding \
  "gitlab-monitoring-deployer@$ADMIN_PROJECT.iam.gserviceaccount.com" \
  --project="$ADMIN_PROJECT" --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/$POOL/attribute.ref_protected/true"

# Planner (optional): read-only, usable from every branch of the project.
gcloud iam service-accounts create gitlab-monitoring-planner --project="$ADMIN_PROJECT"
gcloud iam service-accounts add-iam-policy-binding \
  "gitlab-monitoring-planner@$ADMIN_PROJECT.iam.gserviceaccount.com" \
  --project="$ADMIN_PROJECT" --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/$POOL/attribute.project_id/$GITLAB_PROJECT_ID"

echo "GCP_WORKLOAD_IDENTITY_PROVIDER = $POOL/providers/gitlab-monitoring"
```

Then set the [CI/CD variables](#cicd-variables): `GCP_WORKLOAD_IDENTITY_PROVIDER`,
plus `GCP_DEPLOY_SERVICE_ACCOUNT` (the deployer, protected) and
`GCP_SERVICE_ACCOUNT` (the planner). With only one service account, set it as
`GCP_SERVICE_ACCOUNT`.

Notes:

- The pipeline requests its ID token with the provider's default audience
  (`https://iam.googleapis.com/<provider name>`, the `aud` in `.google-cloud` in
  `.gitlab-ci.yml`). The commands above do not set `--allowed-audiences`. If your
  provider has its own allowed audiences, change `aud` in `.gitlab-ci.yml` to one
  of them.
- The attribute condition is required on GitLab.com, where every GitLab
  project shares the same issuer. Google's guide uses the group instead
  (`assertion.namespace_id=='<group id>'`); either works.
- Google must be able to fetch the OIDC keys of your GitLab instance
  (`$GITLAB_URL/oauth/discovery/keys`). If your instance is not reachable from
  the internet, upload the keys with `--jwk-json-path` when you create the
  provider, and update them when GitLab rotates its signing key. Otherwise,
  use option B.

#### Option B: a service account key

Some organizations block key creation (`iam.disableServiceAccountKeyCreation`).
If yours allows it, create a key for the deployer:

```sh
gcloud iam service-accounts keys create key.json \
  --iam-account="gitlab-monitoring-deployer@$ADMIN_PROJECT.iam.gserviceaccount.com"
```

Store its content in a **File** variable named `GOOGLE_CREDENTIALS`, protected,
and delete `key.json`. Rotate the key regularly.

#### Option C: the runner's own identity

If your runners run on Google Cloud with an attached service account (for
example GKE with Workload Identity Federation for GKE), set
`GCP_USE_RUNNER_CREDENTIALS` to `true`.

#### Roles

| Role | On | For | Grant to |
|---|---|---|---|
| `roles/monitoring.editor` | each ops project | dashboards, notification channels, alert policies, services, SLOs | deployer |
| `roles/monitoring.metricsScopesAdmin` (or `roles/monitoring.admin`) | each ops project **and** each proc project linked to it | metrics-scope links | deployer |
| `roles/logging.configWriter` | each project that hosts a logs-based metric (the proc project by default) | logs-based metrics | deployer |
| `roles/monitoring.viewer` | each ops project | reading the monitoring resources and metrics scopes | planner |
| `roles/logging.viewer` | each project that hosts a logs-based metric | reading logs-based metrics | planner |

An SLO for a service in another project is created in that project, so the
deployer needs `roles/monitoring.editor` (and the planner
`roles/monitoring.viewer`) there too. For example:

```sh
DEPLOYER=serviceAccount:gitlab-monitoring-deployer@$ADMIN_PROJECT.iam.gserviceaccount.com
gcloud projects add-iam-policy-binding my-ops-project --member="$DEPLOYER" --role=roles/monitoring.editor
gcloud projects add-iam-policy-binding my-ops-project --member="$DEPLOYER" --role=roles/monitoring.metricsScopesAdmin
gcloud projects add-iam-policy-binding my-proc-project --member="$DEPLOYER" --role=roles/monitoring.metricsScopesAdmin
gcloud projects add-iam-policy-binding my-proc-project --member="$DEPLOYER" --role=roles/logging.configWriter
```

The Cloud Monitoring and Cloud Logging APIs must be enabled in these projects
(`monitoring.googleapis.com`, `logging.googleapis.com`).

### 5. Set the CI/CD variables

See [CI/CD variables](#cicd-variables).

### 6. Describe your resources

Replace the placeholders in [`deployment/monitoring.yaml`](deployment/monitoring.yaml)
with your projects and resources. Every field is described in
[`structure.yaml`](../structure.yaml) and the [module README](../README.md#the-yaml-file).
To check the file without any credentials:

```sh
cd gitlab/deployment
terraform init -backend=false
terraform test
```

### 7. Run it

Open a merge request with your `monitoring.yaml`. Once the merge request is
merged, start the `apply` job of the default-branch pipeline.

## CI/CD variables

Set them under **Settings > CI/CD > Variables**.

| Key | Type | Protect | Value |
|---|---|---|---|
| `GCP_WORKLOAD_IDENTITY_PROVIDER` | Variable | see [Security](#security) | Option A: `projects/<project number>/locations/global/workloadIdentityPools/<pool>/providers/<provider>` (printed by the commands above) |
| `GCP_SERVICE_ACCOUNT` | Variable | see [Security](#security) | Option A: service account the jobs impersonate (the planner, or your only service account) |
| `GCP_DEPLOY_SERVICE_ACCOUNT` | Variable | **yes** | Option A, optional: the deployer. Wherever it is available (protected branches), it is used instead of `GCP_SERVICE_ACCOUNT`. |
| `GOOGLE_CREDENTIALS` | **File** | yes | Option B: the service account key (JSON). |
| `GCP_USE_RUNNER_CREDENTIALS` | Variable | no | Option C: `true`. |
| `TF_VAR_webhook_auth_tokens` | Variable | see [Security](#security) | Only if `monitoring.yaml` has `webhook_auth_token` channels: a JSON object keyed `"<KEY_ID>/<CHANNEL_ID>"`, without spaces, e.g. `{"app/alerts-webhook":"<token>"}`. Set **Visibility** to **Masked** and clear **Expand variable reference** (a masked value with JSON characters needs that). |

If several credential options are set, `ci-env.sh` uses the first of:
workload identity federation, then `GOOGLE_CREDENTIALS`,
`GOOGLE_APPLICATION_CREDENTIALS` or `GOOGLE_OAUTH_ACCESS_TOKEN`, then the
runner's credentials.

Settings at the top of [`.gitlab-ci.yml`](.gitlab-ci.yml), which can be
overridden with variables of the same name:

| Variable | Default | Meaning |
|---|---|---|
| `TF_IMAGE` | `hashicorp/terraform:1.17.3` | Image of every job. |
| `TF_ROOT` | `gitlab/deployment` | Root configuration to plan and apply. |
| `TF_STATE_NAME` | `monitoring` | Name of the GitLab-managed state (letters, digits, `.`, `_`, `-`). Also the name of the environment the apply job deploys to. |

## GitLab roles

The jobs reach the state with `CI_JOB_TOKEN`, which has the role of the user
who started the job.

| Action | Role |
|---|---|
| Run pipelines and plan (plans read the state without locking it) | Developer |
| Download the saved plan (`artifacts:access: developer`) | Developer |
| **Start `apply`** (locks and writes the state) | **Maintainer** |
| Unlock or remove a state under **Operate > Terraform states**, edit CI/CD variables | Maintainer |

## Security

**Who gets which credentials.** Merge request pipelines run whatever code the
branch contains, including a modified `.gitlab-ci.yml`. They must therefore
never get write access to Google Cloud. With option A as set up above, that is
enforced in two places:

- `GCP_DEPLOY_SERVICE_ACCOUNT` is a protected variable, so only pipelines on
  protected branches see it;
- Google Cloud only lets jobs on protected branches impersonate the deployer
  (the `attribute.ref_protected/true` binding), whatever a job asks for.

**Plans in merge requests** run only if credentials are available to merge
request pipelines. Choose one of these setups:

| Merge requests get | Set up |
|---|---|
| A plan made with the read-only planner (recommended) | `GCP_WORKLOAD_IDENTITY_PROVIDER` and `GCP_SERVICE_ACCOUNT` (the planner) not protected, `GCP_DEPLOY_SERVICE_ACCOUNT` protected. |
| No plan, only the validate jobs | Protect every credential variable. |

If `monitoring.yaml` has `webhook_auth_token` channels, plans also need
`TF_VAR_webhook_auth_tokens`. If that variable is protected, merge request
plans fail with "'auth_token' is required". So either leave it unprotected
(masked), or protect it and skip plans in merge requests. `check-config`
works either way: it uses placeholder tokens.

**Saved plans contain secrets.** A plan file includes the values of sensitive
variables, here the webhook tokens. The plan artifact is therefore limited to
members with the Developer role or higher (`artifacts:access: developer`, GitLab
16.11 or later) and expires after a week. Keep the project private and do not
make pipelines public. The JSON form of the plan, which also contains the
values, is never stored; the merge request report holds three numbers.

**Optional on GitLab Premium:** make the `monitoring` environment a
[protected environment](https://docs.gitlab.com/ci/environments/protected_environments/)
to choose who may start `apply`, or to require an approval first.

## Working locally

Checking `monitoring.yaml` needs nothing but Terraform (see
[step 6](#6-describe-your-resources)).

To plan against the real state, use your own Google credentials and a GitLab
personal access token with the `api` scope (or copy the init command from
**Operate > Terraform states > Actions > Copy Terraform init command**):

```sh
cd gitlab/deployment
export TF_HTTP_ADDRESS="https://gitlab.example.com/api/v4/projects/<project id>/terraform/state/monitoring"
export TF_HTTP_LOCK_ADDRESS="$TF_HTTP_ADDRESS/lock" TF_HTTP_UNLOCK_ADDRESS="$TF_HTTP_ADDRESS/lock"
export TF_HTTP_LOCK_METHOD=POST TF_HTTP_UNLOCK_METHOD=DELETE
export TF_HTTP_USERNAME="<your GitLab username>" TF_HTTP_PASSWORD="<personal access token>"
gcloud auth application-default login
terraform init
terraform plan -lock=false
```

Leave applying to the pipeline, so every change is reviewed and recorded.

## Variations

### Keep the state in Cloud Storage

Replace `backend "http" {}` in [`deployment/versions.tf`](deployment/versions.tf)
with:

```hcl
backend "gcs" {
  bucket = "my-terraform-state-bucket"
  prefix = "monitoring"
}
```

Give the deployer `roles/storage.objectUser` and the planner
`roles/storage.objectViewer` on the bucket. The `TF_HTTP_*` variables that
`ci-env.sh` sets are then simply unused.

### The deployment in a repository of its own

1. Copy this folder to a new GitLab project and move `.gitlab-ci.yml` to its root.
2. Set `TF_ROOT: deployment` and change `gitlab/deployment/.terraform.lock.hcl` under
   `cache:key:files` to `deployment/.terraform.lock.hcl`.
3. Remove the `module-tests` job; the module and its tests live elsewhere.
4. Point the module at a tagged release, e.g.
   `source = "git::https://gitlab.example.com/<group>/<module-project>.git?ref=v1.0.0"`.
5. If the module project is private, add the deployment project under the module
   project's **Settings > CI/CD > Job token permissions**. Then let Git use the
   job token: add this line to the `before_script` of `.terraform`, after
   `terraform version`:

   ```yaml
   - git config --global url."https://gitlab-ci-token:${CI_JOB_TOKEN}@gitlab.example.com/".insteadOf "https://gitlab.example.com/"
   ```

### Several environments

For a separate YAML file and state per environment, copy `deployment/` (for
example to `deployment-prod/`) and add jobs that reuse the existing ones:

```yaml
check-config:prod:
  extends: check-config
  variables:
    TF_ROOT: gitlab/deployment-prod

plan:prod:
  extends: plan
  variables:
    TF_ROOT: gitlab/deployment-prod
    TF_STATE_NAME: monitoring-prod

apply:prod:
  extends: apply
  needs: ["plan:prod"]
  variables:
    TF_ROOT: gitlab/deployment-prod
    TF_STATE_NAME: monitoring-prod
```

Each environment then has its own state, resource group (one apply at a time)
and GitLab environment.

### Restricted networks

- **Image:** set `TF_IMAGE` to a mirror, or to the dependency proxy:
  `${CI_DEPENDENCY_PROXY_GROUP_IMAGE_PREFIX}/hashicorp/terraform:1.17.3`.
- **Proxy:** set `HTTPS_PROXY` and `NO_PROXY` as CI/CD variables. Put your GitLab
  host in `NO_PROXY` if the state API must not go through the proxy.
- **Providers:** if `registry.terraform.io` is not reachable, serve the providers
  from a [network mirror](https://developer.hashicorp.com/terraform/cli/config/config-file#provider-installation)
  (`terraform providers mirror` builds one). Point Terraform at it with a File
  variable named `TF_CLI_CONFIG_FILE`. The lock file stays valid, because the
  mirror serves the same packages.

### Upgrading Terraform or the google provider

- Terraform: change the tag in `TF_IMAGE`.
- Provider: update the lock file, for every platform people use, and commit it:

  ```sh
  cd gitlab/deployment
  terraform init -backend=false -upgrade
  terraform providers lock -platform=linux_amd64 -platform=linux_arm64 \
    -platform=darwin_amd64 -platform=darwin_arm64 -platform=windows_amd64
  ```

  The module accepts google provider versions `>= 6.0, < 9.0`.

## Troubleshooting

| Message | Cause and fix |
|---|---|
| `ci-env.sh: no Google Cloud credentials` | No credential variable is available to the job. Protected variables are only available on protected branches. |
| `HTTP remote state endpoint requires auth` or `invalid auth` | The Infrastructure feature is off ([step 3](#3-turn-on-the-terraform-state)), or the user who started the job lacks the role. Apply needs the Maintainer role. |
| `Error acquiring the state lock` with lock info | Another apply is running, or a cancelled job left the lock behind. Wait for it, or unlock the state under **Operate > Terraform states**. |
| `Saved plan is stale` | Another apply changed the state after this plan was made. Run a new pipeline on the default branch. |
| `'auth_token' is required for channels of type 'webhook_auth_token'` | `TF_VAR_webhook_auth_tokens` is missing for this job, often because it is protected and the job runs in a merge request. See [Security](#security). |
| `invalid_target` ("the pool or provider is disabled or deleted or ... doesn't exist") | `GCP_WORKLOAD_IDENTITY_PROVIDER` is wrong: check the project number (not the project ID), the pool ID and the provider ID. |
| `The given credential is rejected by the attribute condition` | The token comes from another GitLab project than the one in the provider's attribute condition. |
| `invalid_grant` mentioning the audience | The `aud` in `.gitlab-ci.yml` is not an allowed audience of the provider. See the notes under [option A](#option-a-workload-identity-federation-recommended). |
| `Permission 'iam.serviceAccounts.getAccessToken' denied` | The job may not impersonate the service account. For example, the deployer is used from an unprotected branch, or the `roles/iam.workloadIdentityUser` binding is missing. |
| `Error 403: Permission 'monitoring.…' denied` | The service account lacks one of the [roles](#roles) on that project. |
| No Terraform report in the merge request | The plan job did not run (no credentials for merge requests), you have less than the Developer role, or GitLab is older than 16.11. |
| `Failed to install provider` or timeouts during `terraform init` | The runner cannot reach `registry.terraform.io`. See [Restricted networks](#restricted-networks). |

The GitHub Actions workflow of this repository checks this folder on every
change. It validates `.gitlab-ci.yml` against GitLab's schema, runs
ShellCheck on the scripts, runs the `monitoring.yaml` check, and tests the
report script against Terraform's own plan summary.
