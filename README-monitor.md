# Akun 服务器报警

监控: ping不通/丢包/延迟翻倍/端口不通/到期前7-3-1天, 通过QQ机器人Akun主动发消息报警。
连续3次失败才报掉线, 恢复发恢复通知, 故障超1小时再提醒, 线路变差30分钟最多报一次。

## 重要: 探测点位置
ping从运行本程序的机器发出。测国内线路就必须在国内机器/家里路由器上跑;
跑在国外服务器上只能测国外到目标的连通性。

## 安装(一条命令)
```bash
mkdir -p /opt/akun-monitor && cd /opt/akun-monitor && curl -fsSL https://raw.githubusercontent.com/3-akun/Shadowrocket-ADBlock-Rules-Forever/release/akun-monitor.py -o akun-monitor.py && curl -fsSL https://raw.githubusercontent.com/3-akun/Shadowrocket-ADBlock-Rules-Forever/release/servers.example.json -o servers.json && echo OK
```
然后改 servers.json 填自己的服务器(名字/IP/面板端口/到期日)。

## 配置QQ(环境变量, 不要写进代码)
QQ_APPID=机器人AppID QQ_SECRET=机器人AppSecret QQ_OPENID=你的openid
QQ里要打开机器人的「允许主动发送」开关, 否则主动消息发不出去。

## 测试
```bash
QQ_APPID=... QQ_SECRET=... QQ_OPENID=... python3 akun-monitor.py --test
```

## 常驻运行(systemd)
```bash
cat > /etc/systemd/system/akun-monitor.service <<'EOF'
[Unit]
Description=Akun Monitor
After=network.target
[Service]
WorkingDirectory=/opt/akun-monitor
EnvironmentFile=/opt/akun-monitor/qq.env
ExecStart=/usr/bin/python3 /opt/akun-monitor/akun-monitor.py
Restart=on-failure
[Install]
WantedBy=multi-user.target
EOF
# qq.env 内容三行: QQ_APPID= / QQ_SECRET= / QQ_OPENID= , chmod 600
systemctl daemon-reload && systemctl enable --now akun-monitor
```
