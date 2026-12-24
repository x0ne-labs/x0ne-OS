# Security policy

This tree rebuilds x0ne's confidential VM image and compares the result with
the release. Its promises are the ones `make test-cvm-rebuild` and
`scripts/cvm-release-manifest.py compare` measure.

## Reporting

Please report vulnerabilities privately first: open a GitHub security
advisory (Security → Advisories → Report a vulnerability) on this
repository. You should hear back within 72 hours.

Please do NOT open public issues for exploitable findings before a fix
ships.

## What counts

- `compare` accepting a rebuild whose bytes are not the release's.
- A build that takes an input other than the pinned one (`tests/pins.sh`,
  `tests/pins-cvm.sh`, the digests of `containers/`) without saying so.
- A confidential VM reference (`cvm/reference.py`) that accepts a boot it
  should refuse, or a measurement prediction that hides a changed component.
- An account that can log in, a password, an autologin or an SSH key in the
  image.
- A way past `REQUIRED_FIXES` (`scripts/required-fixes.sh`): Engine sources
  without a listed fix, passed as checked.

## Scope notes

- The reference of the image (`releases/0.2.17/reference.json`) is signed with
  the x0ne archive key (`docs/release-key.md`). Its signature is here,
  `releases/0.2.17/reference.json.sig`; the image is not. A confidential VM
  image leaves its build unsigned.
- The image runs the x0ne Engine's `x0ne-infer`. What that server guarantees,
  and what it does not, is stated by the Engine's own README and security
  policy, not by this repository.
- Debian packages are Debian's: report their vulnerabilities to the Debian
  security team. NVIDIA's are NVIDIA's.
