# Deploying core-api to AWS (cheapest path)

Single Lightsail instance running `core-api` + self-hosted Postgres + Caddy
(automatic HTTPS) via Docker Compose. No EKS, no RDS, no MinIO, no Redis —
see `../../PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md` and this directory's
sibling `../helm/powercore/` for the real-scale path later.

**Verified pricing (checked against current AWS Lightsail pricing):**
Lightsail `micro_3_0` bundle — 1GB RAM, 2 vCPU, 40GB SSD, 2TB transfer —
**$7/month** (cheaper than this plan's original $10/mo estimate). Plus S3
(cents/month at this scale) and a domain (~$12/yr if you don't have one).
**~$8/month all-in.**

## 0. Prerequisites (you, not scriptable)

- An AWS account with a payment method attached.
- `aws configure` run locally with an IAM user/role that can create
  Lightsail instances and (if using Route 53) manage DNS. Install via
  `brew install awscli` if not already present.
- A domain name, with the ability to point an A record at the instance's
  static IP once allocated (step 3).

## 1. Create the instance

```bash
# Confirm the current Ubuntu LTS blueprint ID -- these update over time:
aws lightsail get-blueprints --query "blueprints[?platform=='LINUX_UNIX'] | [?contains(blueprintId, 'ubuntu')].blueprintId"

aws lightsail create-instances \
  --instance-names powercore-api \
  --availability-zone us-east-1a \
  --blueprint-id ubuntu_24_04 \
  --bundle-id micro_3_0
```

## 2. Open ports 80/443

```bash
aws lightsail put-instance-public-ports \
  --instance-name powercore-api \
  --port-infos fromPort=22,toPort=22,protocol=TCP fromPort=80,toPort=80,protocol=TCP fromPort=443,toPort=443,protocol=TCP
```

## 3. Allocate and attach a static IP

```bash
aws lightsail allocate-static-ip --static-ip-name powercore-api-ip
aws lightsail attach-static-ip --static-ip-name powercore-api-ip --instance-name powercore-api
aws lightsail get-static-ip --static-ip-name powercore-api-ip --query staticIp.ipAddress
```

Point your domain's A record at that IP. Update `Caddyfile` in this
directory to use the real domain instead of `your-domain.example.com`.

## 4. SSH in and install Docker

```bash
aws lightsail get-instance-access-details --instance-name powercore-api --query 'accessDetails.{ip:ipAddress,key:privateKey}'
# save the returned private key locally, chmod 600 it, then:
ssh -i <saved-key> ubuntu@<static-ip>

# on the instance:
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
# log out and back in for the group change to apply
```

## 5. Copy the deploy files and configure

From your Mac:
```bash
scp -i <saved-key> -r BACKEND-CODE/infra/aws BACKEND-CODE/core-api ubuntu@<static-ip>:/opt/powercore/
```

On the instance:
```bash
cd /opt/powercore/aws
cp .env.production.example .env.production
# edit .env.production with real values -- generate real secrets:
openssl rand -hex 32   # for SESSION_JWT_SECRET
openssl rand -hex 32   # for INTERNAL_SERVICE_TOKEN
openssl rand -hex 24   # for POSTGRES_PASSWORD (keep in sync with DATABASE_URL)
```

## 6. Bring it up

```bash
docker compose -f docker-compose.prod.yml --env-file .env.production up -d --build
docker compose -f docker-compose.prod.yml exec core-api node dist/migrate.js
```

## 7. Daily worker job (replaces the Helm chart's CronJob)

```bash
crontab -e
# add:
0 4 * * * cd /opt/powercore/aws && docker compose -f docker-compose.prod.yml exec -T core-api node dist/worker.js
```

## 8. Verify

```bash
curl https://<your-domain>/healthz
curl https://<your-domain>/readyz
```

Both should return `{"status":"ok"}`. `/readyz` confirms Postgres
connectivity specifically.

## Updating a deployed build

```bash
ssh -i <saved-key> ubuntu@<static-ip>
cd /opt/powercore/aws
git -C /opt/powercore pull   # or re-scp updated source
docker compose -f docker-compose.prod.yml --env-file .env.production up -d --build
```
