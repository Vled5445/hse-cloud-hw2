import json, subprocess, pathlib, sys
file=pathlib.Path("resource-ids.log")
if sys.argv[1]=="save":
    state=json.loads(subprocess.check_output(["terraform","show","-json"]))
    items=state["values"]["root_module"]["resources"]
    ids=set()
    for r in items:
        if r["mode"]!="managed": continue
        v=r["values"]
        assert v["name"].startswith("hw2-")
        ids.add(v["id"])
        if r["type"]=="yandex_compute_instance":
            ids.add(v["boot_disk"][0]["disk_id"])
            ip=v["network_interface"][0].get("nat_ip_address")
            if ip: ids.add(ip)
    file.write_text(json.dumps(sorted(ids)))
else:
    ids=json.loads(file.read_text())
    for kind in ("compute instance","compute disk","vpc address","vpc subnet","vpc network","vpc security-group","vpc route-table"):
        data=subprocess.check_output(["yc",*kind.split(),"list","--folder-id",subprocess.check_output(["yc","config","get","folder-id"],text=True).strip(),"--format","json"]).decode()
        count=sum(any(key in json.dumps(row) for key in ids) or row.get("name","").startswith("hw2-") for row in json.loads(data))
        print(kind,count)
        if count: sys.exit(1)
