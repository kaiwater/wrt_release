# mt_wifi 7.6.7.3 (chasey 25.12) — SAEnguine advisory audit

**Date:** 2026-12-13
**Scope:** chasey-dev/immortalwrt-mt798x-rebase `25.12` @ `974dbf44`, package `mt_wifi` / `CONFIG_MTK_MT_WIFI_DRIVER_VERSION_7673=y`, source package `mt79xx_20250408-705eb4.tar.xz` (driver 7.6.7.3).
**Fleet:** RAX3000M 128M/256M, RAX3000Me 256M, WR30U (MT7981). BE12 Pro (MT7987 + MT7992, mt_wifi7 8.3.1.2) is covered separately in §7.
**Advisory:** <https://www.openwall.com/lists/oss-security/2026/12/12/5>
**Write-up:** <https://subjective.work/blog/saenguine/en.html>

> **Method:** static source audit only. No frames were transmitted, no PoC was run, no live device was touched, and Lima was not started. The 7.6.7.3 and 8.3.1.2 tarballs were read from the local Mac mirror and hash-verified. Conclusions marked *High* are direct source readings; *Medium* means the code path is present but a runtime effect was not re-demonstrated on this exact build; *Low/Unverified* means it needs binary or hardware confirmation.

---

## 0. TL;DR

Building mt_wifi **from the 7.6.7.3 source package does not fix most of the advisory**. Among the eight classes, only issue class 3 (CVE-2025-20674) is fixed in the source that this fleet compiles. Classes 1, 2, 4, 5, 7a and 8 are present in 7.6.7.3 source; 7b is present but its exact crash site is unverified; class 6a is partly fixed and 6b remains but is gated by the A4/mesh path.

| # | Class | 7.6.7.3 status | Severity | Confidence |
|---|-------|----------------|----------|------------|
| 1 | WPA2/WPA3 auth bypass via WPS IE + zero-PMK handshake | **Not fixed** | Critical | High |
| 2 | Stale SAE login reuse | **Not fixed** | High | High |
| 3 | Pre-handshake plaintext data (CVE-2025-20674) | **Fixed in source** (+ chasey NULL guard) | was High | High |
| 4 | RandomByte LFSR → WPA3 SAE key recovery | **Not fixed** | High | High |
| 5 | Group master key == group nonce | **Not fixed** | Medium | High |
| 6a | Auth-frame client removal / PMF bypass | **Partly fixed** (one variant); cross-BSS delete remains | Medium–High | High |
| 6b | 4-address frame deletes another client | **Not fixed in code**, but needs A4/MAP/MWDS role | Medium | High (source) / Medium (reachability) |
| 7a | OWE assoc without DH IE → NULL deref | **Not fixed** | High (pre-auth reboot) | High |
| 7b | EAPOL msg3 → WPABuildPairMsg4 NULL deref | **Not fixed / unverified exact site** | High (pre-auth reboot) | Medium |
| 8 | PMF bypass via action-category high bit | **Not fixed** | Medium | High |

**Most important:** WPS-off and PMF-required do **not** stop class 1 on this source. The driver's `bWpsEnable` stays `TRUE` for every visible non-WEP/TKIP BSS even when WPS is disabled, and an association request carrying both an RSN IE and a WPS IE skips `WPAValidateRSNIE`. A refused association leaves its AKM on the station entry, so the second association starts a 4-way handshake with a zero PMK. The ANonce is generated before the SAE-cache check fails, so the attacker can compute it from `GenRandom()` and finish the handshake.

---

## 1. Provenance and evidence base

### 1.1 7.6.7.3 driver source

| Item | Value |
|---|---|
| Tarball | `/Volumes/Web/Openwrt_Package_Downloads/mt79xx_20250408-705eb4.tar.xz` |
| SHA-256 | `b029d7b43c498193092dc6a3c857361c8835ce34bb306561c550ac0539784a78` |
| Makefile check | `package/mtk/drivers/mt_wifi/Makefile` in chasey `25.12` @ `974dbf44` sets `PKG_VERSION:=7.6.7.3`, `PKG_HASH:=b029d7b43c…`, `PATCH_DIR:=patches-7673` |
| Public copy used to cross-check | `hanwckf/immortalwrt-mt798x` `dl/mt79xx_20250408-705eb4.tar.xz` at commit `dae48ea8…`, blob `ce7b910b07056d7ba6705e5ab04d7e41cf59c7de` (same hash) |
| Driver version string | `mt_wifi/include/os/rt_linux.h:158` → `"7.6.7.3"`; `common/rtmp_init.c:3035` logs `AP Driver version-7.6.7.3` |
| Fleet config | build-repo `defconfig/*.config`: `CONFIG_MTK_MT_WIFI_DRIVER_VERSION_7673=y`, `CONFIG_MTK_CFG80211_SUPPORT` **not set**, `CONFIG_MTK_WPA3_SUPPORT=y`, `CONFIG_MTK_OWE_SUPPORT=y`, `CONFIG_MTK_DOT11W_PMF_SUPPORT=y`, `CONFIG_MTK_WSC_INCLUDED=y`, `CONFIG_MTK_MWDS` **not set**, `CONFIG_MTK_MAP_SUPPORT=y` |

`CONFIG_MTK_CFG80211_SUPPORT` being unset is decisive: `mt_wifi_ap/Makefile:825-841` then does **not** define `RT_CFG80211_SUPPORT`, so `HOSTAPD_WPA3_SUPPORT` cannot be enabled (it depends on cfg80211 in `config.in:1198-1201`). The in-kernel SAE / in-kernel 4-way code paths (`#ifndef HOSTAPD_WPA3_SUPPORT`) are the ones compiled into this fleet. This is different from GL.iNet's Wi-Fi 7 hostapd-based builds.

### 1.2 8.3.1.2 driver source (BE12 Pro)

| Item | Value |
|---|---|
| Tarball | `/Volumes/Web/Openwrt_Package_Downloads/mt7993_20250613-415824.tar.xz` |
| SHA-256 | `e2900a672a5151aed85f6711240db1ddcf5eed317fd620485a0ee6aee060cfb4` |
| Version | `mt_wifi/include/os/rt_linux.h:140` → `"8.3.1.2"` |
| Build config | BE12 delta `wrt_core/deconfig/tenda_be12_pro_immwrt.config` + upstream `defconfig/low-mem-512m/mt7987-mt7992-be7200.config` @ `dca9468`: `CONFIG_MTK_WIFI7_CFG80211_SUPPORT=y`, `CONFIG_MTK_WIFI7_WPA3_SUPPORT=y`, `CONFIG_MTK_WIFI7_OWE_SUPPORT=y`, `CONFIG_MTK_WIFI7_MAP_SUPPORT=y`, `CONFIG_MTK_WIFI7_MWDS=y` |

`mt_wifi/mk/config/config.mk:576,590-591` then defines `RT_CFG80211_SUPPORT` and `HOSTAPD_WPA3_SUPPORT`; `mk/config/config_ap.mk:13` also sets `CONFIG_WPA3_SUPPORT=y` unconditionally for the AP build. BE12's SAE and 4-way login are therefore expected to be hostapd-owned. That materially changes the exposure (see §7).

### 1.3 What was and was not verified

