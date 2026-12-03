#!/usr/bin/env bash
set -euo pipefail
# Jenkins supplies credentials through environment variables, never command arguments.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TF_DIR="$ROOT/infra/terraform"
GENERATED="$TF_DIR/.generated"
mkdir -p "$GENERATED"
chmod 700 "$GENERATED"
export TF_IN_AUTOMATION=true TF_INPUT=false
export AWS_DEFAULT_REGION=ap-southeast-2 AWS_REGION=ap-southeast-2

case "${1:-}" in
  plan)
    : "${AWS_ACCOUNT_ID:?Enter the expected AWS account ID in Build with Parameters}"
    : "${TF_STATE_BUCKET:?Enter your Terraform state bucket name}"
    : "${SSH_KEY:?Bind the Jenkins aws-ssh-key credential}"
    : "${FRONTEND_IMAGE:?Set the frontend image}"
    : "${BACKEND_IMAGE:?Set the backend image}"
    for tool in terraform ansible-playbook aws python3 ssh-keygen curl; do
      command -v "$tool" >/dev/null || { echo "Missing tool on Jenkins agent: $tool"; exit 1; }
    done
    terraform version
    ansible-playbook --version
    ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
    if [[ "$ACCOUNT" != "$AWS_ACCOUNT_ID" ]]; then
      echo 'AWS account differs from AWS_ACCOUNT_ID. Check the Jenkins credential.'
      exit 1
    fi
    export TF_VAR_aws_account_id="$AWS_ACCOUNT_ID"
    ssh-keygen -y -f "$SSH_KEY" > "$GENERATED/ansible.pub"
    export TF_VAR_ssh_public_key_path="$GENERATED/ansible.pub"
    if [[ -z "${SSH_ALLOWED_CIDR:-}" ]]; then
      PUBLIC_IP="$(curl --fail --silent --show-error --max-time 30 https://checkip.amazonaws.com)"
      export SSH_ALLOWED_CIDR="$PUBLIC_IP/32"
    fi
    python3 - <<'PY'
import ipaddress, os, re
cidr = ipaddress.ip_network(os.environ['SSH_ALLOWED_CIDR'].strip(), strict=True)
if cidr.version != 4 or cidr.prefixlen != 32 or not cidr.network_address.is_global:
    raise SystemExit('SSH_ALLOWED_CIDR must be your Jenkins network public IPv4 followed by /32.')
for name in ('FRONTEND_IMAGE', 'BACKEND_IMAGE'):
    image = os.environ[name]
    if not re.fullmatch(r'[a-z0-9][a-z0-9._/-]*(?::[A-Za-z0-9_.-]+|@sha256:[0-9a-f]{64})', image):
        raise SystemExit(f'Invalid image reference in {name}')
print('Validated SSH source:', cidr)
PY
    export TF_VAR_ssh_allowed_cidr="$SSH_ALLOWED_CIDR"
    # Parse the playbook before provisioning anything.
    ansible-playbook -i 'localhost,' infra/ansible/deploy.yml --syntax-check
    terraform -chdir="$TF_DIR" fmt -recursive
    terraform -chdir="$TF_DIR" init -input=false -backend-config="bucket=$TF_STATE_BUCKET"
    terraform -chdir="$TF_DIR" validate
    terraform -chdir="$TF_DIR" plan -input=false -lock-timeout=5m -out=deployment.tfplan
    terraform -chdir="$TF_DIR" show -json deployment.tfplan > "$GENERATED/plan.json"
    # Stop unintended replacement of a server whose root disk stores MongoDB data.
    python3 - "$GENERATED/plan.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    plan = json.load(f)
deletes = [r['address'] for r in plan.get('resource_changes', [])
           if 'delete' in r.get('change', {}).get('actions', [])]
if deletes:
    raise SystemExit('Plan includes deletion/replacement. Back up data and review manually: ' + ', '.join(deletes))
print('Plan ready. No deletion or replacement was proposed.')
PY
    ;;
  apply)
    terraform -chdir="$TF_DIR" apply -input=false -lock-timeout=5m deployment.tfplan
    terraform -chdir="$TF_DIR" output -json > "$GENERATED/outputs.json"
    ;;
  ansible)
    : "${SSH_KEY:?Bind the Jenkins aws-ssh-key credential}"
    : "${SSH_USER:?Bind the Jenkins aws-ssh-key username}"
    python3 - "$GENERATED" <<'PY'
import ipaddress, json, os, pathlib, re, shlex, sys
folder = pathlib.Path(sys.argv[1])
outputs = json.loads((folder / 'outputs.json').read_text())
address = str(ipaddress.IPv4Address(outputs['public_ip']['value']))
instance = outputs['instance_id']['value']
if not re.fullmatch(r'i-[0-9a-f]+', instance):
    raise SystemExit('Invalid EC2 instance ID')
known_hosts = pathlib.Path.home() / '.ssh' / 'votespace_known_hosts'
known_hosts.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
# Accept a new host once, then reject changed host keys for the same instance.
options = ('-o StrictHostKeyChecking=accept-new -o UserKnownHostsFile='
           + shlex.quote(str(known_hosts)) + ' -o HostKeyAlias=' + instance)
inventory = {'all': {'children': {'votespace': {'hosts': {'app': {
    'ansible_host': address, 'ansible_user': os.environ['SSH_USER'],
    'ansible_python_interpreter': '/usr/bin/python3',
    'ansible_ssh_common_args': options
}}}}}}
(folder / 'inventory.json').write_text(json.dumps(inventory))
PY
    ansible-playbook -i "$GENERATED/inventory.json" \
      --private-key "$SSH_KEY" infra/ansible/deploy.yml
    python3 - "$GENERATED/outputs.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    print('VoteSpace URL:', json.load(f)['app_url']['value'])
PY
    ;;
  *) echo 'Usage: bash scripts/deploy.sh plan|apply|ansible'; exit 2 ;;
esac
