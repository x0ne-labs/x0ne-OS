# The x0ne archive key

One OpenPGP key signs the reference of each confidential VM image x0ne releases, and will sign the apt
repository once one is published. Its primary key was generated on 2026-12-02 and stays offline; a subkey
signs.

| | |
|---|---|
| Primary key | `4ABAB3DA15976EB6054D030B2467A45BD3127429` (ed25519, expires 2031-12-01) |
| Signing subkey | `1054FEC1C2E322CA3F4B6D6930C53031996C1A89` (ed25519, expires 2028-12-01) |
| Public key | `x0ne-infer/archive-key/` of https://github.com/x0ne-labs/x0ne-Engine |

The ceremony that made the key and the tools that sign with it are not in this repository.

A key whose user ID says TEST or REHEARSAL signs no release. Report a lost or misused key as `SECURITY.md` says.