- **Verified by source reading:** all 7.6.7.3 rows below, plus the 8.3.1.2 rows in §7.
- **Verified by patch dry-run:** chasey patches 038, 039, 041 apply cleanly to the stock 7.6.7.3 tarball; four draft patches in `§4.2` apply cleanly too.
- **Not verified:** no 7.6.7.3 `mt_wifi.ko` was built or disassembled; no device was probed; no PoC was executed. Class 7b's exact faulting instruction is from the write-up's 7.6.7.1 binary and could not be mapped to 7.6.7.3 without the matching module.
- **CVE identifiers** are as cited by the advisory and write-up; NVD was not queried separately for this audit.
- **Source reachability caveat:** the LAN mirror/Lima (`/mnt/qnap/projects/wrt/rax-src`, `/mnt/qnap/projects/wrt/wrt_release/mt798x-wifi7`) was intentionally not used and Lima was not started. The local Mac mirror tarballs were sufficient and hash-verified. `raw.githubusercontent.com` was slow from this host; the tarball was also obtained through the GitHub git-object route and cross-checked against the Mac mirror. The hashes match the Makefile.

---

## 2. Class-by-class findings (7.6.7.3)

### 2.0 Required summary table

| # | Class | Function / file in 7.6.7.3 | Fix present? | Evidence | CVE / prior work | Confidence |
|---|-------|------------------------------|--------------|----------|------------------|------------|
| 1 | WPA2/WPA3 auth bypass: WPS IE + zero-PMK handshake | `PeerAssocReqSanity` / `update_associated_mac_entry` (`fsm/ap_mgmt_assoc.c:634,1215-1226,2068,2089-2092,3418-3438`), `WPAValidateRSNIE` (`security/cmm_wpa.c:3106-3203`), `WPABuildPairMsg1` (`:5173,5262`), `GenRandom` (`:1244-1278`) | **No** | `bWpsEnable` stays TRUE with WPS off (`rtmp_init.c:1416`, `ap/ap.c:1082-1088`, `ap/ap_cfg.c:20913-20916`); RSN skip at `ap_mgmt_assoc.c:634`; AKM written before PMF refusal (`cmm_wpa.c:3174-3182`, `:3196-3203`); no PMK-present check | none in advisory | High |
| 2 | Stale SAE login reuse | `ap_mgmt_assoc.c:645-665,680-700`; `sae_get_pmk_cache` (`security/sae.c:1523-1560`); purge only when table full (`sae.c:392-418,507`) | **No** | association accepted if any `SAE_ACCEPTED` instance exists; no PMKID/this-assoc binding; real `AAddr/SAddr` are set for non-WPS stations (`ap_mgmt_assoc.c:3418-3424`); PMK not copied, so zero-PMK 4-way runs | none in advisory | High |
| 3 | Pre-handshake plaintext data | `rx_802_3_data_frm_announce` (`common/cmm_data.c:6741-6768`), `RTMPCheckWPAframe` (`security/cmm_wpa.c:1476-1545`) | **Yes** | PortSecured check present in 7.6.7.3 and absent in 7.6.6.1 (`padavanonly` copy, `cmm_data.c:6583`); chasey `041` adds the NULL guard and is applied | **CVE-2025-20674** | High (source); binary not disassembled |
| 4 | RandomByte LFSR → WPA3 SAE key recovery | `RandomByte` (`common/mlme.c:6824-6847`), `LFSR_MASK` (`include/mlme.h:73`), `sae_gen_rand` / commit scalar (`security/sae.c:2139-2186,2604-2609`) | **No** | 32-bit LFSR seeded once from `NdisGetSystemUpTime()`; SAE rand+mask are 64 consecutive bytes; sum is transmitted | CVE-2023-32831 (same generator); SAE use not previously public | High |
| 5 | Predictable group key (GMK == GNonce) | `ap/ap_sec.c:420-435`; `GenRandom` (`security/cmm_wpa.c:1244-1278`) | **No** | back-to-back `GenRandom()` calls with same BSSID; zero-keyed PRF over MAC+jiffies | Vanhoef & Piessens, USENIX Security 2016 | High |
| 6a | PMF-bypassing client disconnection via Authentication frame | `fsm/ap_mgmt_auth.c:668-716` (partial block), `:722-741` (BSS/band delete) | **Partly** | algorithm-1 same-BSS is rejected for PMF-connected WPA3-PSK (and WPA2-SHA256) clients in 7.6.7.3; cross-BSS/band open-auth delete remains, no SA Query | CVE-2024-20137; CVE-2021-41788 | High |
| 6b | 4-address frame deletes another client | `ap/ap_data.c:3697-3766`; A4 enable `common/a4_conn.c:605-680`, `common/map.c:896-915`, `common/mwds.c:55` | **No** (code) / gated | `mac_entry_delete()` on Addr4 with no PMF/handshake check; sender must be `IS_ENTRY_A4`, which needs MAP/MWDS roles (and, in 7.6.7.3, a secured port); fleet has `MWDS=n` and plain AP has no backhaul role | none; GL.iNet vendor check only | High (source), Medium (reachability) |
| 7a | OWE assoc without DH IE → NULL deref | `build_owe_dh_ie` (`security/owe.c:349-378`); call `fsm/ap_mgmt_assoc.c:2906-2933` | **No** | `ec_group->prime_len` dereferenced with no NULL check on `ec_group`/`ec_group_bi`/`my_pub_key`; OWE AKM need not be enabled | none listed | High |
| 7b | EAPOL “message 3” → `WPABuildPairMsg4()` NULL deref | `PeerPairMsg3Action` (`security/cmm_wpa.c:6630-6703`), `WpaMessageSanity` (`:4849-4989`), `WPABuildPairMsg4` (`:5602-5680`) | **No / unverified** | KeyAck=1 frames routed to supplicant-side msg3 handler on an AP; zero MIC accepted for undefined KeyDescVer (4–7); exact 7.6.7.1 fault site not mapped to 7.6.7.3 | none listed | Medium |
| 8 | PMF bypass for action frames (category high bit) | `PMF_RobustFrameClassify` (`security/pmf.c:884-970`, raw byte at `:911`); dispatcher `ap/ap_mlme.c:758-790`, `common/mlme.c:6684-6701` | **No** | classifier uses raw category, default = not robust; dispatcher masks `& 0x7F`; `0x85` → not robust → handled as category 5 | none listed | High |

### Class 1 — WPA2/WPA3 authentication bypass (WPS vendor IE + zero-PMK handshake)

**Verdict: NOT FIXED. Confidence: High.**

Three independent defects combine:

1. **RSN validation is skipped whenever the station is marked WPS-capable.**
   `fsm/ap_mgmt_assoc.c:634`:
   ```c
   if (pEntry->bWscCapable == FALSE)
   {
       StatusCode = WPAValidateRSNIE(...);
       ...
   }
   ```
   `bWscCapable` is set in `PeerAssocReqSanity` whenever the association request contains the WPS OUI `00:50:f2:04` (`fsm/ap_mgmt_assoc.c:1215-1226`):
   ```c
   if (NdisEqualMemory(eid_ptr->Octet, WPS_OUI, 4)) {
       if ((...WscV2Info.bWpsEnable) ||
           (...WscV2Info.bEnableWpsV2 == FALSE))
           ie_lists->bWscCapable = TRUE;
   ```
   `bWpsEnable` is initialised to `TRUE` (`common/rtmp_init.c:1416`, `:2160`) and is only cleared when the BSS is WEP/TKIP-only or hidden (`ap/ap.c:1082-1088`). Disabling WPS sets `WscConfMode = WSC_DISABLE` (`ap/ap_cfg.c:20913-20916`) but **does not clear `bWpsEnable`**. Therefore a visible WPA2/WPA3 BSS with WPS off still sets `bWscCapable` on an attacker-supplied WPS IE.

