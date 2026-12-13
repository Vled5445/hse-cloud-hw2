#!/bin/bash
set -euo pipefail
jump(){ local host=$1; shift; ssh -F ssh.conf -J hw2-jump "ubuntu@10.72.1.$host" "$@"; }
send(){
 echo "20 POST http://$(cat lb)/write_log  b=$1"
 python3 - "$1" <<'PY'
import concurrent.futures,collections,urllib.request,json,sys
url='http://'+open('lb').read().strip()+'/write_log'
def post(i):
    req=urllib.request.Request(url,json.dumps(dict(a=i,b=sys.argv[1])).encode(),{'Content-Type':'application/json'})
    with urllib.request.urlopen(req,timeout=15) as response:
        return response.status,response.read().decode().strip()
with concurrent.futures.ThreadPoolExecutor(5) as pool:
    print(collections.Counter(pool.map(post,range(20))))
PY
}
case "$1" in
deploy) python3 inventory.py; ansible-playbook -i inventory.yml site.yml ;;
write) send "demo-$(date +%s)"; sleep 3 ;;
logs) for n in 20 21; do echo "10.72.1.$n"; jump "$n" 'hostname; sudo journalctl -u logbroker -n 100 --no-pager -o cat | grep -E "POST|INSERT" | tail -12'; done
jump 10 'sudo docker exec clickhouse-server clickhouse-client -q "SELECT b,count(),uniqExact(a) FROM default.kek GROUP BY b"' ;;
recover)
tag="restart-$(date +%s)"
trap 'jump 10 "sudo docker start clickhouse-server"' EXIT
echo "Stopping ClickHouse"
jump 10 "sudo docker stop clickhouse-server"
send "$tag"
sleep 3
old=$(jump 20 'cat /proc/sys/kernel/random/boot_id')
echo "Boot ID before reboot: $old"
jump 20 'sudo ls -l /var/lib/logbroker/; sudo reboot' || true
jump 21 'sudo ls -l /var/lib/logbroker/; sudo systemctl restart logbroker'
for i in {1..25}; do
 sleep 3
 new=$(jump 20 'systemctl is-active --quiet logbroker && cat /proc/sys/kernel/random/boot_id' 2>/dev/null || true)
 if [[ -n "$new" && "$old" != "$new" ]]; then break; fi
done
[[ -n "$new" && "$old" != "$new" ]]
echo "Boot ID after reboot: $new"
jump 20 'sudo ls -l /var/lib/logbroker/'
jump 10 "sudo docker start clickhouse-server"
trap - EXIT
for i in {1..10}; do
 sleep 3
 rows=$(jump 10 "sudo docker exec clickhouse-server clickhouse-client -q \"SELECT uniqExact(a) FROM default.kek WHERE b='$tag'\"" || true)
 echo "$tag: $rows / 20 unique rows in ClickHouse"
 [[ "$rows" == 20 ]] && exit 0
done
exit 1 ;;
watch) while true; do curl -sS --max-time 5 -w ' %{http_code}\n' "http://$(cat lb)/healthcheck" || true; sleep 1; done ;;
*) exit 2 ;;
esac
