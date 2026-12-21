#!/usr/bin/env bash
# hy2-add4 v2: 第一条 Hysteria2 不动, 自动再加 4 条, 生成 v2rayN 可粘贴链接。
# 可重复运行: 已有 node2-5 时复用原端口/密码, 不轮换、不覆盖; 跳跃段避开已有 NAT 规则。
# 链接只存 /root/hy/v2rayn-links.txt (600), 终端不打印密码。
set -euo pipefail
fail() { echo "FAIL $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "请用 root 运行, 未改动"
for c in python3 iptables systemctl ss curl; do command -v "$c" >/dev/null || fail "缺少 $c, 未改动"; done
CFG=/etc/hysteria/config.yaml
[ -f "$CFG" ] || fail "$CFG 不存在, 先装好第一条"
BIN=$(command -v hysteria || true); [ -n "$BIN" ] && [ -x "$BIN" ] || BIN=/usr/local/bin/hysteria
[ -x "$BIN" ] || fail "找不到 hysteria 程序, 未改动"
parse_port() { sed -n 's/^[[:space:]]*listen:[[:space:]]*//p' "$1" | head -1 | grep -oE '[0-9]+' | tail -1; }
parse_pass() { sed -n 's/^[[:space:]]*password:[[:space:]]*//p' "$1" | head -1 | tr -d "\"' \r"; }
BASE=$(parse_port "$CFG"); [ -n "$BASE" ] || fail "第一条配置里读不到 listen 端口"
[ -n "$(parse_pass "$CFG")" ] || fail "第一条配置里读不到 password 字段, 不敢复制生成"
IP=$(curl -fsS4 --max-time 8 https://api.ipify.org || true)
echo "$IP" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || fail "拿不到公网 IPv4, 未改动"
SNI=${HY2_SNI:-www.bing.com}

declare -A PORT PASS CHANGED
for i in 2 3 4 5; do
  out=/etc/hysteria/node${i}.yaml
  if [ -f "$out" ]; then
    PORT[$i]=$(parse_port "$out"); PASS[$i]=$(parse_pass "$out"); CHANGED[$i]=0
    [ -n "${PORT[$i]}" ] && [ -n "${PASS[$i]}" ] || fail "已有 $out 但端口/密码读不全, 不覆盖, 先人工看"
  else
    PORT[$i]=$((BASE + i - 1)); PASS[$i]=$(cat /proc/sys/kernel/random/uuid); CHANGED[$i]=1
    if ss -lun | awk '{print $4}' | grep -Eq "[:.]${PORT[$i]}$"; then fail "端口 ${PORT[$i]} 已被占用, 未改动"; fi
  fi
  [ "${PORT[$i]}" != "$BASE" ] || fail "node${i} 端口和第一条重了"
done
[ "$(printf '%s\n' "${PORT[@]}" | sort -u | wc -l)" = 4 ] || fail "node2-5 端口有重复, 未改动"

# 选跳跃段: 已有指向本节点的有效规则就复用; 否则找不与任何已有 NAT 段重叠的 1000 段。
HOPS=$(python3 - "$BASE" "${PORT[2]}" "${PORT[3]}" "${PORT[4]}" "${PORT[5]}" <<'PY'
import re, subprocess, sys
base = int(sys.argv[1]); ports = [int(x) for x in sys.argv[2:]]
out = subprocess.run(["iptables","-t","nat","-S","PREROUTING"],capture_output=True,text=True).stdout
rules = []
for line in out.splitlines():
    m = re.search(r"--dport (\d+)(?::(\d+))?", line)
    t = re.search(r"--to-(?:ports|destination) :?(\d+)", line)
    if m:
        lo = int(m.group(1)); hi = int(m.group(2) or lo)
        rules.append((lo, hi, int(t.group(1)) if t else None))
chosen = []
for idx, port in enumerate(ports, start=2):
    reuse = None
    for pos, (lo, hi, target) in enumerate(rules):
        if target == port and hi - lo >= 99:
            earlier_bad = any(t2 != port and lo <= hi2 and lo2 <= hi for lo2, hi2, t2 in rules[:pos])
            if not earlier_bad and all(hi < c[0] or lo > c[1] for c in chosen):
                reuse = (lo, hi); break
    if reuse:
        chosen.append(reuse); print(idx, reuse[0], reuse[1]); continue
    found = None
    for lo in range(41000, 64001, 1000):
        hi = lo + 999
        if any(lo <= p <= hi for p in [base] + ports): continue
        if any(lo <= hi2 and lo2 <= hi for lo2, hi2, _ in rules): continue
        if any(lo <= c[1] and c[0] <= hi for c in chosen): continue
        found = (lo, hi); break
    if not found: sys.exit("no free hop range")
    chosen.append(found); print(idx, found[0], found[1])
PY
) || fail "选不到不冲突的跳跃段, 未改动"
declare -A HS HE
while read -r i hs he; do HS[$i]=$hs; HE[$i]=$he; done <<< "$HOPS"
for i in 2 3 4 5; do [ -n "${HS[$i]:-}" ] || fail "跳跃段计算不完整, 未改动"; done

mkdir -p /root/hy
for i in 2 3 4 5; do
  out=/etc/hysteria/node${i}.yaml
  if [ "${CHANGED[$i]}" = 1 ]; then
    cp "$CFG" "$out"; chmod 600 "$out"
    python3 - "$out" "${PORT[$i]}" "${PASS[$i]}" <<'PY'
import re, sys
p, port, pw = sys.argv[1:]
s = open(p).read()
s, n = re.subn(r'(?m)^(\s*listen:\s*).*$', r'\g<1>:' + port, s, count=1)
if n != 1: raise SystemExit('listen replace failed')
s, n = re.subn(r'(?m)^(\s*password:\s*).*$', r'\g<1>' + pw, s, count=1)
if n != 1: raise SystemExit('password replace failed')
open(p, 'w').write(s)
PY
  fi
  svc=/etc/systemd/system/hysteria-node${i}.service; tmp=$(mktemp)
  cat > "$tmp" <<EOF
[Unit]
Description=Hysteria2 Node ${i}
After=network.target
[Service]
ExecStart=${BIN} server -c ${out}
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
  if ! cmp -s "$tmp" "$svc" 2>/dev/null; then mv "$tmp" "$svc"; CHANGED[$i]=1; else rm -f "$tmp"; fi
done

RULES=/usr/local/bin/hy2-hop-rules.sh
{ echo '#!/usr/bin/env bash'; echo 'set -e'
  for i in 2 3 4 5; do
    echo "iptables -t nat -C PREROUTING -p udp --dport ${HS[$i]}:${HE[$i]} -j REDIRECT --to-ports ${PORT[$i]} 2>/dev/null || iptables -t nat -A PREROUTING -p udp --dport ${HS[$i]}:${HE[$i]} -j REDIRECT --to-ports ${PORT[$i]}"
  done
} > "$RULES"; chmod +x "$RULES"
cat > /etc/systemd/system/hy2-hop-rules.service <<'EOF'
[Unit]
Description=Hysteria2 port hop rules
After=network.target
[Service]
Type=oneshot
ExecStart=/usr/local/bin/hy2-hop-rules.sh
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
EOF
bash "$RULES"
systemctl daemon-reload
systemctl enable hy2-hop-rules >/dev/null
for i in 2 3 4 5; do
  systemctl enable "hysteria-node${i}" >/dev/null
  if [ "${CHANGED[$i]}" = 1 ] || ! systemctl is-active --quiet "hysteria-node${i}"; then
    systemctl restart "hysteria-node${i}"
  fi
done
for i in 2 3 4 5; do
  ok=0
  for _ in 1 2 3 4 5; do
    if systemctl is-active --quiet "hysteria-node${i}" && ss -lun | awk '{print $4}' | grep -Eq "[:.]${PORT[$i]}$"; then ok=1; break; fi
    sleep 1
  done
  [ "$ok" = 1 ] || fail "hysteria-node${i} 没起来, 看 journalctl -u hysteria-node${i} -n 30"
  echo "node${i} active port=${PORT[$i]} hop=${HS[$i]}-${HE[$i]}"
done
OUT=/root/hy/v2rayn-links.txt; : > "$OUT"; chmod 600 "$OUT"
for i in 2 3 4 5; do
  echo "hysteria2://${PASS[$i]}@${IP}:${PORT[$i]}/?security=tls&sni=${SNI}&insecure=1&mport=${HS[$i]}-${HE[$i]}#Hysteria2-node${i}" >> "$OUT"
done
echo "SUCCESS 4条已就绪, 第一条未动。云安全组放行 UDP: ${PORT[2]}-${PORT[5]} 和 ${HS[2]}-${HE[2]}, ${HS[3]}-${HE[3]}, ${HS[4]}-${HE[4]}, ${HS[5]}-${HE[5]}"
echo "链接在服务器上自己看: cat $OUT (不要贴回聊天)"