2. **A refused association leaves its AKM on the station entry.**
   `WPAValidateRSNIE` writes the entry's AKM while parsing (`security/cmm_wpa.c:3174-3182`, via `WPACheckAKM()` at `:2702`), *before* PMF capability validation at `:3196-3203`. A request with RSN `{SAE}` but without PMF returns status 31 after the AKM is written. The entry is not deleted for a normal RSN/PMF refusal (the deletes at `fsm/ap_mgmt_assoc.c:2287-2325` are for ACL/`bAssocSkip`/WSC ACL cases only).

3. **The second association starts a 4-way handshake with no PMK and zero addresses.**
   The winning request is RSN `{SAE, PMF}` + WPS IE. Because `RSNIE_Len != 0`, the WPS acceptance branch at `fsm/ap_mgmt_assoc.c:760-810` is not used; the request reaches the normal success path. `update_associated_mac_entry()` sets `WpaState = AS_INITPSK` for the leftover SAE AKM (`fsm/ap_mgmt_assoc.c:155-158`). Post-association address/timer setup is skipped because `pEntry->bWscCapable` is TRUE (`:3401-3405`, and the address/timer block at `:3418-3438`), so `Handshake.AAddr/SAddr` remain all-zero and no automatic EAPOL-Start is queued.

   The attacker sends EAPOL-Start. The WPS-client ignore rule only applies when `WscConfMode != WSC_DISABLE` and only on the main BSS (`security/cmm_wpa.c:7386-7392`); with WPS off it does not fire. `MlmeEapolStartAction` then calls `WPABuildPairMsg1` when the AKM is PSK/SAE and the port is not secured (`security/cmm_wpa.c:7414-7423`). `WPABuildPairMsg1` calls `GenRandom(pAd, pHandshake4Way->AAddr, pHandshake4Way->ANonce)` (`:5173`) **before** the WPA3 PMKID block. With AAddr all-zero, the SAE-cache lookup at `:5262` (when the PMF block is entered) fails, and the zero-address message 1 is not observed on air (the write-up logs a `4Way-MSG1 timeout` for `00:00:00:00:00:00`) — but the ANonce has already been stored. Because `GenRandom()` is PRF-SHA1 keyed with 32 zero bytes over the MAC and `jiffies` (`security/cmm_wpa.c:1244-1278`), the attacker recovers the tick from any ordinary message 1 and computes the all-zero-address ANonce. Sending message 2/4 with a MIC under PMK=0 and zero addresses completes the handshake on the AP side.

   There is no “PMK was set” test anywhere in this path; `pSecConfig->PMK` is simply left zeroed. The two places that copy real `AAddr/SAddr` are the post-association block (`fsm/ap_mgmt_assoc.c:3423-3424`, gated on `!bWscCapable`) and `process_pmkid()` (`security/cmm_sec.c:3683-3695`, also gated on `!entry->bWscCapable`); both are skipped for this WPS-capable entry.

**Why WPS off and PMF required do not help:** both are properties of the BSS, while the bypass is driven by `bWpsEnable` and the presence of a WPS IE in the *request*. PMF is validated inside the `WPAValidateRSNIE` call that is skipped. This matches the write-up's 7.6.7.1 hardware result and is still true in the 7.6.7.3 source.

**CVE:** none assigned in the advisory.

---

### Class 2 — Stale SAE login reuse

**Verdict: NOT FIXED. Confidence: High.**

The association path accepts a WPA3 association based only on the existence of an SAE instance for the peer MAC:

- `fsm/ap_mgmt_assoc.c:645-665` (`#ifndef HOSTAPD_WPA3_SUPPORT`) and `:680-700` (`bHostapdDisabled`):
  ```c
  else if ((StatusCode == MLME_SUCCESS)
      && IS_AKM_WPA3PSK(pEntry->SecConfig.AKMMap)
      && !sae_get_pmk_cache(&pAd->SaeCfg, wdev->bssid, pEntry->Addr, NULL, NULL))
      StatusCode = MLME_INVALID_PMKID;   /* or MLME_UNSPECIFY_FAIL */
  ```
  The check does **not** require that SAE happened for this association, and does **not** require a PMKID in the RSN IE.
- `sae_get_pmk_cache()` returns success for any `SAE_ACCEPTED` instance for the MAC (`security/sae.c:1523-1560`).
- Instances are marked `removable` only when message 4 is built (`security/cmm_wpa.c:5841`) and are purged only when the SAE table is full (`security/sae.c:392-418`, `:507`). A client that logged in and left leaves its instance behind; the write-up observed three hours in emulation.
- For this association `bWscCapable` is FALSE (no WPS IE), so `fsm/ap_mgmt_assoc.c:3418-3424` **does** copy real `AAddr/SAddr` and queues EAPOL-Start. `WPABuildPairMsg1` is then built normally; the SAE cache lookup at `security/cmm_wpa.c:5262` succeeds, so message 1 is transmitted. The PMK itself is **not** copied from `SaeCfg` into `SecConfig` on this path (SAE completion sets `pEntry->SecConfig.PMK` at `fsm/ap_mgmt_auth.c:1280-1320`, but a client that left has a deleted/recreated entry). The handshake therefore runs with PMK = 0 and the real addresses, and no nonce guessing is needed.

**CVE:** none assigned in the advisory.

**Operational note:** this needs the MAC of a WPA3 client that logged in since boot and is currently absent. It also gives the attacker that client's DHCP identity and any per-MAC policy. This is the cleanest of the unauthenticated bypasses once a suitable client has been seen. Caveat: if the old MAC entry is still present with the real PMK (for example the client is only idle, not disassociated), the handshake would use the real PMK and the attack would fail; the write-up's successful case is a client that actually left.

---

### Class 3 — Pre-handshake plaintext data (CVE-2025-20674)

**Verdict: FIXED in 7.6.7.3 source; the fleet build compiles the fixed code. Confidence: High (source), Medium (binary not disassembled).**

The stock 7.6.7.3 `rx_802_3_data_frm_announce()` contains the PortSecured check that the write-up cites:

`common/cmm_data.c:6741-6768` (7.6.7.3):
```c
if (pEntry && pEntry->Sst == SST_ASSOC) {
    struct tx_rx_ctl *tr_ctl = &pAd->tr_ctl;
    pSrcEntry = MacTableLookup(pAd, pRxBlk->Addr2);
    STA_TR_ENTRY *tr_entry = &tr_ctl->tr_entry[pSrcEntry->tr_tb_idx];
    if (tr_entry && (tr_entry->PortSecured != WPA_802_1X_PORT_SECURED)) {
        if (!RTMPCheckWPAframe(...)) {
            RELEASE_NDIS_PACKET(...);
            return;
        }
    }
}
```
`RTMPCheckWPAframe()` accepts only EAPOL (`security/cmm_wpa.c:1476-1545`), so plaintext IP data is dropped until the port is secured.

Cross-check with the 7.6.6.1 copy linked by the write-up (`padavanonly/immortalwrt-mt798x-6.6` @ `44578d2`, `common/cmm_data.c:6583`): that version has **no** such block. The check is genuinely new in 7.6.7.3.

Caveat: the 7.6.7.3 check does `MacTableLookup()` and then dereferences `pSrcEntry->tr_tb_idx` without a NULL check. That is a NULL-deref DoS if the lookup misses. chasey's `041-fix-cmm_data-header-translated-port-security.patch` (applied in the 25.12 build) replaces the second lookup with `pEntry->wcid` and keeps the PortSecured check; it is the right fix and it has already been applied.

**CVE:** CVE-2025-20674 (DEVCORE, Wei-Che Kao, Hexacon 2025).

Scope caveat: this audit verified the header-translated path the advisory cites; it did not exhaustively enumerate every RX path for equivalent pre-handshake acceptance.

**Important:** the advisory says the fix is absent from the 7.6.x *vendor firmware images* it examined. That does not apply to a build from the 7.6.7.3 source package: this fleet's build should contain it. Verify the built module / behavior (§6) rather than assuming.

