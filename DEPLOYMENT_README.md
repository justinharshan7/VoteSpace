# VoteSpace: Jenkins + Terraform + Ansible

This package adds deployment files to the existing VoteSpace repository. It does not replace application files or the image-push job. No AWS resources have been created by preparing these files.

## What the pipeline does

1. Jenkins checks out this branch from GitHub.
2. Terraform stores its state in your existing private S3 bucket in Sydney.
3. Terraform plans a VPC, public subnet, internet gateway, route table, security group, SSH key pair and Ubuntu 24.04 x86 EC2 VM (t3.medium, 30 GiB encrypted gp3 disk).
4. DEPLOY applies the saved plan. PLAN stops without provisioning resources.
5. Ansible connects as ubuntu, installs Docker and Compose, creates an app secret, copies the Compose file, pulls the public images, and starts VoteSpace plus MongoDB.
6. The console prints the app URL. Test Register, Login, Create poll and voting in a browser.

## Already required

- Left PC is on, rootless-user-agent is online and labelled rootless-docker.
- Terraform 1.10+ (your version: 1.17.2), Ansible, AWS CLI, Git, curl, OpenSSH, bash and python3 are available to the agent account.
- Jenkins credentials: aws-credentials (Username with password: AWS key ID and secret); aws-ssh-key (SSH private key, username ubuntu, no passphrase).
- The AWS identity has the EC2 permission and the bucket-specific VoteSpaceTerraformState policy already discussed.
- The private S3 bucket exists in ap-southeast-2 with versioning enabled and SSE-S3 encryption. Adjust its name in the Jenkins build parameters if different.
- Both Docker Hub repositories are PUBLIC. Private repositories need an additional remote Docker login task; this package does not copy Hub tokens to the VM.

## Copy files to the left PC and push the branch

1. Download VoteSpace_AWS_Deployment.zip and get it onto the left PC (open this chat there or transfer the ZIP).
2. Extract its contents INTO ~/VoteSpace-deployment. The result should include Jenkinsfile.deploy, scripts/deploy.sh and infra/terraform/main.tf under that repository root, not in an extra nested directory.
3. In the second terminal, leaving the agent terminal open:

```bash
cd ~/VoteSpace-deployment
git status --short
git branch --show-current
```

The branch should be deployment-terraform-ansible. If it is main, create the deployment branch before continuing:

```bash
git switch -c deployment-terraform-ansible
```

Then add only the deployment files:

```bash
git add infra scripts Jenkinsfile.deploy DEPLOYMENT_README.md
git commit -m "Add AWS deployment with Terraform and Ansible"
git push -u origin deployment-terraform-ansible
```

If Git requests authentication, use your established GitHub sign-in method. Never enter AWS keys as Git credentials. No AWS keys, SSH private keys, JWT secrets or state files belong in GitHub.

## Configure votespace-deploy in Jenkins

1. Open the existing votespace-deploy job > Configure > Pipeline.
2. Change Definition from Pipeline script to Pipeline script from SCM.
3. SCM: Git.
4. Repository URL: https://github.com/justinharshan7/VoteSpace.git
5. Credentials: none required for this PUBLIC repository.
6. Branch Specifier: */deployment-terraform-ansible
7. Script Path: Jenkinsfile.deploy
8. Save. The old inline connection-test script is replaced by the file in GitHub.

## First run: PLAN only

If the parameter form is not visible yet, click Build Now once. The initial run may fail because AWS_ACCOUNT_ID is intentionally empty. Refresh the job to see Build with Parameters. It cannot reach provisioning without the account check passing.

Choose Build with Parameters:

- ACTION: PLAN
- AWS_ACCOUNT_ID: the 12-digit account ID from the successful connection test; preserve any leading zero.
- TF_STATE_BUCKET: exact bucket name.
- SSH_ALLOWED_CIDR: leave blank for automatic detection of the Jenkins network's public IP.
- Images: keep your existing Docker Hub image names.

