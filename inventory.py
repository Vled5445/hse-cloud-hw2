import json,subprocess,pathlib
hosts=json.loads(subprocess.check_output(["terraform","output","-json","nodes"]))
assert {k for k,v in hosts.items() if v["public"]}=={"nat","nginx"}
base=pathlib.Path.cwd()
cfg=f"""Host hw2-jump
 HostName {hosts['nat']['public']}
 ControlMaster auto
 ControlPath ~/.ssh/hw2-%C
 ControlPersist 5m
Host hw2-* 10.72.1.* 10.72.0.11
 User ubuntu
 IdentityFile "{base}/hw2key"
 IdentitiesOnly yes
 UserKnownHostsFile "{base}/known-{hosts["nat"]["public"]}"
 StrictHostKeyChecking accept-new
 ConnectTimeout 25
"""
(base/"ssh.conf").write_text(cfg)
inv={"all":{"vars":{"ansible_user":"ubuntu","ansible_ssh_common_args":f"-F {base}/ssh.conf -J hw2-jump","ansible_python_interpreter":"/usr/bin/python3"},"children":{}}}
for group in ["apps","nginx","db"]:
    inv["all"]["children"][group]={"hosts":{k:{"ansible_host":v["ip"]} for k,v in hosts.items() if k==group or group=="apps" and k.startswith("app")}}
(base/"inventory.yml").write_text(json.dumps(inv,indent=2))
(base/"lb").write_text(hosts["nginx"]["public"])
for k,v in hosts.items(): print(k,v["ip"],v["public"] or "-")

