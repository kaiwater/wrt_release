# Patches produced by the ChatGPT session (2026-12-13)

Source conversation: <https://chatgpt.com/c/6b1da43b-a4f0-83e8-8980-c24d4a944d20>
("核实审计并评估行动"), read on 2026-12-13. Extraction of the whole discussion:
`docs/issues/2026-12-13-mtwifi-saenguine-gpt-discussion.md`.

Everything here is **read from that conversation, not authored or endorsed by
the audit**. Only one concrete patch file was attached to the conversation; the
other five "9005-9011" items were left as a TODO list with no code.

| File | Class | Target | Status |
|---|---|---|---|
| `class4-5-9004-mtwifi-use-kernel-csprng-refresh.patch` | 4 + 5 (SAE RNG, GMK/GNonce) | `mt_wifi/embedded/common/mlme.c` (`RandomByte`), `mt_wifi/embedded/security/cmm_wpa.c` (`GenRandom`) | mitigation only; same C result as our `9004` |

## class4-5-9004-mtwifi-use-kernel-csprng-refresh.patch

* SHA-256: `42802be3f2865757e4892710c8bb8aa09f5c1f796a2644661e9663c483d81c53`
* Size: 1799 bytes
* Download origin: ChatGPT library `libfile_db6793cf5f648191b57f3ae1a75a2931`
  (`https://chatgpt.com/library?file_id=libfile_db6793cf5f648191b57f3ae1a75a2931`).

GPT's claim in the conversation was that the original `9001..9004` drafts fail
`GNU patch 2.8` (`fuzz=0`) and that this regenerated file fixes that.

Independent check done while extracting (throw-away extract of
`mt79xx_20250408-705eb4.tar.xz`, no build, no repo change):

```
patch -p1 --dry-run --fuzz=0 < .../class4-5-9004-...refresh.patch   -> exit 0
patch -p1 --dry-run --fuzz=0 < .../9004-mtwifi-use-kernel-csprng.patch -> exit 0
diff -r (tree after ours) (tree after refresh)                      -> identical
```

So on this machine (Apple `patch 2.0-12u11`, which is what `/usr/bin/patch` is)
**both** apply with `fuzz=0`, and both produce byte-identical `mlme.c` /
`cmm_wpa.c`. GNU patch 2.8 is not installed here, so the reported 2.8 failure
could not be reproduced. The only real difference is hunk-header context: the
refresh keeps the `RandomByte` doc comment and spells the `GenRandom(` line.

Practical takeaway: the refresh is a cosmetic/context refresh, not a new fix.
Keep it if you want the OpenWrt-style hunk headers that include the function
name; it does not change behaviour.
