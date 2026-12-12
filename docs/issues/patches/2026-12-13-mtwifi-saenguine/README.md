# Draft backports for the SAEnguine audit (2026-12-13)

These patches are written against the **stock MediaTek 7.6.7.3** source package
`mt79xx_20250408-705eb4.tar.xz`
(SHA-256 `b029d7b43c498193092dc6a3c857361c8835ce34bb306561c550ac0539784a78`),
the same tarball that chasey `25.12` @ `974dbf44` uses for
`CONFIG_MTK_MT_WIFI_DRIVER_VERSION_7673=y`.

They are **draft mitigations, not a complete fix**. They were verified with
`patch -p1 --dry-run` against the stock tree, but were **not compiled or
tested**. Build and regression-test WPS, WPA2, WPA3, OWE, PMF and mesh before
shipping.

Apply from the root of the extracted source tree (the directory containing
`mt_wifi/`, `mt_wifi_ap/`, ...):

```sh
patch -p1 < 9001-mtwifi-wps-ie-require-wps-enabled.patch
patch -p1 < 9002-mtwifi-pmf-normalize-action-category.patch
patch -p1 < 9003-mtwifi-owe-dh-ie-null-check.patch
patch -p1 < 9004-mtwifi-use-kernel-csprng.patch
```

## What each patch does and does not do

| Patch | Effect | Limits |
|---|---|---|
| `9001-mtwifi-wps-ie-require-wps-enabled.patch` | Only sets `ie_lists->bWscCapable` for a WPS IE when `WscConfMode != WSC_DISABLE` | Stops class 1 when WPS is disabled (the fleet default). Does **not** protect a BSS where WPS is genuinely enabled, and does not by itself stop a WPS-capable station from reaching the 4-way handshake. Pair with the PMK-presence gate described in the report. |
| `9002-mtwifi-pmf-normalize-action-category.patch` | Masks the action category with `& 0x7F` before the robustness switch | Closes the generic class-8 bypass; individual handlers (RRM, FT, BA, ...) still need their own sanity checks. |
| `9003-mtwifi-owe-dh-ie-null-check.patch` | Returns without a DH IE when `ec_group`/`ec_group_bi`/`my_pub_key` is NULL | Removes the class-7a crash. A legitimate OWE association still builds the IE when the group is initialized. |
| `9004-mtwifi-use-kernel-csprng.patch` | Replaces `RandomByte()` and `GenRandom()` with `get_random_bytes()` | Removes the class-4 LFSR state search and makes GMK != GNonce (class 5). It does **not** fix class 2 (message 1 is transmitted normally there) and does not fix the class-1 authorization bypass by itself. If built for a kernel older than 5.x, use `get_random_u32()` in a loop instead. Add `#include <linux/random.h>` if the file does not already pull it in. |

## Verification performed

```
$ patch -p1 --dry-run < 9001-mtwifi-wps-ie-require-wps-enabled.patch
patching file 'mt_wifi/embedded/fsm/ap_mgmt_assoc.c'
$ patch -p1 --dry-run < 9002-mtwifi-pmf-normalize-action-category.patch
patching file 'mt_wifi/embedded/security/pmf.c'
$ patch -p1 --dry-run < 9003-mtwifi-owe-dh-ie-null-check.patch
patching file 'mt_wifi/embedded/security/owe.c'
$ patch -p1 --dry-run < 9004-mtwifi-use-kernel-csprng.patch
patching file 'mt_wifi/embedded/common/mlme.c'
patching file 'mt_wifi/embedded/security/cmm_wpa.c'
```

All four apply cleanly to the stock 7.6.7.3 tree.

## What is still missing

The robust fix for classes 1 and 2 is a `pmk_set` flag in `SECURITY_CONFIG`
and a check before building message 1 or processing message 2/4, plus binding
the SAE cache to the current association (require a PMKID or consume/delete the
instance). See §4.3 of
`docs/issues/2026-12-13-mtwifi-saenguine-audit.md`.
