<!-- doc_type: changelog -->

# Changelog

## v0.2.2

It pairs with `ocx.sh/extra-code/container:1.7.1_01`.

### Changed

- The guest agent passes a job's environment to a job under another account through a file that only root can read. Before, the values stood in the guest's process list. A bundle gets the new agent through `parbake agent install` or a rebuild.
- `parbake-agent` exits 64 on a wrong port and 69 when it cannot start, each with a message. Before, it crashed.
- A command in the guest that writes more than 8 MiB of output fails with `ssh wrote more than 8388608 bytes of output`.

### Fixed

- A network start that never answers fails the bootstrap after 10 seconds. Before, the bootstrap waited without end.
- A cancelled `container exec` leaves no waiter in the guest agent.
- A cancelled operation reaches the client as `interrupted` with `the operation was cancelled`.

## v0.2.1

### Changed

- Parbake builds against apple/container 1.7.1 and containerization 0.54.0. It pairs with `ocx.sh/extra-code/container:1.7.1_01`.

### Fixed

- A second bootstrap, or a shutdown, that arrives while the first bootstrap allocates the network is refused. Before, it could prepare a second guest.
- A shutdown cancels the task that waits for the guest to exit.

## v0.2.0

### Changed

- The plugin declares that it needs no image and runs `darwin/arm64`. It pairs with `ocx.sh/extra-code/container:1.6.1_02`, which carries the image-less runtime patch.
- `container run` passes `none` as the image argument. `container` pulls nothing and stores `<none>`.
- `container ls` shows `<none>` with `darwin` and `arm64` for a Parbake guest.

## v0.1.0

### Added

- The `container-runtime-macos` plugin runs an ephemeral macOS guest as a container on Apple silicon.
- The `parbake` command provisions, layers and installs the agent in macOS VM bundles.
- The guest agent reports readiness to the plugin and runs scripts as root.
- Parbake exit codes: 64 usage, 66 missing VM bundle or restore image path, 69 VM limit or keychain locked or refused, 75 lock held or timeout, 3 guest script failed, 1 anything else.
- A release publishes two OCX packages, signed keylessly: `ocx.sh/extra-code/parbake:0.1.0` holds the plugin and `parbake`. It pairs with `ocx.sh/extra-code/container:1.6.1_01`, a temporary patched build of Apple `container`.
- [docs/quickstart.md](docs/quickstart.md) walks through verifying and installing both packages, running a guest and switching back to the stock `container`.
- [docs/package.md](docs/package.md) covers upgrade and uninstall. [docs/package-troubleshooting.md](docs/package-troubleshooting.md) lists the known problems.
- [SECURITY.md](SECURITY.md) covers private reporting and the trust model.
- [docs/end_to_end_checklist.md](docs/end_to_end_checklist.md) lists the host run that gates a release.

### Changed

- `container run` with `-v`, `--mount`, `-p`, `--publish` or `--publish-socket` now fails. These options were ignored before.
- A bundle outside the home directory needs a line in the [bundle-roots file](README.md#bundle-roots) before its next `container run`.
- `parbake` exits with the new codes instead of 64 for runtime failures.
- `--sudo` and `[guest] sudo` accept absolute command paths only.
- The agent version line is `<protocol> <release>`. Local and untagged builds report `0.0.0-dev` from both CLIs and `1 0.0.0-dev` from the agent; a release build reports the tag version. Bundles provisioned earlier keep working and log a warning until `parbake agent install` runs.
- A second start of a container whose guest is booting is refused. Stopping a container while the VM starts force-stops it. A stop during the wait for the guest agent is an ordinary stop. A stop whose forced stop fails reports an error.
- Keychain access follows the signing identity. A `parbake` signed with a team identity creates the guest password item for itself only. An ad-hoc build keeps the item readable by every application of the user.
