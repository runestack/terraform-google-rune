# Changelog

All notable changes to this module are documented here. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versioning follows [SemVer](https://semver.org/).

This module is pre-1.0 and tracks Rune's own pre-1.0 development.
Breaking changes can land on any minor bump (`0.x.0`) until
`v1.0.0`. Patch bumps (`0.x.y`) stay backwards-compatible.

## [Unreleased]

## [0.1.0] - 2026-12-23

A minor version, because it breaks configurations that pin an older
`rune_version`. So a constraint such as `~> 0.0.2` doesn't pick it up,
nor this security fix: use `~> 0.1.0`.

### Security
- New instances get v0.0.1-dev.153 by default, instead of v0.0.1-dev.46.
  Releases before v0.0.1-dev.153 let a service's secret or configmap mount
  write files outside its directory (GHSA-gx7f-hvxj-966q), so `rune_version`
  now has to be v0.0.1-dev.153 or newer.
- The installer comes from the tag in `rune_version`, not from rune's
  `master` branch, which holds an installer from November 2025. So
  `rune_version` has to be a full release tag such as `v0.0.1-dev.153`.

### Changed
- runed now runs as the `rune` user, from the unit the installer writes,
  as on any other Rune server. The runefile stays at
  `/etc/rune/runefile.toml`, and `runed_environment` is still read from
  `/etc/rune/runed.env`, now through a drop-in.
- The bootstrap step connects to `grpc_port`, also when it isn't 7863.
- runed gets the `disk` group through that drop-in, so that it can format
  and mount block volumes as the `rune` user.

**Breaking:** a configuration that sets `rune_version` to an older
release, or to a branch, no longer plans, also when its instance exists
already. Set it to v0.0.1-dev.153 or newer. That doesn't touch an
existing instance: it ignores user data changes, so with the default
`rune_version` a plan after updating the module shows nothing new for
it. To upgrade one, run the release's `upgrade-server.sh` on it, as
the README's upgrade table describes.

### Fixed
- Quotes, backslashes and line breaks in `docker_registries`, for example in a
  password, no longer give a runefile that runed can't read.
  Remove escapes you added for this, and quotes around the keys of `data`: the module
  adds them itself now.
- `runed_environment` values reach runed unchanged. systemd used to drop
  backslashes and surrounding quotes. Remove quotes you added for systemd:
  they are now part of the value. Line breaks are refused.
- `http_endpoint` names an address that answers. Without TLS, runed
  serves the dashboard and the HTTP API on `127.0.0.1` only, so the output is
  now `http://127.0.0.1:<http_port>`, for use through an SSH tunnel.
- The README no longer says that `-replace` of the bootstrap step makes a new
  admin token. runed refuses a second bootstrap, so that apply failed. It now
  shows how to replace the token with the `rune` CLI.
- `grpc_port`, `http_port` and `extra_inbound_tcp_ports` must be whole numbers from
  1 to 65535.
- When the bootstrap step fails, it says where to look for the token and how to stop
  Terraform from repeating the step.
- With `bootstrap = true` and no static address, a stopped instance no longer makes every plan
  fail.
- A changed `boot_disk_size` or `boot_disk_type` no longer replaces the instance, which
  deleted all data on it. It only affects new instances. The README says how to
  enlarge the disk of an existing one.

## [0.0.2] - 2026-07-03

### Fixed
- `enable_artifact_registry_access` now also renders a `*.pkg.dev` registry
  entry with `auth.type = "gcp"` into the runefile, so runed pulls private
  Artifact Registry images with the instance's service account. Before, it
  only granted the IAM role and pulls went out anonymous. A `pkg.dev` entry
  of your own in `docker_registries` replaces it.
- `docker_registries` accepts `auth_type = "gcp"`.

## [0.0.1] - 2026-05-29

### Added
- Initial public release. Port of `terraform-aws-rune` to Google
  Compute Engine.
- Single-instance provisioning: `google_compute_instance`, network-tag
  scoped firewall rules, optional static external IP, optional service
  account.
- cloud-init (via the `user-data` metadata key) installs `runed` via the
  upstream installer pinned to `var.rune_version` (default
  `v0.0.1-dev.46`) and renders a templated `/etc/rune/runefile.toml`.
- `node_role` toggle between `edge` (binds :80/:443, runs ACME) and
  `worker`.
- Optional service account created by default; toggles to grant
  `roles/artifactregistry.reader` (image pulls) and
  `roles/compute.storageAdmin` (so the `gce-pd` storage driver can manage
  Persistent Disks via the instance's credentials, no key required).
- `lifecycle { ignore_changes = [metadata["user-data"], boot image] }` so
  a `rune_version` bump (or a new upstream image) does not trigger a
  destroy/recreate that would wipe `/var/lib/rune`. In-place upgrades
  happen out-of-band via `scripts/upgrade-server.sh`.
- Optional `bootstrap = true` flow: SSHes in (as `var.ssh_user`), runs
  `sudo rune admin bootstrap`, copies the token to disk, outputs the
  ready-to-paste `rune login` command.
- `docker_registries` and `runed_environment` inputs matching the AWS /
  DigitalOcean modules' shapes and validations.
- Examples: `minimal`, `edge-with-tls`, `with-bootstrap`.

[Unreleased]: https://github.com/runestack/terraform-google-rune/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/runestack/terraform-google-rune/releases/tag/v0.1.0
[0.0.2]: https://github.com/runestack/terraform-google-rune/releases/tag/v0.0.2
[0.0.1]: https://github.com/runestack/terraform-google-rune/releases/tag/v0.0.1