---

### Class 4 — RandomByte LFSR and WPA3 SAE key recovery

**Verdict: NOT FIXED. Confidence: High.**

`common/mlme.c:6824-6847` is the same 32-bit Galois LFSR described in the advisory:
```c
UCHAR RandomByte(RTMP_ADAPTER *pAd)
{
    ULONG i; UCHAR R, Result; R = 0;
    if (pAd->Mlme.ShiftReg == 0)
        NdisGetSystemUpTime((ULONG *)&pAd->Mlme.ShiftReg);   /* jiffies, once */
    for (i = 0; i < 8; i++) {
        if (pAd->Mlme.ShiftReg & 1) {
            pAd->Mlme.ShiftReg = ((pAd->Mlme.ShiftReg ^ LFSR_MASK) >> 1) | 0x80000000;
            Result = 1;
        } else { pAd->Mlme.ShiftReg >>= 1; Result = 0; }
        R = (R << 1) | Result;
    }
    return R;
}
```
`LFSR_MASK` is `0x80000057` (`include/mlme.h:73`); this is the same recurrence as the write-up's `0x4000002b` form (shift/XOR ordering difference only).

SAE uses it for both secrets:
- `security/sae.c:2139-2186`: `mask = sae_gen_rand(pSaeIns)`, `sae_rand` already generated, `commit-scalar = (rand + mask) mod r`, and the scalar is transmitted in the commit frame.
- `security/sae.c:2604-2609`: each byte of `rand` is `RandomByte()`.

So the AP's `rand` and `mask` are 64 consecutive LFSR bytes from the same 32-bit state, and their sum is on the air. A 2^32 state search recovers the SAE PMK as described. 8.3.1.2 has the identical `RandomByte()` (`common/mlme.c:6275`) and `GenRandom()` (`common/security/cmm_wpa.c:1368`), though BE12's SAE is expected to be hostapd-owned (see §7).

**CVE:** same generator as CVE-2023-32831 (WPS PIN, pixiewps). The SAE use has no CVE in the advisory.

---

### Class 5 — Predictable group key (GMK == GNonce)

**Verdict: NOT FIXED. Confidence: High.**

`ap/ap_sec.c:420-435` calls `GenRandom()` twice, back-to-back, with the same BSSID:
```c
GenRandom(pAd, wdev->bssid, pSecConfig->GMK);
GenRandom(pAd, wdev->bssid, pSecConfig->Handshake.GNonce);
WpaDeriveGTK(pSecConfig->GMK, pSecConfig->Handshake.GNonce, wdev->bssid, ...);
```
`GenRandom()` (`security/cmm_wpa.c:1244-1278`) keys PRF-SHA1 with a zeroed 32-byte `KeyCounter`, and reads `NdisGetSystemUpTime()` in each of the 32 iterations. Two calls in the same tick produce identical output. Unless a jiffy boundary falls between them, GMK == GNonce, and the GTK is a function of BSSID + tick. This is the Vanhoef/Piessens 2016 class; the function is unchanged from the 2009 staging driver.

**CVE:** none; prior work: USENIX Security 2016, `broadkey`.

---

### Class 6a — Client disconnection via spoofed Authentication frame

**Verdict: PARTLY FIXED. Confidence: High.**

7.6.7.3 contains a partial MediaTek mitigation that 8.3.1.2 lacks: in `fsm/ap_mgmt_auth.c:668-716`, for a PMF-connected WPA3-PSK (or WPA2-SHA256) client it rejects authentication algorithms `AUTH_MODE_KEY` (1), `FT`, `FILS`, `FILS_PFS` before the deletion logic (simplified):
```c
if ((pEntry->SecConfig.PmfCfg.UsePMFConnect == TRUE) &&
    (tr_entry->PortSecured == WPA_802_1X_PORT_SECURED)) {
    if ((IS_AKM_WPA3PSK(AkmMap) || ...) && ...) {
        if ((pAuth_info->auth_alg == AUTH_MODE_FT) ||
            (pAuth_info->auth_alg == AUTH_MODE_KEY) ||   /* <-- 7.6.7.3 */
            (pAuth_info->auth_alg == AUTH_MODE_FILS) || ...)
            goto auth_failure;
    }
}
```
What remains:
- For a client that is **not** PMF-connected, algorithm 1 still reaches the delete paths.
- For a PMF client, an **open (algorithm 0)** Authentication frame sent to another BSS/band still reaches:
  ```c
  if (WdevBandIdx != ChBandIdx) {
      MacTableDeleteEntry(...);           /* fsm/ap_mgmt_auth.c:722-730 */
  } else if (!RTMPEqualMemory(pAuth_info->addr1, ...bssid...)) {
      MacTableDeleteEntry(...);           /* :731-741 */
  }
  ```
  There is no SA Query before these deletes. This is the “other-BSS” form the write-up says is unfixed in every version.

**CVE:** related to CVE-2024-20137; earlier public work CVE-2021-41788 (Chatzoglou 2022).

---

### Class 6b — 4-address frame naming another client

**Verdict: NOT FIXED in source; reachability is gated by A4/MAP/MWDS. Confidence: High (source), Medium (fleet reachability).**

`ap/ap_data.c:3697-3766` still does:
```c
if (pEntry && (IS_ENTRY_A4(pEntry) || ...)) {
    ...
    if (!bTAMatchSA) {
        pMovedEntry = MacTableLookup(pAd, pRxBlk->Addr4);
        if (pMovedEntry && ... && IS_ENTRY_CLIENT(pMovedEntry)) {
            ...
            mac_entry_delete(pAd, pMovedEntry);
        }
    }
}
```
No PMF check and no SA Query in the delete path. Note that in 7.6.7.3 the A4 role is enabled from the association path only when the port is already secured (`fsm/ap_mgmt_assoc.c:3467-3474`), so in practice the sender needs a completed handshake — which classes 1/2 can provide. The write-up's “sender only needs open authentication” wording may reflect a different vendor/version; GL.iNet's `wds=1` check is vendor-specific and is not present here.

However, the sender must be `IS_ENTRY_A4(pEntry)`. In this tree, `a4_entry` is set only through `a4_ap_peer_enable()` (`common/a4_conn.c:605-680`), which is called from `map_a4_peer_enable()` only when the peer has MAP backhaul roles (`common/map.c:896-915`) or from `MWDSAPPeerEnable()` (`common/mwds.c:55`). The fleet defconfigs have `CONFIG_MTK_MWDS` **not set**; MAP is compiled, but a plain AP with no EasyMesh/backhaul configuration does not assign `DevOwnRole & MAP_ROLE_BACKHAUL_BSS` / `DevPeerRole & MAP_ROLE_BACKHAUL_STA`. In that configuration a normal client never becomes an A4 entry, so the delete path is not reachable. If mesh/backhaul or MWDS is enabled, it is.

**CVE:** none; the GL.iNet fix is vendor-only.

---

### Class 7a — OWE association without DH element → NULL deref in `build_owe_dh_ie()`

**Verdict: NOT FIXED. Confidence: High.**

`security/owe.c:349-378`:
```c
ec_group = (EC_GROUP_INFO *)owe->group_info;
ec_group_bi = (EC_GROUP_INFO_BI *)owe->group_info_bi;
my_pub_key = (BIG_INTEGER_EC_POINT *)owe->pub_key;

if (os_alloc_mem(NULL, (UCHAR **)&pub_buf, ec_group->prime_len) == NDIS_STATUS_FAILURE) { ... }
SAE_BN_BI2BIN_WITH_PAD(my_pub_key->x, pub_buf, &pub_buf_length, ec_group->prime_len);
```
There is no NULL check on `ec_group`, `ec_group_bi` or `my_pub_key`. `owe->group_info` is only populated by a successful OWE ECDH/PMKID setup; an association request that lists the OWE AKM but carries no DH element (or a failed setup) leaves it NULL.

