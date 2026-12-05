#!/usr/bin/env python3
"""One-shot Xiaomi QR login -> dump ALL account devices (tokens + details) to iCloud.

Saves:
  <out-dir>/mijia-account-YYYYMMDD-HHMMSS.json   full parsed list + raw response
  <out-dir>/mijia-account-YYYYMMDD-HHMMSS.txt    human-readable name/ip/mac/token/model

Also stores the login session in ~/.config/mijia-session.json (0600) so future
runs can skip the QR scan while the serviceToken is still valid.

Requires: requests + micloud (python-miio venv).
"""
import argparse
import json
import os
import time
import uuid

import requests

CALLBACK = "https://sts.api.io.mi.com/sts"
QS = "%3Fsid%3Dxiaomiio%26_json%3Dtrue"
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/120.0 Safari/537.36")


def jload(text):
    return json.loads(text.replace("&&&START&&&", ""))


def log(path, msg):
    line = f"{time.strftime('%H:%M:%S')} {msg}"
    print(line, flush=True)
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write(line + "\n")


def save_session(path, user_id, service_token, ssecurity, cuser_id, pass_token):
    data = {
        "user_id": user_id,
        "service_token": service_token,
        "ssecurity": ssecurity,
        "cuser_id": cuser_id,
        "pass_token": pass_token,
        "saved_at": int(time.time()),
    }
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
    os.chmod(path, 0o600)


def load_session(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


def qr_login(status_path, qr_path):
    s = requests.Session()
    s.headers.update({"User-Agent": UA})
    s.cookies.set("deviceId", str(uuid.uuid4()))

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
    r = s.get("https://account.xiaomi.com/longPolling/loginUrl", params=data, timeout=30)
    rd = jload(r.text)
    if "qr" not in rd or "lp" not in rd:
        log(status_path, "loginUrl failed: " + json.dumps(rd, ensure_ascii=False)[:300])
        return None
    qr_url, lp = rd["qr"], rd["lp"]
    timeout = int(rd.get("timeout", 300))
    img = s.get(qr_url, timeout=30).content
    with open(qr_path, "wb") as f:
        f.write(img)
    log(status_path, f"QR saved: {qr_path}, timeout={timeout}s")

    start = time.time()
    rd2 = None
    while time.time() - start < timeout:
        try:
            resp = s.get(lp, timeout=20)
        except requests.exceptions.Timeout:
            continue
        except Exception:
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
        log(status_path, "long-poll timed out")
        return None

    location = rd2.get("location")
    if not location:
        log(status_path, "no location in long-poll response")
        return None
    r3 = s.get(location, headers={"content-type": "application/x-www-form-urlencoded"}, timeout=30)
    service_token = r3.cookies.get("serviceToken") or s.cookies.get("serviceToken")
    if not service_token:
        log(status_path, "no serviceToken")
        return None
    log(status_path, "scan confirmed")
    return {
        "user_id": rd2.get("userId"),
        "ssecurity": rd2.get("ssecurity"),
        "cuser_id": rd2.get("cUserId"),
        "pass_token": rd2.get("passToken"),
        "service_token": service_token,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out-dir", default=os.path.expanduser(
        "~/Library/Mobile Documents/com~apple~CloudDocs/ap8220/mijia"))
    ap.add_argument("--session", default=os.path.expanduser("~/.config/mijia-session.json"))
    ap.add_argument("--qr-out", default="/tmp/miio-qr.png")
    ap.add_argument("--status", default="/tmp/mijia-dump.log")
    args = ap.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)
    log(args.status, "start")

    sess = load_session(args.session)
    creds = None
    if sess:
        creds = {
            "user_id": sess.get("user_id"),
            "service_token": sess.get("service_token"),
            "ssecurity": sess.get("ssecurity"),
            "cuser_id": sess.get("cuser_id"),
            "pass_token": sess.get("pass_token"),
        }
        log(args.status, "trying saved session")
    if not creds or not creds.get("service_token"):
        creds = qr_login(args.status, args.qr_out)
        if not creds:
            return 1
        save_session(args.session, creds["user_id"], creds["service_token"],
                     creds["ssecurity"], creds["cuser_id"], creds["pass_token"])

    from micloud import MiCloud
    mc = MiCloud(None, None)
    mc.user_id = creds["user_id"]
    mc.service_token = creds["service_token"]
    mc.ssecurity = creds["ssecurity"]
    mc.cuser_id = creds["cuser_id"]
    mc.pass_token = creds["pass_token"]
    mc.session = None

    raw = None
    try:
        raw = mc.get_devices(country="cn", raw=True)
        if isinstance(raw, (bytes, bytearray)):
            raw = raw.decode("utf-8", "replace")
    except Exception as exc:
        log(args.status, f"raw device_list failed: {exc}")
    try:
        devices = mc.get_devices(country="cn")
    except Exception as exc:
        log(args.status, f"device_list failed: {exc}")
        return 1
    if not devices:
        log(args.status, "device list empty")
        return 1

    stamp = time.strftime("%Y%m%d-%H%M%S")
    base = os.path.join(args.out_dir, f"mijia-account-{stamp}")
    payload = {
        "exported_at": time.strftime("%Y-%m-%d %H:%M:%S %z"),
        "user_id": creds["user_id"],
        "count": len(devices),
        "devices": devices,
        "raw": raw,
    }
    with open(base + ".txt", "w", encoding="utf-8") as f:
        f.write(f"# Xiaomi account devices, exported {payload['exported_at']}\n")
        f.write(f"# user_id: {creds['user_id']}  count: {len(devices)}\n\n")
        for d in devices:
            f.write(f"{d.get('name','')}\n")
            f.write(f"IP: {d.get('localip','')}\n")
            f.write(f"MAC: {d.get('mac','')}\n")
            f.write(f"Token: {d.get('token','')}\n")
            f.write(f"Model: {d.get('model','')}\n")
            f.write(f"DID: {d.get('did','')}\n")
            f.write("Region: cn\n\n")
    os.chmod(base + ".txt", 0o600)

    tmp = base + ".json.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2, default=str)
    os.replace(tmp, base + ".json")
    os.chmod(base + ".json", 0o600)

    log(args.status, f"archived {len(devices)} devices -> {base}.json / .txt")
    print(f"ARCHIVED count={len(devices)}")
    print(base + ".json")
    print(base + ".txt")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
