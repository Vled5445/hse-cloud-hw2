#!/bin/bash
set -euo pipefail
if [[ -f ./env.sh ]]; then source ./env.sh; fi
terraform plan -var=backend_count=3 -out=scale.tfplan -no-color >scale.log
grep -E 'will be|Plan:' scale.log
grep -q 'Plan: 1 to add, 1 to change, 0 to destroy' scale.log || exit 1
terraform apply scale.tfplan
python3 audit.py save
python3 inventory.py
ansible-playbook -i inventory.yml site.yml --limit app3,nginx