The call site is in the association response builder: `fsm/ap_mgmt_assoc.c:2906-2933` (and the alternate branch at `:2960-2988`):
```c
if (IS_AKM_OWE_Entry(pEntry) && (StatusCode == MLME_SUCCESS)) {
    ...
    if (need_ecdh_ie == TRUE)
        FrameLen += build_owe_dh_ie(pAd, pEntry, ..., pEntry->SecConfig.owe.last_try_group);
}
```
`IS_AKM_OWE_Entry()` reads the entry's AKM from the request; the write-up reports that OWE does not have to be enabled on the BSS. Its two-frame WPA2 form reaches the response builder directly; the three-frame WPA3 form uses the same “refused association leaves marks + WPS IE accepted” mechanism as class 1. 8.3.1.2 has the same unguarded function (`common/security/wpa3/owe.c:351`).

**CVE:** none listed in the advisory for this item.

---

### Class 7b — EAPOL-Key “message 3” → `WPABuildPairMsg4()` NULL deref

**Verdict: NOT FIXED / exact fault site unverified. Confidence: Medium.**

The role confusion is present in 7.6.7.3. The EAPOL parser decides direction from the Key Ack bit and routes KeyAck=1 frames to the supplicant-side handlers even on an AP (`security/cmm_wpa.c:7557-7605`):
```c
if ((pEntry->Sst == SST_ASSOC) && (pSecConfig->Handshake.WpaState >= AS_INITPSK)) {
    if (peerKeyInfo.KeyAck == 1) {
        ...
        if (peerKeyInfo.KeyMic == 0) { ... PeerPairMsg1Action(...); }
        else PeerPairMsg3Action(pAd, pEntry, &pEntry->SecConfig, Elem);
    }
```
`PeerPairMsg3Action()` (`:6630-6703`) calls `WpaMessageSanity(..., EAPOL_PAIR_MSG_3, ...)` and then `WPABuildPairMsg4()` (`:6664`).

The zero-MIC precondition is also present: in `WpaMessageSanity()`, the MIC computation chain (`:4957-4987`) has no `else` for key-descriptor versions 4–7. `mic[]` stays zeroed, so an attacker-supplied all-zero MIC compares equal at `:4989`. The replay counter must be greater than the current one and the ANonce must match the one in message 1, as the write-up describes. `WPABuildPairMsg4()` only checks `pEntry` and `tr_entry` for NULL (`:5623-5626`, `:5661-5665`); there is no “this BSS is an AP, not a client” / “there is an AP peer” check.

What cannot be confirmed from source alone: the write-up's crash is `WPABuildPairMsg4+0x350` with `x23 = 0` on 7.6.7.1. The 7.6.7.3 source has extra NULL checks (`ALPS05330180`, `ALPS05330838`) that may have moved or removed that exact dereference. The preconditions are intact, but the three-frame reboot on 7.6.7.3 should be treated as **unverified** until the built module is tested or disassembled. The advisory's firmware statement ("none fixes … 7") and the absence of any visible guard in the role dispatch support “not fixed” as the safe default.

**CVE:** none listed.

---

### Class 8 — PMF bypass for action frames (category high bit)

**Verdict: NOT FIXED. Confidence: High.**

The robustness classifier uses the category byte **as received** (`security/pmf.c:884-970`):
```c
Category = (UCHAR)(pHdr->Octet[(pHdr->FC.Order ? 4 : 0)]);
switch (Category) {
case CATEGORY_SPECTRUM: ... case CATEGORY_PROTECTED_HE: break;
default: return NORMAL_FRAME;       /* unknown 0x85 -> not robust */
}
```
The dispatcher strips the high bit (`ap/ap_mlme.c:758-790` for the AP path; `common/mlme.c:6684-6701` for the STA path):
```c
if ((pFrame->Octet[0] & 0x7F) == CATEGORY_VSP || ...)
...
else if ((pFrame->Octet[0] & 0x7F) > MAX_PEER_CATE_MSG)
    *MsgType = MT2_ACT_INVALID;
else
    *MsgType = (pFrame->Octet[0] & 0x7F);
```
So category `0x85` fails the robustness check (returns `NORMAL_FRAME`, no protection required) and is then dispatched as `0x05` = `CATEGORY_RM`. The comment in `common/action.c:441` even documents the MSB convention. The RRM handler's own checks are the only remaining gate. This is exactly the write-up's result and is unfixed in 8.3.1.2 (`common/security/pmf/pmf.c:1038`, raw `Category`).

**CVE:** none listed.

---

## 3. Definitive lists

### 3.1 Fixed in the 7.6.7.3 source used by this build

| Item | Evidence |
|---|---|
| Class 3 / CVE-2025-20674: plaintext data before the 4-way handshake | `common/cmm_data.c:6741-6768` PortSecured check; absent in 7.6.6.1 (`padavanonly` copy, `cmm_data.c:6583`); chasey `041` adds the missing NULL guard and is applied |
| (Per write-up, not independently re-verified here) WNM notification 26/27-byte OOB, HT Operation element length, RSN element counts, long OWE DH element, FT sub-elements, FT MIC buffer (CVE-2025-20686), element-total overflow (CVE-2025-20685) | write-up “fixed by Mediatek in 7.6.7.3”; spot-check recommended if these are in scope |

### 3.2 Not fixed in the 7.6.7.3 source

1. Class 1 — WPS IE association + zero-PMK handshake (Critical).
2. Class 2 — stale SAE cache accepted without SAE/PMKID.
3. Class 4 — 32-bit LFSR `RandomByte()` / SAE `rand`+`mask`.
4. Class 5 — GMK == GNonce.
5. Class 7a — `build_owe_dh_ie()` NULL deref.
6. Class 8 — PMF action-category high-bit bypass.
7. Class 7b — role-confusion path; exact NULL deref unverified (treat as not fixed).
8. Class 6b — 4-address delete (code present; needs A4/MAP/MWDS to reach).

### 3.3 Partly fixed

- **Class 6a:** algorithm-1 same-BSS deletion is rejected for PMF-connected WPA3-PSK (and WPA2-SHA256) clients in 7.6.7.3 (`ap_mgmt_auth.c:702-716`), but the cross-BSS/band open-auth delete remains (`:722-741`). For a non-PMF client the PMF block does not apply; whether a particular auth-frame variant deletes depends on the band/BSS and the auth FSM, so the confirmed remaining variant is the cross-BSS one.

### 3.4 Unverifiable from this audit

- Class 7b's exact faulting instruction on 7.6.7.3 (needs the built `mt_wifi.ko` or a hardware test).
- Class 6b hardware effect on this fleet (needs a mesh/MWDS-configured AP; plain AP is not reachable).
- BE12 Pro's runtime hostapd ownership and the reachability of driver-side handlers with cfg80211 (see §7).

---

## 4. Backportable patches

### 4.1 Existing patches that apply to 7.6.7.3

