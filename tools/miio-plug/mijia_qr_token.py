#!/usr/bin/env python3
"""One-shot Xiaomi QR login -> cloud device list -> plug token.

Scans a QR (Mi Home / Xiaomi Account scanner), then prints the local miIO token
of the device matching --mac (and optionally --model).

Outputs:
  --qr-out     QR image (PNG)
  --status     progress log
  --token-out  device token (one line) on success

Requires: requests + micloud (python-miio venv).
"""
import argparse
import json
import time
import uuid

import requests

CALLBACK = "https://sts.api.io.mi.com/sts"
QS = "%3Fsid%3Dxiaomiio%26_json%3Dtrue"
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/120.0 Safari/537.36")


def jload(text):
    return json.loads(text.replace("&&&START&&&", ""))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mac", default="", help="device MAC to pick (recommended)")
    ap.add_argument("--model", default="chuangmi.plug.m3")
    ap.add_argument("--qr-out", default="/tmp/miio-qr.png")
    ap.add_argument("--token-out", default="/tmp/miio-plug-token.txt")
    ap.add_argument("--status", default="/tmp/miio-qr.log")
    ap.add_argument("--timeout", type=int, default=300)
    args = ap.parse_args()

    def log(msg):
        line = f"{time.strftime('%H:%M:%S')} {msg}"
        print(line, flush=True)
        with open(args.status, "a", encoding="utf-8") as f:
            f.write(line + "\n")

    s = requests.Session()
    s.headers.update({"User-Agent": UA})
    s.cookies.set("deviceId", str(uuid.uuid4()))  # some endpoints require it

    data = {
        "_qrsize": "480",
        "qs": QS,
        "callback": CALLBACK,
        "_hasLogo": "false",
        "sid": "xiaomiio",
        "serviceParam": "",
        "_locale": "zh_CN",
        "_dc": str(int(time.time() * 1000)),
    }
    try:
        r = s.get("https://account.xiaomi.com/longPolling/loginUrl",
                  params=data, timeout=30)
        rd = jload(r.text)
    except Exception as exc:
        log(f"loginUrl request failed: {exc}")
        return 1

    if "qr" not in rd or "lp" not in rd:
        log("loginUrl response missing qr/lp: "
            + json.dumps(rd, ensure_ascii=False)[:400])
        return 1

    qr_url = rd["qr"]
    lp = rd["lp"]
    timeout = int(rd.get("timeout", args.timeout))

    try:
        img = s.get(qr_url, timeout=30).content
        with open(args.qr_out, "wb") as f:
            f.write(img)
    except Exception as exc:
        log(f"QR download failed: {exc}")
        return 1
    log(f"QR saved: {args.qr_out} ({len(img)} bytes), timeout={timeout}s")
    log(f"QR url: {qr_url}")

    start = time.time()
    rd2 = None
    while time.time() - start < timeout:
        try:
            resp = s.get(lp, timeout=20)
        except requests.exceptions.Timeout:
            continue
        except Exception as exc:
            log(f"long-poll error: {exc}")
            time.sleep(2)
            continue
        if resp.status_code != 200 or not resp.text.strip():
            continue
        try:
            cand = jload(resp.text)
        except Exception:
            continue
        if cand.get("ssecurity") or cand.get("location"):
            rd2 = cand
            break

    if not rd2:
        log("long-poll timed out / no login")
        return 1

    user_id = rd2.get("userId")
    ssecurity = rd2.get("ssecurity")
    cuser_id = rd2.get("cUserId")
    pass_token = rd2.get("passToken")
    location = rd2.get("location")
    log(f"scan confirmed: userId={user_id} cUserId={cuser_id}")

    if not location:
        log("no location in long-poll response")
        return 1

    try:
        r3 = s.get(location,
                   headers={"content-type": "application/x-www-form-urlencoded"},
                   timeout=30)
    except Exception as exc:
        log(f"serviceToken fetch failed: {exc}")
        return 1
    service_token = r3.cookies.get("serviceToken") or s.cookies.get("serviceToken")
    if not service_token:
        log(f"no serviceToken cookie (status={r3.status_code})")
        return 1
    log("serviceToken acquired")

    try:
        from micloud import MiCloud
    except Exception as exc:
        log(f"micloud import failed: {exc}")
        return 1

    mc = MiCloud(None, None)
    mc.user_id = user_id
    mc.service_token = service_token
    mc.ssecurity = ssecurity
    mc.cuser_id = cuser_id
    mc.pass_token = pass_token
    mc.session = None

    try:
        devices = mc.get_devices(country="cn")
    except Exception as exc:
        log(f"device_list failed: {exc}")
        return 1

    if not devices:
        log("device list empty")
        return 1

    mac = args.mac.lower()
    model = (args.model or "").lower()
    hit = None
    for d in devices:
        dmac = str(d.get("mac", "")).lower()
        if mac and dmac == mac:
            hit = d
            break
        if not mac and model and str(d.get("model", "")).lower() == model:
            hit = d
            break

    if not hit:
        log(f"target not found ({len(devices)} devices); pass --mac. candidates:")
        for d in devices:
            if not model or str(d.get("model", "")).lower() == model:
                log(f"  {d.get('name')} | {d.get('model')} | {d.get('mac')} | did={d.get('did')}")
        return 1

    tok = hit.get("token") or ""
    log(f"FOUND: name={hit.get('name')} model={hit.get('model')} "
        f"did={hit.get('did')} mac={hit.get('mac')}")
    with open(args.token_out, "w", encoding="utf-8") as f:
        f.write(tok + "\n")
    log(f"token written to {args.token_out} (len={len(tok)})")
    print("TOKEN=" + tok)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
