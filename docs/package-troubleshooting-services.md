<!-- doc_type: troubleshooting -->

# Troubleshoot the Parbake services and runtime

This page lists the problems that appear when the `container` services start or run. The other problems with the `container` and `parbake` OCX packages are in [Troubleshoot the Parbake packages](package-troubleshooting.md).

The commands below use two variables. They last only for the current terminal. Set them to the references you run.

```bash
CONTAINER_PKG=ghcr.io/extra-code/container:1.7.1_01
PARBAKE_PKG=ghcr.io/extra-code/parbake:0.2.2
```

The `program` line that the entries below check comes from the command in [Troubleshoot the Parbake packages](package-troubleshooting.md).

## Error: the stock services answer instead of the fork's

This issue occurs when the stock apiserver still runs while you start the fork's services, or when a stock `container` CLI talks to the fork's services. Both use the same Mach service name. A second `system start` reports success against the daemon that already runs (apple/container#1757).

Check: the `program` line shows `/usr/local/bin/container-apiserver`, or the stock `container ls` shows the fork's containers.

Fix: stop the stock services, then start the fork's again. Use only `~/.parbake/root/bin/container` while the fork's services run.

```bash
/usr/local/bin/container system stop
~/.parbake/root/bin/container system start --install-root ~/.parbake/root --app-root ~/.parbake/app --disable-kernel-install
```

## Error: `run` reports no macOS runtime

This issue occurs when a symlink in the root points at nothing. The plugin loader skips a missing directory without a message.

Check: `container run --runtime container-runtime-macos` fails because the runtime is unknown, and this `ls` fails:

```bash
ls ~/.parbake/root/libexec/container-plugins/container-runtime-macos/config.toml
```

Fix: remove the broken symlink, create it again as in [Install the packages](quickstart.md#install-the-packages), then restart the services.

## Error: services stay old or fail after an upgrade or `ocx clean`

This issue occurs when a link moves while the services run. It also occurs when `ocx clean` or a removed link takes the files under their store paths. The old services keep running until they restart.

Check: the `program` line shows the digest path of the old version, or helper and plugin starts fail and the `program` path no longer exists.

Fix: stop the services, link both packages again, then start the services.

```bash
~/.parbake/root/bin/container system stop
ocx package install --link ~/.parbake/container "$CONTAINER_PKG"
ocx package install --link ~/.parbake/plugin "$PARBAKE_PKG"
~/.parbake/root/bin/container system start --install-root ~/.parbake/root --app-root ~/.parbake/app --disable-kernel-install
```
