<!-- doc_type: troubleshooting -->

# Troubleshoot the Parbake packages

This page lists the problems that appear when you run the `container` and `parbake` OCX packages next to a stock `container` install.

The commands below use two variables. They last only for the current terminal. Set them to the references you run.

```bash
CONTAINER_PKG=ghcr.io/extra-code/container:1.7.1_01
PARBAKE_PKG=ghcr.io/extra-code/parbake:0.2.2
```

Most problems show in one line. Run it after every start, stop or upgrade.

```bash
launchctl print gui/$(id -u)/com.apple.container.apiserver | grep program
```

The fork's services show a `program` path in the OCX store, under `~/.ocx/packages`. The stock services show `/usr/local/bin/container-apiserver`. A path that differs from the one you expect points to one of the entries below or on [the services and runtime page](package-troubleshooting-services.md).

## Error: `ocx package install` fails

This issue occurs when you lack access to a private package on `ghcr.io`, or when the `--link` path exists as a directory or a file.

Check: the install stops with an authorisation or "denied" message, or `--link` exits with status 65 and `ls -ld ~/.parbake/container` does not start with `l`.

Fix: for an authorisation error, ask the package owner for access, then log in with an account that has it:

```bash
ocx login ghcr.io
```

For status 65, the same fix applies to `~/.parbake/plugin`. Skip the stop when the services are not running. Otherwise stop them, move the path away and install again:

```bash
~/.parbake/root/bin/container system stop
mv ~/.parbake/container ~/.parbake/container.old
ocx package install --link ~/.parbake/container "$CONTAINER_PKG"
```

For `~/.parbake/plugin`, move that path and install with `"$PARBAKE_PKG"`.

## Warning: `no trust policy covers` during an install

This issue occurs when the install reference does not match a trust policy, for example an `ocx.sh/extra-code/…` name. The policies match the `ghcr.io/extra-code/…` names. OCX installs the package without checking its signature.

Check: the install prints `no trust policy covers '<reference>'` and `without signature verification`.

Fix: set the variables to the `ghcr.io` names above and install again. With OCX 0.6.8, a policy whose scope is the `ocx.sh` name also works. With OCX 0.6.5 it fails, because that version cannot check a signature through the index name.

## Error: the first `run` waits at `[0/6]`

This issue occurs when the login keychain holds a registry login that another `container` build stored, in the keychain domain `com.apple.container.registry`. The fork's images service reads it before it fetches the image, and macOS asks once for each new build. This applies only to container `1.6.1_01` and earlier.

Check: `run` shows `[0/6]` for minutes, and a keychain dialog asks to allow access for the registry host, such as `registry-1.docker.io`.

Fix: answer each dialog with "Always Allow" and your login password. Or log in again with the new build:

```bash
~/.parbake/root/bin/container registry login <host>
```