| Patch | Source | Applies to stock 7.6.7.3? | Status in chasey 25.12 |
|---|---|---|---|
| `041-fix-cmm_data-header-translated-port-security.patch` | <https://github.com/chasey-dev/immortalwrt-mt798x-rebase/blob/974dbf44040bc1cfab57611729da0f231f8e68ae/package/mtk/drivers/mt_wifi/patches-7673/041-fix-cmm_data-header-translated-port-security.patch> (issue #94) | **Yes** (verified with `patch -p1 --dry-run`) | **Already applied** |
| `038-fix-rrm-snprintf-read-overflow.patch` | same tree, `patches-7673/038-…` | **Yes** (verified) | **Already applied** |
| `039-fix-qos-peer_vendor_spec_action-frame-check.patch` | same tree, `patches-7673/039-…` | **Yes** (verified) | **Already applied** |
| `023-fix-rrm-snprintf-error.patch` | <https://github.com/padavanonly/immortalwrt-mt798x-6.6/commit/32ea702cbb> | Yes, but redundant with `038` | Not needed |

`041` is the important one for class 3: it preserves the CVE-2025-20674 PortSecured check while removing the fallible second `MacTableLookup()`.

### 4.2 Draft patches written for this audit (not applied, not compiled)

The patch files and a short README are in
`docs/issues/patches/2026-12-13-mtwifi-saenguine/`. They are written against
the stock 7.6.7.3 tree and were verified with `patch -p1 --dry-run` only. They
are **mitigations**, not a complete fix. They should be built and
regression-tested (WPS, WPA2/WPA3, OWE, PMF, mesh) before use.

1. **`9001-mtwifi-wps-ie-require-wps-enabled.patch`**
   Gate `ie_lists->bWscCapable` on `WscConfMode != WSC_DISABLE` in `fsm/ap_mgmt_assoc.c` (around line 1218). This stops the class-1 path when WPS is disabled (the driver default; verify per BSS). It does not protect a BSS where WPS is genuinely enabled, and it does not by itself stop a WPS-capable station from reaching the 4-way handshake.
   *Dry-run: applies cleanly.*

2. **`9002-mtwifi-pmf-normalize-action-category.patch`**
   Mask the category byte with `& 0x7F` before the robustness switch in `security/pmf.c` (line 911). This makes `0x85` classify as `CATEGORY_RM` and require protection, matching the dispatcher. It closes the generic bypass; individual handlers should still be audited.
   *Dry-run: applies cleanly.*

3. **`9003-mtwifi-owe-dh-ie-null-check.patch`**
   Add `if (!ec_group || !ec_group_bi || !my_pub_key) return 0;` in `security/owe.c` before the `ec_group->prime_len` dereference. This removes the class 7a crash; the association response simply omits the DH IE.
   *Dry-run: applies cleanly.*

4. **`9004-mtwifi-use-kernel-csprng.patch`**
   Replace `RandomByte()` with `get_random_bytes(&r, sizeof(r))` and `GenRandom()` with `get_random_bytes(random, 32)`. This removes the LFSR state search (class 4) and makes GMK != GNonce (class 5). It also removes the WPS nonce predictability. `get_random_bytes()` is safe in the target 6.6/6.12 kernels; if the driver is ever built for an older kernel, use `get_random_u32()` in a loop instead. Add `#include <linux/random.h>` if the affected files do not already pull it in.
   *Dry-run: applies cleanly.*
   *Note: this does not fix class 2 (message 1 is transmitted normally there) and does not fix the class-1 authorization bypass by itself; it makes the zero-PMK handshake unguessable.*

### 4.3 Design-level patches still needed (no public patch found)

