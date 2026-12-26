# terraform-google-rune

Provision a [Rune](https://github.com/runestack/rune) node on Google
Cloud: a Compute Engine instance, firewall rules, an optional static
external IP, a service account for Persistent Disk + Artifact Registry
access, cloud-init installation, and an optional one-shot admin
bootstrap.

> Open-source Terraform module. Tracks Rune releases under
> `var.rune_version`. Sibling of `terraform-aws-rune`,
> `terraform-digitalocean-rune`, and `terraform-hetzner-rune`.

## Features

- **Single-instance** provisioning with sensible defaults
  (Ubuntu 24.04, `e2-medium`, the `default` network).
- **cloud-init** (via the `user-data` metadata key) writes a templated `runefile.toml`, then runs
  `install-server.sh` from the tag in `var.rune_version`, which
  installs that release.
- **Edge or worker** role via `var.node_role`. Edge nodes bind :80/:443,
  open them in the firewall, and run the ACME orchestrator for
  `tls.mode = auto` services.
- **Persistent Disks without a key.** The module creates a service
  account; `enable_pd_csi_access` grants it `roles/compute.storageAdmin`
  so the [`gce-pd` storage driver](https://docs.runestack.io/guides/persistent-storage/)
  provisions/attaches/snapshots disks via the instance's own credentials.
- **Optional static IP** for an address that survives stop/start.
- **Optional bootstrap** (`var.bootstrap = true`) that waits for the gRPC
  port, runs `rune admin bootstrap`, copies the token locally, and emits
  a ready-to-paste `rune login` command.

## Quick start

```hcl
provider "google" {
  project = "my-gcp-project"
  region  = "europe-west2"
}

module "rune" {
  source  = "runestack/rune/google"
  version = "0.1.0"

  zone           = "europe-west2-a"
  ssh_public_key = file("~/.ssh/id_ed25519.pub")

  node_role  = "edge"
  acme_email = "ops@example.com"

  allocate_static_ip = true
}

output "public_ip" {
  value = module.rune.public_ip
}

output "grpc_endpoint" {
  value = module.rune.grpc_endpoint
}
```

```bash
terraform init
terraform apply
```

The GCP **project and region** come from the `google` provider; the
**zone** is a module variable (the instance and its `gce-pd` disks are
zonal). Then point DNS at `module.rune.public_ip` and SSH in to
bootstrap, or set `bootstrap = true` to do it automatically.

## Examples

| Path | What it shows |
|---|---|
| [`examples/minimal`](./examples/minimal) | Single worker node, no TLS. |
| [`examples/edge-with-tls`](./examples/edge-with-tls) | Edge node with ACME-managed TLS + static IP. |
| [`examples/with-bootstrap`](./examples/with-bootstrap) | Edge + automated bootstrap + gce-pd via the service account. |

## After `terraform apply`

For a new instance, set `ssh_user` to another name than `rune`, and use that name in the
commands below. runed's service user is called `rune` too, and the installer creates it
without a login shell if it doesn't exist yet. On an existing instance, keep the name you
log in with.

If you set `bootstrap = true`, you're done — paste the
`rune_login_command` output. Otherwise (the module creates `var.ssh_user`,
default `rune`, and runs privileged commands via `sudo`):

```bash
ssh rune@$(terraform output -raw public_ip) \
  'sudo rune admin bootstrap --out-file /tmp/rune-admin.token; sudo chmod 644 /tmp/rune-admin.token'

scp rune@$(terraform output -raw public_ip):/tmp/rune-admin.token ./rune-admin.token

rune login dev \
  --server $(terraform output -raw grpc_endpoint) \
  --token-file ./rune-admin.token
```

## Dashboard

Without TLS, which this module has no option for yet, runed serves the dashboard and
the HTTP API on the instance's own `127.0.0.1` only. To open them from your
machine, start an SSH tunnel:

```bash
ssh -N -L 7861:127.0.0.1:7861 rune@$(terraform output -raw public_ip)
```

Then go to the `http_endpoint` output, `http://127.0.0.1:7861`. With another
`http_port`, use that instead of 7861.

## Networking

By default the module places the instance in the project's **`default`**
network and creates network-tag-scoped firewall rules opening SSH, the
gRPC/HTTP API ports, and (for edge nodes) :80/:443. Override with
`var.network` / `var.subnetwork`, and tighten access with the
`*_allowed_cidrs` variables.

The ephemeral external IP changes on stop/start. Set
`allocate_static_ip = true` for any node you point DNS at or bootstrap
against.

## Persistent Disks / service account

`create_service_account = true` (default) creates a service account and
attaches it with the `cloud-platform` scope. Grant it disk permissions
with `enable_pd_csi_access = true` (`roles/compute.storageAdmin`) so the
`gce-pd` driver can manage Persistent Disks credential-free:

```hcl
enable_pd_csi_access            = true   # gce-pd storage driver
enable_artifact_registry_access = true   # private image pulls (default)
```

`enable_artifact_registry_access` does two things: it grants the
created service account `roles/artifactregistry.reader`, and it renders
a `[[docker.registries]]` entry (`registry = "*.pkg.dev"`, auth type
`gcp`) into `runefile.toml` so runed mints pull credentials from the
instance metadata service account at pull time. Both halves are needed
— the IAM role alone does nothing for pulls
([runestack/rune#144](https://github.com/runestack/rune/issues/144)).
The auto entry is skipped if you supply your own `pkg.dev` entry in
`var.docker_registries`. Requires a rune version that ships the `gcp`
registry-auth provider; on older versions the entry is ignored with a
warning and pulls stay anonymous.

Add extra roles with `var.additional_service_account_roles`, or skip
module-managed IAM entirely by passing `var.service_account_email`.

## Cloud-init is at-most-once

cloud-init runs **only on first boot**. Changing `var.rune_version` or
any value rendered into `runefile.toml` after the instance exists will
NOT take effect on the running instance. To prevent accidental data loss,
the instance has
`lifecycle { ignore_changes = [metadata["user-data"], boot disk] }` in
[`main.tf`](main.tf) — bumping `var.rune_version` (or a new upstream
image) advances the desired state in code without triggering a
destroy/recreate.

So a new version of this module, or a new `rune_version`, changes nothing
on instances that already exist: they keep running the release they were
created with until you upgrade them.

But the firewall rules follow a changed `grpc_port`, `http_port` or `node_role` at once, while
`runed` keeps its runefile. So first make the same change in `/etc/rune/runefile.toml`
on the instance, and run `sudo systemctl restart runed`.

A changed `image`, `boot_disk_size` or `boot_disk_type` only affects new
instances too. To enlarge the disk of an instance that exists, with the size in
GB. The disk has the instance's name:

```bash
gcloud compute disks resize <instance> --zone <zone> --size <size>
```

Ubuntu and Google's other public images use the new space without a restart. On
an image of your own, grow the partition and the filesystem yourself, as
[Google's docs](https://docs.cloud.google.com/compute/docs/disks/resize-persistent-disk)
describe.

### Changes that need a stopped instance

Google changes `machine_type`, `network`, `subnetwork`, `service_account_email`,
`service_account_scopes` and `create_service_account` only while the instance is
stopped. On a running one the plan looks fine, but the apply fails, and by then it may
have moved the firewall rules to the new network, or removed the roles of the old service
account. So stop the instance first:

```bash
gcloud compute instances stop <instance> --zone <zone>
terraform apply
gcloud compute instances start <instance> --zone <zone>
```

Without `allocate_static_ip` it comes back with another address.

### Upgrade paths

| Scenario | Path |
| --- | --- |
| Routine version bump on an existing instance | On the instance, run the new release's `upgrade-server.sh`, e.g. `curl -fsSL https://raw.githubusercontent.com/runestack/rune/refs/tags/v0.0.1-dev.153/scripts/upgrade-server.sh \| sudo bash -s -- --version v0.0.1-dev.153`. It swaps the binaries, restarts `runed`, and rolls back automatically on failure. Then set `var.rune_version` to the same release, so new instances start there too. |
| Force a fresh instance on a new version | `terraform apply -replace=module.rune.google_compute_instance.this` — **wipes** `/var/lib/rune` (KEK, BadgerDB store) and any host-local volumes. |
| Re-render `runefile.toml` only | Out-of-band: edit `/etc/rune/runefile.toml` on the host and `systemctl restart runed`. |

See the [upgrade guide on docs.runestack.io](https://docs.runestack.io/operations/upgrades/).

## If the first boot fails

The log is `/var/log/user-data.log` on the instance. cloud-init doesn't run its
script again, so neither a restart nor another `terraform apply` repairs it. Fix
the cause, then run the script yourself. It writes `/etc/rune/runefile.toml` anew, so
correct a wrong runefile in the script:

```bash
sudo bash /var/lib/cloud/instance/scripts/part-001
```

Or start over with a new instance, as long as there is nothing on this one yet:
`terraform apply -replace=module.rune.google_compute_instance.this`.

## Delete the instance

`terraform destroy` deletes the instance with everything on its disk: `/var/lib/rune`
(KEK, BadgerDB store) and all host-local volumes. Persistent Disks that Rune
created aren't in Terraform's state. They stay, and cost money until you delete
them. The admin token file on your machine stays too, and is of no more use.

Changing `name` or `zone`, or `environment` while `name` is empty, deletes the
same data, because Terraform then replaces the instance. Before you apply, look
for `must be replaced` in the plan.

## Replace the admin token

Bootstrapping works once per instance: `rune admin bootstrap` refuses while an
admin token exists. So `terraform apply -replace` of the bootstrap step fails
on an instance that stays. Create a new token with the current one instead:

```bash
rune admin token create --name admin-2 --subject-id root \
  --out-file ./new-admin.token
```

The instance lists and revokes tokens only for clients on the instance itself. So
open an SSH tunnel:

```bash
ssh -N -L 17863:127.0.0.1:7863 rune@$(terraform output -raw public_ip)
```

With another `grpc_port`, use that instead of 7863. In another terminal, log in through
the tunnel with the new token, and revoke the old one:

```bash
rune login dev-tunnel --server localhost:17863 \
  --token-file ./new-admin.token
rune admin token list --json   # the "id" of the old one, bootstrap-admin-...
rune admin token revoke --id <id>
```

Then log in as before, but with `./new-admin.token`, and remove the tunnel's
context with `rune context delete dev-tunnel`.

## If the bootstrap step keeps failing

When the step was interrupted, or ran on an instance that was already bootstrapped,
every apply repeats it and fails with `cluster already bootstrapped`. Don't
replace the instance for this. Look for the token at `bootstrap_token_path` on
your machine. If it never got there, copy `/tmp/rune-admin.token` from the
instance, and delete it there. Then tell Terraform that the step is done:

```bash
terraform untaint 'module.rune.null_resource.bootstrap[0]'
```

## Compatibility

- Terraform `>= 1.5.0`
- `hashicorp/google` provider `>= 5.0, < 7.0`
- Ubuntu 24.04 LTS (older releases may work; not supported)

## Related modules

| Cloud | Module |
|---|---|
| Google Cloud | This repo |
| AWS | `runestack/rune/aws` |
| DigitalOcean | `runestack/rune/digitalocean` |
| Hetzner Cloud | `runestack/rune/hetzner` *(planned)* |
| Azure | `runestack/rune/azurerm` *(planned)* |

## Contributing

Issues and PRs welcome. Please run `terraform fmt -recursive` and
`terraform validate` (in the root and each `examples/*` directory)
before opening a PR; CI will block otherwise.

## License

MIT — see [LICENSE](./LICENSE).

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.5.0 |
| <a name="requirement_google"></a> [google](#requirement\_google) | >= 5.0, < 7.0 |
| <a name="requirement_local"></a> [local](#requirement\_local) | >= 2.4 |
| <a name="requirement_null"></a> [null](#requirement\_null) | >= 3.2 |
## Providers

| Name | Version |
|------|---------|
| <a name="provider_google"></a> [google](#provider\_google) | >= 5.0, < 7.0 |
| <a name="provider_null"></a> [null](#provider\_null) | >= 3.2 |
## Resources

| Name | Type |
|------|------|
| [google_compute_address.this](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_address) | resource |
| [google_compute_firewall.api](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_firewall) | resource |
| [google_compute_firewall.ingress](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_firewall) | resource |
| [google_compute_firewall.ssh](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_firewall) | resource |
| [google_compute_instance.this](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_instance) | resource |
| [google_project_iam_member.this](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/project_iam_member) | resource |
| [google_service_account.this](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/service_account) | resource |
| [null_resource.bootstrap](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_acme_email"></a> [acme\_email](#input\_acme\_email) | Contact email for Let's Encrypt account registration. Required when node\_role = 'edge' and you intend to use tls.mode = auto/acme on services. | `string` | `""` | no |
| <a name="input_additional_service_account_roles"></a> [additional\_service\_account\_roles](#input\_additional\_service\_account\_roles) | Extra project IAM roles to grant the created service account (e.g. 'roles/logging.logWriter'). Only applies when the module creates the service account. | `list(string)` | `[]` | no |
| <a name="input_allocate_static_ip"></a> [allocate\_static\_ip](#input\_allocate\_static\_ip) | Reserve a static external IP and attach it, so the public address survives stop/start. Recommended for any node you bootstrap against or point DNS at. | `bool` | `false` | no |
| <a name="input_api_allowed_cidrs"></a> [api\_allowed\_cidrs](#input\_api\_allowed\_cidrs) | CIDR ranges allowed to reach the rune gRPC + HTTP API ports. | `list(string)` | <pre>[<br/>  "0.0.0.0/0"<br/>]</pre> | no |
| <a name="input_assign_public_ip"></a> [assign\_public\_ip](#input\_assign\_public\_ip) | Give the instance an external IP. Ignored when allocate\_static\_ip = true (the static IP is used instead). Set false for private-only nodes reached over a VPN/bastion. | `bool` | `true` | no |
| <a name="input_boot_disk_size"></a> [boot\_disk\_size](#input\_boot\_disk\_size) | Boot disk size in GB. | `number` | `40` | no |
| <a name="input_boot_disk_type"></a> [boot\_disk\_type](#input\_boot\_disk\_type) | Boot disk type ('pd-balanced', 'pd-ssd', 'pd-standard'). | `string` | `"pd-balanced"` | no |
| <a name="input_bootstrap"></a> [bootstrap](#input\_bootstrap) | When true, the module SSHes into the instance after cloud-init finishes, runs `rune admin bootstrap`, copies the token to local disk, and outputs a `rune login` command. | `bool` | `false` | no |
| <a name="input_bootstrap_context_name"></a> [bootstrap\_context\_name](#input\_bootstrap\_context\_name) | CLI context name used in the emitted `rune login` command. Defaults to the instance name when unset. | `string` | `""` | no |
| <a name="input_bootstrap_namespace"></a> [bootstrap\_namespace](#input\_bootstrap\_namespace) | Default namespace baked into the emitted `rune login` command. | `string` | `"default"` | no |
| <a name="input_bootstrap_ssh_private_key"></a> [bootstrap\_ssh\_private\_key](#input\_bootstrap\_ssh\_private\_key) | PEM-encoded SSH private key matching ssh\_public\_key. Sensitive. Required when bootstrap = true. | `string` | `""` | no |
| <a name="input_bootstrap_ssh_user"></a> [bootstrap\_ssh\_user](#input\_bootstrap\_ssh\_user) | SSH user for the bootstrap step. Empty defaults to var.ssh\_user. | `string` | `""` | no |
| <a name="input_bootstrap_token_path"></a> [bootstrap\_token\_path](#input\_bootstrap\_token\_path) | Local path where the bootstrap admin token is written. Relative paths resolve against the consuming Terraform working directory. Don't change it once the instance exists: that repeats the bootstrap, which the instance refuses. | `string` | `"rune-admin.token"` | no |
| <a name="input_bootstrap_wait_timeout"></a> [bootstrap\_wait\_timeout](#input\_bootstrap\_wait\_timeout) | How long to wait for the runed gRPC port to come up before bootstrapping. Format: '<n>m' or '<n>s'. | `string` | `"10m"` | no |
| <a name="input_cluster_cidr"></a> [cluster\_cidr](#input\_cluster\_cidr) | Cluster CIDR used by the rune networking layer for service IPs. | `string` | `"10.96.0.0/16"` | no |
| <a name="input_create_firewall"></a> [create\_firewall](#input\_create\_firewall) | Create VPC firewall rules (scoped to the instance's network tag). Disable if you manage firewalls externally. | `bool` | `true` | no |
| <a name="input_create_service_account"></a> [create\_service\_account](#input\_create\_service\_account) | Create a dedicated service account for the node and attach it. Ignored when service\_account\_email is set. | `bool` | `true` | no |
| <a name="input_docker_registries"></a> [docker\_registries](#input\_docker\_registries) | Private Docker registries rendered into [[docker.registries]] in runefile.toml. Three shapes: (1) from\_secret reference to an externally-managed Rune Secret; (2) from\_secret + bootstrap = true + data = { ... }; (3) inline username/password/token (demo use only). For Artifact Registry, prefer the node service account with enable\_artifact\_registry\_access. In username, password, token and data, runed replaces $NAME and ${NAME} with environment variables: put a value that contains a $ into runed\_environment and refer to it by name. These values are in Terraform's state in plain text, and part of the instance's user data, which isn't secret: services on the instance can read it. Use credentials that can only read the registry, or create the Rune Secret yourself and refer to it with from\_secret. | <pre>list(object({<br/>    name      = string<br/>    registry  = string<br/>    auth_type = optional(string, "basic")<br/>    username  = optional(string, "")<br/>    password  = optional(string, "")<br/>    token     = optional(string, "")<br/>    region    = optional(string, "")<br/><br/>    from_secret           = optional(string, "")<br/>    from_secret_namespace = optional(string, "")<br/>    bootstrap             = optional(bool, false)<br/>    manage                = optional(string, "")<br/>    immutable             = optional(bool, false)<br/>    data                  = optional(map(string), {})<br/>  }))</pre> | `[]` | no |
| <a name="input_enable_artifact_registry_access"></a> [enable\_artifact\_registry\_access](#input\_enable\_artifact\_registry\_access) | Grant the created service account roles/artifactregistry.reader (only when the module creates the service account) AND render a [[docker.registries]] entry with auth type 'gcp' for *.pkg.dev into runefile.toml, so runed authenticates private Artifact Registry pulls via the instance metadata service account. Requires rune >= the version shipping the gcp registry-auth provider (runestack/rune#144). | `bool` | `true` | no |
| <a name="input_enable_pd_csi_access"></a> [enable\_pd\_csi\_access](#input\_enable\_pd\_csi\_access) | Grant the created service account roles/compute.storageAdmin so the gce-pd storage driver can create/attach/snapshot Persistent Disks via the instance's credentials. Only applies when the module creates the service account. | `bool` | `false` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | Environment label used in the instance name and labels (e.g. 'dev', 'prod'). | `string` | `"dev"` | no |
| <a name="input_extra_inbound_tcp_ports"></a> [extra\_inbound\_tcp\_ports](#input\_extra\_inbound\_tcp\_ports) | Additional TCP ports to open inbound (gated by api\_allowed\_cidrs). Useful while you stand up apps before they sit behind the edge ingress. | `list(number)` | `[]` | no |
| <a name="input_grpc_port"></a> [grpc\_port](#input\_grpc\_port) | Port for the rune gRPC API. | `number` | `7863` | no |
| <a name="input_http_port"></a> [http\_port](#input\_http\_port) | Port for the rune HTTP API. | `number` | `7861` | no |
| <a name="input_image"></a> [image](#input\_image) | Boot image. Accepts an image family ('ubuntu-os-cloud/ubuntu-2404-lts-amd64') or a full image self-link. Tested on Ubuntu 24.04 LTS. | `string` | `"ubuntu-os-cloud/ubuntu-2404-lts-amd64"` | no |
| <a name="input_ingress_allowed_cidrs"></a> [ingress\_allowed\_cidrs](#input\_ingress\_allowed\_cidrs) | CIDR ranges allowed to reach :80 and :443 when node\_role = 'edge'. Public by default since edge nodes terminate user traffic. | `list(string)` | <pre>[<br/>  "0.0.0.0/0"<br/>]</pre> | no |
| <a name="input_labels"></a> [labels](#input\_labels) | Extra labels applied to the instance. The module always adds 'rune = true' and 'rune-environment = <environment>'. | `map(string)` | `{}` | no |
| <a name="input_log_format"></a> [log\_format](#input\_log\_format) | Log format (text or json). | `string` | `"text"` | no |
| <a name="input_log_level"></a> [log\_level](#input\_log\_level) | Log level (debug, info, warn, error). | `string` | `"info"` | no |
| <a name="input_machine_type"></a> [machine\_type](#input\_machine\_type) | GCE machine type. Edge nodes terminating ACME-signed traffic should be at least 2 vCPU / 4 GB (e2-medium gives 2 vCPU / 4 GB shared-core; use e2-standard-2 for dedicated). | `string` | `"e2-medium"` | no |
| <a name="input_metrics_addr"></a> [metrics\_addr](#input\_metrics\_addr) | Address for the Prometheus metrics endpoint. Default binds to loopback only; expose by setting to ':9100' AND opening the port via extra\_inbound\_tcp\_ports. | `string` | `"127.0.0.1:9100"` | no |
| <a name="input_name"></a> [name](#input\_name) | Instance name. When empty, defaults to 'rune-<environment>'. Also used as the prefix for the firewall, network tag, service account, and the default bootstrap CLI context name. GCE instance names must be 1–63 chars, lowercase, and DNS-1123. | `string` | `""` | no |
| <a name="input_network"></a> [network](#input\_network) | VPC network name or self-link to attach to. Defaults to the project's auto 'default' network. | `string` | `"default"` | no |
| <a name="input_node_role"></a> [node\_role](#input\_node\_role) | Rune node role. 'edge' nodes bind :80/:443 and run the ACME orchestrator; 'worker' nodes only run services. | `string` | `"edge"` | no |
| <a name="input_rune_version"></a> [rune\_version](#input\_rune\_version) | Rune release to install on first boot, as a full tag, v0.0.1-dev.153 or newer. The installer comes from the same tag. The instance ignores user data changes after creation (see lifecycle block in main.tf), so changing this affects new instances only; to upgrade an existing instance, run that release's scripts/upgrade-server.sh on it. | `string` | `"v0.0.1-dev.153"` | no |
| <a name="input_runed_environment"></a> [runed\_environment](#input\_runed\_environment) | Environment variables exported to the runed process via /etc/rune/runed.env (referenced by the systemd unit's EnvironmentFile). Use for secrets consumed by runefile bootstrap blocks. Pass via TF\_VAR\_runed\_environment or a sensitive tfvars file; values are written to the instance's filesystem with mode 0600. They are also in Terraform's state in plain text, and part of the instance's user data, which isn't secret: services on the instance can read it. Use credentials with as few rights as possible. | `map(string)` | `{}` | no |
| <a name="input_service_account_email"></a> [service\_account\_email](#input\_service\_account\_email) | Email of an existing service account to attach. When set, the module does NOT create one (create\_service\_account is ignored). | `string` | `""` | no |
| <a name="input_service_account_scopes"></a> [service\_account\_scopes](#input\_service\_account\_scopes) | OAuth scopes for the attached service account. The default 'cloud-platform' lets IAM roles fully govern access (recommended). Narrow only if you understand GCE's scope/role interaction. | `list(string)` | <pre>[<br/>  "cloud-platform"<br/>]</pre> | no |
| <a name="input_ssh_allowed_cidrs"></a> [ssh\_allowed\_cidrs](#input\_ssh\_allowed\_cidrs) | CIDR ranges allowed to reach SSH (port 22). Tighten in production. | `list(string)` | <pre>[<br/>  "0.0.0.0/0"<br/>]</pre> | no |
| <a name="input_ssh_public_key"></a> [ssh\_public\_key](#input\_ssh\_public\_key) | SSH public key contents (e.g. file("~/.ssh/id\_ed25519.pub")) installed for ssh\_user via instance metadata. Required so cloud-init / bootstrap can reach the host. | `string` | n/a | yes |
| <a name="input_ssh_user"></a> [ssh\_user](#input\_ssh\_user) | Login user created via SSH-key metadata, and the SSH user for the bootstrap step. | `string` | `"rune"` | no |
| <a name="input_subnetwork"></a> [subnetwork](#input\_subnetwork) | Subnetwork name or self-link. Empty lets GCE pick the subnet for the region in the chosen network (works for auto-mode networks like 'default'). | `string` | `""` | no |
| <a name="input_zone"></a> [zone](#input\_zone) | GCE zone for the instance (e.g. 'europe-west2-a'). The instance and any gce-pd Persistent Disks are pinned to this zone. | `string` | `"europe-west2-a"` | no |
## Outputs

| Name | Description |
|------|-------------|
| <a name="output_bootstrap_token_path"></a> [bootstrap\_token\_path](#output\_bootstrap\_token\_path) | Local path where the admin bootstrap token was written. Empty when bootstrap = false. |
| <a name="output_grpc_endpoint"></a> [grpc\_endpoint](#output\_grpc\_endpoint) | Address to point the rune CLI `--server` flag at. |
| <a name="output_http_endpoint"></a> [http\_endpoint](#output\_http\_endpoint) | URL of the dashboard and the HTTP API. runed serves them on the instance's own 127.0.0.1 only: open an SSH tunnel first (see Dashboard in the README). |
| <a name="output_instance_id"></a> [instance\_id](#output\_instance\_id) | GCE instance ID. |
| <a name="output_instance_name"></a> [instance\_name](#output\_instance\_name) | Instance name (var.name when set, otherwise 'rune-<environment>'). |
| <a name="output_network_tag"></a> [network\_tag](#output\_network\_tag) | Network tag applied to the instance and targeted by the firewall rules. |
| <a name="output_private_ip"></a> [private\_ip](#output\_private\_ip) | Internal IPv4 address of the instance. |
| <a name="output_public_ip"></a> [public\_ip](#output\_public\_ip) | External IPv4 address (the static IP when allocate\_static\_ip = true, otherwise the ephemeral external IP; empty for private-only instances). |
| <a name="output_rune_login_command"></a> [rune\_login\_command](#output\_rune\_login\_command) | Ready-to-paste `rune login` command. Empty when bootstrap = false. |
| <a name="output_self_link"></a> [self\_link](#output\_self\_link) | Instance self-link. |
| <a name="output_service_account_email"></a> [service\_account\_email](#output\_service\_account\_email) | Service account attached to the instance (created or pre-existing; empty when none). |
| <a name="output_static_ip"></a> [static\_ip](#output\_static\_ip) | Reserved static external IP (empty when allocate\_static\_ip = false). |
| <a name="output_zone"></a> [zone](#output\_zone) | Zone the instance (and its gce-pd disks) live in. |
<!-- END_TF_DOCS -->
