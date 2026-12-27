#!/usr/bin/env python3
"""Akun 服务器报警: ping丢包/延迟/端口/到期 -> QQ机器人主动消息.
配置 servers.json: [{"name":"美国1","host":"1.2.3.4","port":48212,"expires":"2027-01-07"}]
环境变量: QQ_APPID QQ_SECRET QQ_OPENID
用法: akun-monitor.py [--config servers.json] [--state state.json] [--test] [--once]
默认循环每60秒检测; --once 只跑一轮(cron用).
"""
import argparse, json, os, re, socket, subprocess, sys, time, urllib.request
from datetime import date, datetime

def ping(host, count=5):
    try:
        out = subprocess.run(["ping","-c",str(count),"-W","2",host],
                             capture_output=True, text=True, timeout=30).stdout
    except Exception:
        return 100.0, None
    m = re.search(r"(\d+(?:\.\d+)?)% packet loss", out)
    loss = float(m.group(1)) if m else 100.0
    m = re.search(r"= [\d.]+/([\d.]+)/", out)
    return loss, (float(m.group(1)) if m else None)

def tcp_ok(host, port, timeout=5):
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False

_token = {"v": None, "exp": 0}
def qq_send(text):
    appid, secret, openid = (os.environ.get(k) for k in ("QQ_APPID","QQ_SECRET","QQ_OPENID"))
    if not all((appid, secret, openid)):
        print("QQ env missing, alert only printed:", text); return False
    if time.time() > _token["exp"] - 60:
        req = urllib.request.Request("https://bots.qq.com/app/getAppAccessToken",
            data=json.dumps({"appId": appid, "clientSecret": secret}).encode(),
            headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=15) as r:
            d = json.load(r)
        _token["v"] = d["access_token"]; _token["exp"] = time.time() + int(d.get("expires_in", 7200))
    req = urllib.request.Request(f"https://api.sgroup.qq.com/v2/users/{openid}/messages",
        data=json.dumps({"content": text, "msg_type": 0}).encode(),
        headers={"Content-Type": "application/json",
                 "Authorization": f"QQBot {_token['v']}"})
    with urllib.request.urlopen(req, timeout=15) as r:
        print("QQ sent:", r.status)
    return True

def check(srv, st):
    """返回报警文本或None; st为该服务器状态dict(原地更新)."""
    name, host = srv["name"], srv["host"]
    loss, avg = ping(host)
    port = srv.get("port")
    port_ok = tcp_ok(host, port) if port else True
    bad = loss >= 60 or not port_ok
    warn = (not bad) and (loss >= 20 or (avg and avg > srv.get("latency_ms", 300)))
    now = time.time(); msgs = []
    if bad:
        st["fail"] = st.get("fail", 0) + 1
        if st["fail"] >= 3 and not st.get("down_since"):
            st["down_since"] = now
            why = f"ping丢包{loss:.0f}%" if loss >= 60 else f"端口{port}不通(ping丢包{loss:.0f}%)"
            msgs.append(f"🔴【{name}】掉线 {why} {host}")
        elif st.get("down_since") and now - st.get("last_remind", st["down_since"]) > 3600:
            st["last_remind"] = now
            msgs.append(f"🔴【{name}】仍未恢复,已断{int((now-st['down_since'])/60)}分钟 {host}")
    else:
        if st.get("down_since"):
            msgs.append(f"🟢【{name}】已恢复,断了{int((now-st['down_since'])/60)}分钟,丢包{loss:.0f}% 延迟{avg}ms")
        st["fail"] = 0; st["down_since"] = None; st["last_remind"] = None
        if warn and now - st.get("last_warn", 0) > 1800:
            st["last_warn"] = now
            msgs.append(f"🟡【{name}】线路变差 丢包{loss:.0f}% 延迟{avg}ms {host}")
    exp = srv.get("expires")
    if exp:
        days = (date.fromisoformat(exp) - date.today()).days
        if days in (7, 3, 1, 0) and st.get("exp_notified") != f"{exp}:{days}":
            st["exp_notified"] = f"{exp}:{days}"
            msgs.append(f"⏰【{name}】服务器{'今天到期' if days==0 else f'{days}天后到期'}({exp})记得续费")
    print(f"{datetime.now():%H:%M:%S} {name} loss={loss:.0f}% avg={avg} port_ok={port_ok}")
    return msgs

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", default="servers.json")
    ap.add_argument("--state", default="state.json")
    ap.add_argument("--interval", type=int, default=60)
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--test", action="store_true", help="发一条QQ测试消息后退出")
    a = ap.parse_args()
    if a.test:
        qq_send("✅ Akun报警测试:QQ主动消息通了"); return
    servers = json.load(open(a.config, encoding="utf-8"))
    state = json.load(open(a.state)) if os.path.exists(a.state) else {}
    while True:
        for srv in servers:
            st = state.setdefault(srv["name"], {})
            try:
                for m in check(srv, st):
                    try: qq_send(m)
                    except Exception as e: print("QQ send failed:", e)
            except Exception as e:
                print(srv["name"], "check error:", e)
        json.dump(state, open(a.state, "w"))
        if a.once: break
        time.sleep(a.interval)

if __name__ == "__main__":
    main()