Open the newest build > Console Output. The plan must show only the expected VoteSpace resources in Sydney and no deletion/replacement. Applying is skipped for PLAN. The S3 backend may create/update its lock object during the check, but no EC2 resources are provisioned.

## Second run: DEPLOY

After reviewing the plan, choose Build with Parameters again and select ACTION=DEPLOY. Re-enter the same account ID and bucket. Jenkins plans again, applies that build's saved plan, then runs Ansible. This starts billable AWS resources.

Success: Terraform completes, Ansible reports failed=0, and the console prints http://PUBLIC_IP:3000. Test the app from a separate browser. Success of a health check alone does not replace testing Register, Login, poll creation and voting.

The generated Terraform provider lock file infra/terraform/.terraform.lock.hcl should be copied from the build workspace to your working checkout and committed once init succeeds, so future runs use the same provider selection.

## Data, networking and updates

- MongoDB 8.0 runs locally on the VM. It is not published on port 27017. This starts a new empty database; lab records are not migrated.
- A named Docker volume keeps MongoDB records across container restarts and repeated deployments. The JWT secret is generated once and retained on the VM.
- The volume is on the EC2 root disk. Terminating/replacing the VM deletes that disk and its database. Back up with mongodump before cleanup or migration. The pipeline rejects plans containing deletion/replacement; deliberate cleanup must be handled separately.
- SSH is restricted to one public IPv4 /32 for the Jenkins network. The automatically detected address must match the lab's actual outbound SSH address. If HTTP proxies and SSH use different addresses, obtain the correct source IP from the instructor and pass SSH_ALLOWED_CIDR explicitly.
- Host keys use SSH accept-new on first contact, then reject changes for the same instance ID. Records persist in ~/.ssh/votespace_known_hosts on the agent. Check first-use fingerprints against EC2 console output if required by your lab.
- Ports 3000 and 5000 are public for this coursework HTTP demo. Add HTTPS before handling real users or real passwords. Current source uses window.location.hostname for the API; confirm the published frontend image includes that fix.
- t3.medium uses Standard CPU credits to avoid Unlimited surplus charges. It may throttle under sustained load. Billing also includes the disk, public IPv4, requests and applicable data transfer. Monitor AWS costs and credits.
- Re-run DEPLOY to pull updates from the same image tags. No automatic source build is included. Prefer unique image tags or digest references for a reproducible assessed release.
- The ordinary auto-assigned public IP may change after stopping/starting the instance. Run DEPLOY afterward to refresh outputs, then use the newly printed URL.
- Jenkins needs the left PC only while running the pipeline. AWS continues running after the left PC is off.

## If something fails

- Credentials not found: verify the two Jenkins IDs exactly.
- S3 AccessDenied: check the exact bucket name in both the Jenkins parameter and all policy ARNs.
- No matching AMI / no capacity: confirm Sydney and available t3.medium capacity; do not randomly apply in another region using the same state.
- SSH timeout: check the agent's public SSH source address, port 22 restrictions and the lab's outbound firewall.
- Ansible wait/apt lock: allow the fresh Ubuntu VM time to finish initialization; the playbook waits and retries package locks.
- Image pull denied: verify repositories are public and the tags exist.
- App opens but API fails: confirm the frontend image contains the hostname fix and TCP 5000 is reachable.
- Need to finish the project: back up the database and deliberately remove chargeable resources. Stopping a VM alone does not remove ongoing storage costs. Do not delete the state bucket while resources remain managed by it.

## Validation status

Terraform 1.17.2 formatting and validation passed locally against AWS provider 6.74.0. The shell script syntax, Ansible YAML and rendered Compose template were also checked locally. AWS provisioning, Ansible execution and remote application tests must still be checked by the PLAN and DEPLOY builds on your left PC. Preparing/downloading this ZIP does not deploy the app.

References:
- https://developer.hashicorp.com/terraform/language/backend/s3
- https://docs.docker.com/engine/install/ubuntu/
- https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/apt_module.html
