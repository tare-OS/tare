# Security policy

## Supported versions

Security fixes are applied to the latest release and the `main` branch. Older
releases are not supported; update to the latest version before reporting an
issue that may already be resolved.

## Reporting a vulnerability

Please do not disclose suspected vulnerabilities in a public issue, pull
request, or discussion.

Use GitHub's [private vulnerability reporting](https://github.com/tare-OS/tare/security/advisories/new)
to submit a report. Include, where possible:

- A description of the vulnerability and its potential impact.
- The affected version and hardware.
- Steps or a minimal example that reproduces the issue.
- Any suggested mitigation or fix.

## The package signing key

Tare's packages update from an apt repository whose index is signed. The main
key is kept offline and only certifies. The signing subkey is the secret
`TARE_SIGNING_KEY` of the `github-pages` environment, which only `main` can
use. Whoever has that subkey, and can put files at the repository's address or
in the way of a download from it, can run code as root on every computer with
Tare. The secret must never have the main key's secret part.

Computers get the public key from the package `tare-archive-keyring`, which is
built from `packages/keyring/tare-archive-keyring.asc`.

### Renewing it

A release stops when the valid signing subkey that ends last has less than 90
days left. Before that:

1. With the main key, move the subkey's end date
   (`gpg --quick-set-expire MAIN_KEY 2y SUBKEY`).
2. Put the new public key in `packages/keyring/tare-archive-keyring.asc` and
   release. The subkey is the same, so the index needs no new signature.
3. Before the old end date, put
   [a new copy of the subkey](docs/development.md#the-copy-of-the-signing-subkey)
   in `TARE_SIGNING_KEY`. The old copy still has that date, and gpg does not
   sign with it afterwards.

### If it leaks

The way to a new subkey is two releases, so that computers know it before they
need it:

1. With the main key, add a new signing subkey. Release with the public key that
   has both. The old subkey still signs, so computers accept this update.
2. Put [a copy of the new subkey](docs/development.md#the-copy-of-the-signing-subkey),
   alone, in `TARE_SIGNING_KEY` and run the **Repository** workflow by hand with
   that release's tag. From here on the new subkey signs.
3. Revoke the old subkey with the main key, and release with the public key that
   says so.

A computer trusts the leaked subkey until it has the update of step 3, so do not
wait long between the steps. One that missed the update of step 1 does not know
the new subkey: its apt refuses the index, and it gets no more updates of Tare's
packages, while Debian's go on. The repository cannot repair that. On that
computer, download `tare-archive-keyring.deb` from the
[latest release](https://github.com/tare-OS/tare/releases/latest) and install it:

```bash
sudo apt install ./tare-archive-keyring.deb
```

The same repairs a computer that missed a renewal until the old date had passed.
