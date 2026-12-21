#!/usr/bin/env bash
# Hy2 管理菜单: 列出节点 / 停止 / 启动 / 重启 / 改密码 / 查看链接
set -u
list_nodes(){
  echo "=== Hy2 节点 ==="
  i=1
  for cfg in /etc/hysteria/config.yaml /etc/hysteria/node*.yaml; do
    [ -f "$cfg" ] || continue
    port=$(grep -E '^[[:space:]]*listen:' "$cfg" | head -1 | grep -oE '[0-9]+' | tail -1)
    svc="hysteria-server"; [ "$cfg" != "/etc/hysteria/config.yaml" ] && svc="hysteria-$(basename "$cfg" .yaml)"
    state=$(systemctl is-active "$svc" 2>/dev/null || echo unknown)
    echo "$i) $svc  端口:$port  状态:$state  配置:$cfg"
    eval "CFG_$i=$cfg"; eval "SVC_$i=$svc"; eval "PORT_$i=$port"; i=$((i+1))
  done
  TOTAL=$((i-1))
}
while true; do
  list_nodes
  [ "$TOTAL" -eq 0 ] && { echo "没找到 Hy2 配置"; exit 1; }
  read -rp "选节点编号 (q退出): " n; [ "$n" = q ] && exit 0
  cfg=$(eval echo \$CFG_$n); svc=$(eval echo \$SVC_$n); port=$(eval echo \$PORT_$n)
  echo "--- $svc 端口 $port ---"
  echo "1) 停止运行"; echo "2) 启动"; echo "3) 重启"; echo "4) 修改密码(随机)"; echo "5) 查看 v2rayN 链接"; echo "0) 返回"
  read -rp "选操作: " op
  case "$op" in
    1) systemctl stop "$svc" && echo "已停止 $svc";;
    2) systemctl start "$svc" && echo "已启动 $svc";;
    3) systemctl restart "$svc" && echo "已重启 $svc";;
    4) cp "$cfg" "$cfg.bak-$(date +%s)"; pass=$(cat /proc/sys/kernel/random/uuid);
       python3 - "$cfg" "$pass" <<'PY'
import re,sys
p,pw=sys.argv[1:]; s=open(p).read(); s,n=re.subn(r'(?m)^(\s*password:\s*).*$',r'\g<1>'+pw,s,count=1)
assert n==1; open(p,'w').write(s)
PY
       systemctl restart "$svc" && echo "密码已改并重启, 新链接在服务器终端查看选项5";;
    5) pass=$(grep -E '^[[:space:]]*password:' "$cfg" | head -1 | sed 's/.*password:[[:space:]]*//'); ip=$(curl -fsS4 --max-time 5 https://api.ipify.org || hostname -I | awk '{print $1}');
       echo "hysteria2://${pass}@${ip}:${port}/?security=tls&sni=www.bing.com&insecure=1#${svc}";;
    0) ;;
    *) echo "无效选项";;
  esac
  echo
done
