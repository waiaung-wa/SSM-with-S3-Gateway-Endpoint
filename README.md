# SSM with S3 Gateway Endpoint (No Agent, No Internet)

Get a root shell on a private EC2 instance whose AMI has **no SSM agent**,
in a subnet with **no internet access, no NAT, no SSH key, no public IP, and no inbound rules**.

The agent is downloaded from S3 at first boot through a free **S3 gateway endpoint**,
installed by `user_data`, and then connects to Session Manager through three
**interface endpoints (PrivateLink)**.

- Region: `eu-west-1` (Ireland)
- Resources: 17 (Terraform) + 1 AMI (Packer)
- Tools: Packer, Terraform

## The bootstrap problem

Ubuntu 22.04 AMIs ship the SSM agent as a snap. Packer removes it on purpose, which creates a problem:
the instance has no agent and no internet, so how does it get the agent?

Answer: AWS publishes the agent `.deb` in a regional S3 bucket. An S3 gateway endpoint gives the
private subnet a route to S3, so `user_data` can download and install it without internet.

## Architecture

```
VPC wai-vpc (192.168.0.0/16)   <- no internet gateway, no NAT
│
└── wai-private-subnet (192.168.2.0/24)
      │
      ├── wai-ec2 (Packer AMI, no agent)
      │     │
      │     ├─① first boot ──443──► wai-private-rt (pl-xxxx → vpce) ──► S3 Gateway Endpoint ──► S3
      │     │                                                            (amazon-ssm-agent.deb)
      │     │
      │     └─② after install ──443──► Interface Endpoints (ssm / ssmmessages / ec2messages) ──► AWS SSM
      │
      └── ✗ Internet (no route)
```

## Resources

| Resource | Name |
|---|---|
| AMI (Packer) | wai-ubuntu-no-ssm-agent-{timestamp} |
| VPC | wai-vpc (192.168.0.0/16) |
| Private subnet | wai-private-subnet (192.168.2.0/24) |
| Route table | wai-private-rt (local + S3 prefix list route added by the gateway endpoint) |
| IAM role + instance profile | wai-ssm-role, wai-ssm-instance-profile |
| Endpoint security group | wai-vpce-sg (inbound TCP 443 from VPC CIDR) |
| EC2 security group | wai-ec2-sg (outbound TCP 443 to wai-vpce-sg and to the S3 prefix list) |
| S3 gateway endpoint | wai-vpce-s3-gateway (free) |
| Interface endpoints | ssm, ssmmessages, ec2messages (private DNS enabled) |
| EC2 | wai-ec2 (t3.micro, user_data installs the agent) |

## Gateway vs interface endpoint

| | Gateway (S3) | Interface (SSM) |
|---|---|---|
| How it works | Adds a route to the route table | Creates an ENI with a private IP |
| DNS | Unchanged (public IPs) | Resolves to private IP |
| Security group on endpoint | No | Yes |
| Cost | Free | Hourly |

## Prerequisites

- Packer >= 1.9
- Terraform >= 1.5
- AWS CLI v2 with credentials configured
- Session Manager plugin for the AWS CLI
- A default VPC in the region (Packer uses it for the temporary build instance)

## Step 1 — Build the AMI with Packer

```
cd packer
packer init .
packer validate .
packer build .
cd ..
```

The build fails on purpose if the agent is still installed.

## Step 2 — Deploy with Terraform

```
terraform init
terraform plan
terraform apply
```

## Step 3 — Connect

Allow 3–5 minutes: the instance must boot, download the agent from S3, install it, and register.

```
aws ssm describe-instance-information --region eu-west-1
terraform output start_session
```

## Verify (inside the session)

```
sudo cat /var/log/user-data.log           # agent downloaded from S3, no internet
dpkg -l amazon-ssm-agent                  # installed as .deb
snap list                                 # no amazon-ssm-agent snap
ping -c2 -W2 8.8.8.8                      # fails - no internet
nslookup ssm.eu-west-1.amazonaws.com      # private IP (interface endpoint changes DNS)
nslookup s3.eu-west-1.amazonaws.com       # public IP (gateway endpoint works by routing)
```

## My results

| Check | Result |
|---|---|
| user-data.log | Downloaded on first attempt, `SUCCESS: SSM agent installed from S3 with no internet access` |
| Agent | `.deb` 3.3.5828.0 (`IsLatestVersion: true`) — the stock AMI snap was 3.3.4793.0 |
| `snap list` | No amazon-ssm-agent |
| `ping 8.8.8.8` | 100% packet loss |
| `ssm.eu-west-1.amazonaws.com` | 192.168.2.165 (private) |
| `s3.eu-west-1.amazonaws.com` | 3.5.x.x / 52.x.x.x (public) — but `curl` returns `200 OK` via the gateway endpoint |

## Clean up

`terraform destroy` does **not** delete the Packer AMI or its snapshot.

```
terraform destroy
aws ec2 deregister-image --region eu-west-1 --image-id <ami-id>
aws ec2 delete-snapshot --region eu-west-1 --snapshot-id <snap-id>
```

Deregister the AMI before deleting the snapshot.

## Learned

- `user_data` runs only once. If the download fails there is no agent, so you cannot open a session to read the logs. A retry loop and `depends_on` the S3 endpoint prevent this.
- Gateway endpoints attach to **route tables**, not subnets or security groups.
- S3 traffic still goes to S3's public IPs, so the instance security group needs a separate egress rule to the **S3 managed prefix list** (not `0.0.0.0/0`).
- The S3 bucket URL must use the same region as the instance, because gateway endpoints are regional.
- The agent package architecture (`debian_amd64`) must match the instance type.
- `owners = ["self"]` with `most_recent = true` means every new Packer build replaces the instance on the next apply.
- Packer opens port 22 from `0.0.0.0/0` on its temporary security group by default; `temporary_security_group_source_public_ip = true` limits it to your IP.

## Related projects

- [ssm-without-vpcendpoint](https://github.com/waiaung-wa/ssm-without-vpcendpoint) — NAT gateway, internet access
- [ssm-with-vpcendpoint](https://github.com/waiaung-wa/ssm-with-vpcendpoint) — interface endpoints, agent preinstalled
