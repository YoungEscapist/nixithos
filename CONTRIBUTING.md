# Contributing to NixithOS

[Questions and hardware reports](https://github.com/YoungEscapist/nixithos/discussions) · [Bugs](https://github.com/YoungEscapist/nixithos/issues) · [Compatibility](docs/status.md)

A small reproduction helps most. Include the commit or ISO tag, channel, init, firmware, VM or hardware, and the smallest module that triggers the problem. Explain what you expected and what happened. Remove passwords, private keys, network identifiers and personal data from logs. A whole system configuration is rarely needed.

## A first change

1. Start with a small issue, a missing translation or a test for a service you use. Keep English and Russian installer text in sync.
2. Run the closest check from the repository root. VM checks require Linux with KVM and a Nix builder that supports it.
3. In the pull request list the commands you ran, outcomes and anything untested. For UI changes include a screenshot or the navigation sequence.

| Change | Suggested checks |
| --- | --- |
| Installer | `nix-build -A tests.installer-ui` and `nix-build -A unstable.tests.installer-ui` |
| Unit translation | `nix-build -A tests.units` plus the affected init, e.g. `nix-build -A dinit.units` |
| Boot | `nix-build -A tests.boot` and the [boot matrix](.github/workflows/boot.yml) |
| Generations | `nix-build -A tests.switch` |
| Live desktop | `nix-build -A graphical` and the diskless [QEMU example](README.md) |

Keep test data synthetic. Run installation tests in a disposable VM with only a scratch disk attached. Add a regression test when practical. The [design](docs/design.md) and [technical reference](docs/reference.md) explain the service compiler and runtime.

## How to read test claims

AI tools assisted with the installer profiles, live desktop integration, documentation and tests in this update. A generated patch, a successful evaluation, a VM boot and a complete installation provide different evidence. Check the linked jobs and release notes for the exact coverage. If you use AI assistance, review its output and describe how you verified it. Report failing and skipped checks alongside passing ones.