- **Require a PMK before any 4-way message.** Add a `pmk_set` flag to `SECURITY_CONFIG`, set it in every legitimate PMK write (SAE completion, 802.1X EAP-Success, WPA2 PSK copy, OWE ECDH), and refuse to build message 1 or process message 2/4 when it is clear. This is the only robust fix for classes 1 and 2; gating only EAPOL-Start is insufficient because an attacker can send message 2 directly.
- **Bind the SAE cache to this association.** Require a PMKID in the association request when no SAE exchange happened in this association, or consume/delete the SAE instance on the first association. Also delete the instance on deauth/disassoc and add an idle expiry.
- **Cross-BSS Authentication frames:** run SA Query (or require the sender's port to be secured) before the band/BSS mismatch delete in `ap_mgmt_auth.c:722-741`.
- **4-address delete:** require `tr_entry->PortSecured == SECURED` and a completed handshake, and run SA Query before `mac_entry_delete()` in `ap/ap_data.c:3697-3766`. This is the GL.iNet-style fix; it is not in MediaTek source.
- **Class 7b:** add an explicit “AP mode does not run the supplicant-side message 3 handler” check, or validate the BSS role before `PeerPairMsg3Action()`. Also reject undefined key-descriptor versions instead of leaving the MIC zero.

### 4.4 Patches that do not apply to 7.6.7.3

The mt_wifi7 patches `011-fix-owe-assoc-response-ecdh-bounds.patch`, `012-fix-owe-assoc-request-ecdh-copy.patch`, `019-fix-addba-extension-bounds.patch` (chasey `25.12-dev-wifi7`) target the 8.3.1.2 tree and different structures/paths. They do **not** apply to 7.6.7.3; the concepts can be ported manually.

---

## 5. Configuration mitigations and their limits

| Control | What it does | What it does **not** do | Evidence |
|---|---|---|---|
| WPS off (driver default; verify per BSS) | Removes the WPS PIN/exchange surface | **Does not stop class 1.** `bWpsEnable` remains TRUE on visible non-WEP/TKIP BSS; an RSN+WPS IE association still skips `WPAValidateRSNIE` | `rtmp_init.c:1416`, `ap.c:1082-1088`, `ap_cfg.c:20913-20916`, `ap_mgmt_assoc.c:634,1215-1226` |
| PMF required (`ieee80211w=2`) | Blocks the algorithm-1 same-BSS auth-frame delete for PMF-connected WPA3-PSK / WPA2-SHA256 clients in 7.6.7.3; protects deauth/disassoc in the normal case | **Does not stop class 1 or 2** (assoc path is not gated by PMF); does not stop class 6b (source has no PMF check), class 7, or class 8 | `ap_mgmt_auth.c:702-716`; `pmf.c:884-970`; `ap_data.c:3697-3766` |
| Disable WPA3/SAE, use WPA2-PSK | Removes classes 2 and 4 (SAE-specific) | **Class 1 remains and is easier on WPA2** (no client needed, message 1 is sent to anyone who associates); class 5 still applies to the group key | write-up §“On a WPA2 network it doesn't need a client at all”; `ap_sec.c:420-435` |
| WPA2-Enterprise (802.1X) | The zero-PMK 4-way has no PSK/SAE to abuse; class 1's PSK branch does not apply | Does not fix classes 6/7/8; adds RADIUS dependency; group-key issues may remain | `ap_mgmt_assoc.c:804-810` (1X branch sets `AS_AUTHENTICATION`, not `AS_INITPSK`) |
| Disable mesh / EasyMesh / MWDS / WDS | Removes the A4 role needed for class 6b | Does not fix class 6a, 7, 8, or the auth bypasses | `a4_conn.c:605-680`, `map.c:896-915`, `mwds.c:55`; fleet `MWDS` unset |
| Disable 802.11r/FT | Removes FT memory-safety surface (FT request, FT sub-elements, FT MIC) | Not one of the 8 classes | write-up memory-safety list |
| Segment WLAN into an untrusted zone; block AP management from WLAN; client isolation | Limits what a zero-key/forged session can reach (no LuCI/SSH, no management VLAN) | **Does not stop the auth bypass or the reboot DoS**; the attacker still gets an L2/L3 foothold in that zone | class 1/2 write-up shows DHCP lease and pings to the AP |
| `kernel.panic_on_oops=0` | Avoids the immediate reboot on a NULL deref | **Not recommended.** A kernel oops can leave locks/spinlocks held and corrupt state; it trades a clean reboot for an undefined kernel. Prefer a watchdog/auto-recovery and fix the driver | class 7a/7b |
| Migrate to mt76 (open source) | Removes the entire mt_wifi attack surface | MT7981/MT7986 mt76 support must be validated for the specific board; MT7992 Wi-Fi 7 may not be ready | advisory recommendation; separate product decision |

**Bottom line on mitigations:** the write-up demonstrated on 7.6.7.1 hardware that WPS off and PMF required still allowed class 1; the 7.6.7.3 source keeps the same `bWpsEnable` / RSN-skip logic, so do not assume the newer source fixes it. There is no configuration-only fix for classes 1, 2, 4, 5, 6, 7 or 8 on this build. WPS off and PMF required are still worth keeping, but they are not a barrier for class 1. Treat every WLAN on these APs as an untrusted L2 segment and plan a driver change or the patches above.

---

## 6. Read-only verification checklist (no exploit commands)

All commands below are read-only. Do not run PoCs, do not inject frames, do not put interfaces into monitor mode.

### 6.1 Confirm the build and driver version

```sh
cat /etc/openwrt_release
ubus call system board
dmesg | grep -iE 'AP Driver version|mt_wifi|MtWifi'
modinfo mt_wifi 2>/dev/null | head
strings /lib/modules/$(uname -r)/mt_wifi.ko 2>/dev/null | grep -m1 -E '^7\.6\.7\.3$'
```

Expected on the fleet: `AP Driver version-7.6.7.3`. If the module is built-in, use `dmesg`; the version string is in `rt_linux.h:158` and is printed at `rtmp_init.c:3035`.

### 6.2 Confirm the login model (in-kernel vs hostapd)

```sh
pgrep -a hostapd
uci show wireless | grep -E 'encryption|ieee80211w|wps|sae|owe'
```

For 7.6.7.3 mt_wifi APs, `hostapd` should not be managing the AP BSS (the driver does SAE/4-way in-kernel). If hostapd is running and owns the BSS, re-check which code path applies.

### 6.3 Confirm the WPS/PMF/OWE/mesh settings

```sh
uci show wireless | grep -i wps
uci show wireless | grep -i ieee80211w
uci show wireless | grep -iE 'owe|sae'
uci show wireless | grep -iE 'mesh|mesh_id|wds|map'
grep -E 'WscConfMode|AuthMode|PMFMFPC|PMFMFPR|WscV2' /etc/wireless/*/*.dat 2>/dev/null
```

Remember: WPS off / PMF required do **not** mitigate class 1. Record them for completeness, not as a control.

### 6.4 Look for evidence of the classes in logs

```sh
logread -k | grep -E 'build_owe_dh_ie|WPABuildPairMsg4|Kernel panic|Oops|Unable to handle'
logread | grep -Ei 'AP SETKEYS|4Way-MSG|WPS|SAE|AUTH - Bssid|moved to another|NOT_ROBUST'
cat /proc/sys/kernel/panic_on_oops
cat /proc/sys/kernel/panic
```

Unexpected `AP SETKEYS DONE ... AKMMap=WPA3PSK` for a station you do not recognize, repeated `4Way-MSG1 timeout` with `00:00:00:00:00:00`, or a `build_owe_dh_ie`/`WPABuildPairMsg4` panic are red flags. A reboot with no watchdog/sysupgrade reason is also worth correlating.

### 6.5 Inspect the station/lease tables

```sh
iwpriv ra0 show stainfo 2>/dev/null || iw dev wlan0 station dump
cat /tmp/dhcp.leases
```

Look for all-zero MAC entries, stations you cannot identify, or a lease that does not match a known client. Do not disconnect or probe stations.

### 6.6 Verify the image/config provenance (offline or read-only)

```sh
# On the build host / CI artifacts:
gh release download <tag> -R kaiwater/immortalwrt-mt798x-build -p manifest -p config.buildinfo
grep -E 'CONFIG_MTK_MT_WIFI_DRIVER_VERSION_7673=y|CONFIG_MTK_CFG80211_SUPPORT|CONFIG_MTK_WPA3_SUPPORT|CONFIG_MTK_OWE_SUPPORT|CONFIG_MTK_MWDS' config.buildinfo
```

Expected for the RAX/WR30U fleet: `7673=y`, `CFG80211_SUPPORT` not set, `WPA3/OWE/PMF/WSC=y`, `MWDS` not set.

Optional binary check (offline, not on the AP): extract `mt_wifi.ko` from the sysupgrade image with `binwalk`/`unsquashfs`, then disassemble `rx_802_3_data_frm_announce` and confirm it calls `RTMPCheckWPAframe` when `PortSecured != WPA_802_1X_PORT_SECURED`. This is the class-3 fix; source-level presence is already verified.

---

## 7. BE12 Pro / mt_wifi7 8.3.1.2 (separate assessment)

**Config:** `mt_wifi7` 8.3.1.2, `RT_CFG80211_SUPPORT` + `HOSTAPD_WPA3_SUPPORT` defined (`mk/config/config.mk:576,591`), `MAP_SUPPORT=y`, `MWDS=y`. This is a hostapd-login design, unlike the 7.6.7.3 fleet.

| # | 8.3.1.2 source finding | Status / caveat |
|---|---|---|
| 1 | Same WPS-IE `bWscCapable` / `WPAValidateRSNIE` skip (`common/fsm/ap_mgmt_assoc.c:735,1298-1310`); with cfg80211 the `#ifdef RT_CFG80211_SUPPORT` block even sets `bWscCapable = TRUE` unconditionally for a WPS IE | The in-kernel SAE handler is compiled out (`ap_mgmt_auth.c:1258` is `#if defined(DOT11_SAE_SUPPORT) && !defined(RT_CFG80211_SUPPORT)`), and the 4-way is expected to be hostapd-owned in this build, so the write-up's zero-PMK chain is expected **not** to apply. Verify hostapd ownership before relying on this. |
| 2 | The association-time SAE-cache checks (`common/fsm/ap_mgmt_assoc.c:747-787`) are under `#ifndef HOSTAPD_WPA3_SUPPORT`, so they are compiled out in the BE12 config | Expected not applicable. |
| 3 | PortSecured check present (`common/cmm_data.c:6050-6065`) | **Fixed** (same as 7.6.7.3). |
| 4 | Identical `RandomByte()` LFSR (`common/mlme.c:6275`) and zero-key `GenRandom()` (`common/security/cmm_wpa.c:1368`) | Primitives present, but SAE `rand`/`mask` are hostapd-generated in this build; WPA3 key recovery is expected not applicable. The generator is still used elsewhere (WPS/PMF/OWE). |
| 5 | GMK/GNonce generation would use `GenRandom()` if the driver owns the group key | With hostapd, group keys are expected from hostapd; verify. |
| 6a | **The 7.6.7.3 partial fix is missing:** the PMF flood check rejects FT/FILS but not `AUTH_MODE_KEY` (`common/fsm/ap_mgmt_auth.c:818-830`); cross-BSS/band delete remains (`:834-841`) | Same class of PMF-bypass disconnect remains; the 7.6.7.3 mitigation is not in 8.3.1.2. |
| 6b | A4 delete path present (`ap/ap_data.c:3910-3966`), gated by `IS_ENTRY_A4`; `MWDS=y` makes A4 more reachable | Present; assess if EasyMesh/MWDS is configured. |
| 7a | Same unguarded `build_owe_dh_ie()` (`common/security/wpa3/owe.c:351`) | Present in source; whether hostapd OWE reaches it needs a runtime test. |
| 7b | Supplicant-side msg3 path is compiled, but EAPOL is expected to be hostapd-owned in cfg80211 mode | Likely not applicable; verify. |
| 8 | Same raw-category robustness check (`common/security/pmf/pmf.c:1038`) and dispatcher masking | Present; the write-up's “trick” (driver handles the high-bit category itself) applies to this class of build. |

**Bottom line for BE12:** the highest-severity WPA2/WPA3 bypass classes are expected to be neutralized by hostapd, but this is a config/runtime property, not a source guarantee. The driver still has the class 3 fix, the class 6a regression, class 6b (with MWDS), class 7a, and class 8. Verify that hostapd is actually running and owns the BSS before treating BE12 as unaffected by classes 1/2/4.

---

## 8. Residual risk and recommendations

1. **Treat the 7.6.7.3 fleet as compromised-capable.** Class 1 is an unauthenticated network join that works with WPS off and PMF required. Do not rely on WPA3/PMF/WPS settings as a control. Put WLAN traffic in a dedicated untrusted zone; block AP management (LuCI, SSH, `ubus`, netifd) from WLAN; disable client-to-client where possible.
2. **Patch or replace.** The only complete fix is a driver change. If mt76 is viable for MT7981/MT7986, migrate. If not, carry the draft patches in §4.2 plus the design-level PMK/SAE changes in §4.3; do not ship class 1/2 as “mitigated” without the PMK gate.
3. **Prioritize class 7a/7b for availability.** A handful of unauthenticated frames can reboot an AP; if `panic_on_oops=1` (verify on the device) this is a 75-second outage on every band. Add the OWE NULL check and the msg3 role check first if uptime matters.
4. **Do not claim class 3 is fixed without a binary check.** The source is fixed and the fleet build compiles it, but the advisory's warning is about vendor firmware images. Extract the built module and confirm the `PortSecured` check, or test a pre-handshake plaintext frame in a lab.
5. **Re-audit the 47 further issues separately.** The advisory's memory-safety list is out of scope here; 7.6.7.3 fixes some (per the write-up) but at least CVE-2025-20711 (HT-control handler) is fixed only in 8.3.1.2, and the A-MSDU short sub-frame, FT request, GAS query overflow, neighbor-report long SSID, and beacon sub-element issues are not part of the 8 classes. A follow-up binary/fuzzing audit is warranted.

---

## Appendix A — Key source locations (7.6.7.3)

| Function / logic | File:line |
|---|---|
| `WPAValidateRSNIE` skip for WPS-capable station | `fsm/ap_mgmt_assoc.c:634` |
| WPS IE sets `bWscCapable` | `fsm/ap_mgmt_assoc.c:1215-1226` |
| `bWscCapable` persisted / RSN-less WPS gate | `fsm/ap_mgmt_assoc.c:2068`, `:2089-2092` |
| WPS acceptance branch (RSNIE_Len == 0) | `fsm/ap_mgmt_assoc.c:773-810` |
| `WpaState = AS_INITPSK` for PSK/SAE | `fsm/ap_mgmt_assoc.c:155-158`, `:802` |
| Real `AAddr/SAddr` + EAPOL-Start only when `!bWscCapable` | `fsm/ap_mgmt_assoc.c:3418-3438` |
| SAE cache accepted without SAE/PMKID | `fsm/ap_mgmt_assoc.c:645-665`, `:680-700` |
| AKM written before PMF validation | `security/cmm_wpa.c:3174-3182`, `:3196-3203` |
| EAPOL-Start 4-way trigger | `security/cmm_wpa.c:7414-7423` |
| `GenRandom()` / zero key | `security/cmm_wpa.c:1244-1278` |
| `WPABuildPairMsg1` GenRandom / SAE cache | `security/cmm_wpa.c:5173`, `:5262` |
| `AAddr/SAddr` only via `process_pmkid` | `security/cmm_sec.c:3683-3695` |
| `sae_get_pmk_cache` / removable purge | `security/sae.c:1523-1560`, `:392-418`, `:507` |
| `RandomByte()` LFSR | `common/mlme.c:6824-6847`; `include/mlme.h:73` |
| SAE rand/mask/scalar | `security/sae.c:2139-2186`, `:2604-2609` |
| GMK/GNonce adjacent | `ap/ap_sec.c:420-435` |
| Auth-frame PMF partial block / BSS delete | `fsm/ap_mgmt_auth.c:668-716`, `:722-741` |
| 4-address delete | `ap/ap_data.c:3697-3766`; `common/a4_conn.c:605-680` |
| `build_owe_dh_ie()` | `security/owe.c:349-378`; call `fsm/ap_mgmt_assoc.c:2906-2933` |
| EAPOL KeyAck dispatch / msg4 | `security/cmm_wpa.c:7557-7605`, `:5602-5680`, `:6664` |
| Zero MIC for undefined KeyDescVer | `security/cmm_wpa.c:4957-4989` |
| PMF raw-category classifier | `security/pmf.c:884-970` |
| Dispatcher masks category | `ap/ap_mlme.c:758-790`; `common/mlme.c:6684-6701` |
| Class 3 PortSecured check | `common/cmm_data.c:6741-6768` |
| `RTMPCheckWPAframe` (EAPOL only) | `security/cmm_wpa.c:1476-1545` |

## Appendix B — References

1. Mohammed al-Ramadany, “MediaTek mt_wifi AP driver: WPA2/WPA3 authentication bypass, SAE key recovery, pre-auth DoS, and more”, oss-security, 2026-12-12. <https://www.openwall.com/lists/oss-security/2026/12/12/5>
2. “SAEnguine: Wifi Auth Bypass (and more) on Mediatek Routers”, 2026-12-12. <https://subjective.work/blog/saenguine/en.html>
3. chasey-dev/immortalwrt-mt798x-rebase, branch `25.12`, commit `974dbf44`. <https://github.com/chasey-dev/immortalwrt-mt798x-rebase/tree/974dbf44040bc1cfab57611729da0f231f8e68ae/package/mtk/drivers/mt_wifi>
4. chasey patch `041-fix-cmm_data-header-translated-port-security.patch`. <https://github.com/chasey-dev/immortalwrt-mt798x-rebase/blob/974dbf44040bc1cfab57611729da0f231f8e68ae/package/mtk/drivers/mt_wifi/patches-7673/041-fix-cmm_data-header-translated-port-security.patch>
5. hanwckf/immortalwrt-mt798x, `dl/mt79xx_20250408-705eb4.tar.xz` (7.6.7.3 source used for cross-check). <https://github.com/hanwckf/immortalwrt-mt798x/blob/dae48ea84d63b9370e09d70f19a2eb885b849f56/dl/mt79xx_20250408-705eb4.tar.xz>
6. padavanonly/immortalwrt-mt798x-6.6 @ `44578d2`, 7.6.6.1 source copy used by the write-up. <https://github.com/padavanonly/immortalwrt-mt798x-6.6/tree/44578d2d3c18c9b39f385ddf9794ec6b94df2473/package/mtk/drivers/mt_wifi/src/mt_wifi/embedded>
7. padavanonly commit `32ea702cbb` (“fix unbounded ssid”). <https://github.com/padavanonly/immortalwrt-mt798x-6.6/commit/32ea702cbb>
8. chasey mt_wifi7 patches `011`, `012`, `019` (8.3.1.2 tree). <https://github.com/chasey-dev/immortalwrt-mt798x-rebase/tree/dca9468/package/mtk/drivers/mt_wifi7/patches>
9. CVE-2025-20674 (DEVCORE / Wei-Che Kao, Hexacon 2025), as cited by the write-up.
10. CVE-2023-32831 (WPS PIN / LFSR), CVE-2024-20137 (client disconnection), CVE-2025-20685, CVE-2025-20686, CVE-2025-20711 (as cited by the write-up).
