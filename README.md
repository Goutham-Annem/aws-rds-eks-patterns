# aws-rds-eks-patterns

> Battle-tested patterns for connecting containerized workloads on EKS to RDS/Aurora: connection pooling, secret rotation, HA failover, and read replica routing.

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

## Patterns covered

| Pattern | Problem solved |
|---------|---------------|
| **PgBouncer sidecar** | Connection pool exhaustion under high pod count |
| **AWS Secrets Manager rotation** | Zero-downtime credential rotation |
| **Aurora reader endpoint routing** | Offload reads, reduce primary load |
| **Failover handling** | Graceful reconnect on Aurora failover (< 30s) |
| **RDS Proxy** | Serverless connection pooling managed by AWS |
| **Cross-AZ latency optimization** | Pin pods to same AZ as primary RDS |

## Architecture

```
┌─────────────────────────────────────────────────────┐
│                   EKS Cluster                        │
│                                                      │
│  ┌─────────────────────────────────────────────┐    │
│  │  Application Pod                             │    │
│  │  ┌──────────────┐  ┌──────────────────────┐ │    │
│  │  │  App Container│  │  PgBouncer Sidecar   │ │    │
│  │  │  jdbc://      │→ │  pool_mode=transaction│ │    │
│  │  │  localhost:   │  │  max_client_conn=1000 │ │    │
│  │  │  5432         │  │  server_pool_size=20  │ │    │
│  │  └──────────────┘  └──────────┬───────────┘ │    │
│  └──────────────────────────────────────────────┘    │
│                                  │ (real connections) │
└──────────────────────────────────┼──────────────────┘
                                   │ VPC private subnet
                    ┌──────────────▼────────────────┐
                    │        Aurora PostgreSQL        │
                    │  Writer endpoint (primary)      │
                    │  Reader endpoint (replicas)     │
                    └────────────────────────────────┘
```

## Quick Start

### Option A: PgBouncer sidecar (no AWS dependency)

```bash
kubectl apply -f helm/pgbouncer-sidecar/
```

Your app connects to `localhost:5432` — PgBouncer multiplexes against RDS.

### Option B: RDS Proxy (AWS-managed pooling)

```bash
cd terraform/
terraform apply -var="cluster_name=my-cluster" -var="rds_cluster_arn=arn:aws:rds:..."
# Creates RDS Proxy + IRSA for your service accounts
```

### Secret rotation (zero downtime)

```bash
# Enable automatic rotation — 30-day cycle
aws secretsmanager rotate-secret \
  --secret-id my-app/rds-credentials \
  --rotation-rules AutomaticallyAfterDays=30
```

The app uses the `ExternalSecret` CRD (External Secrets Operator) to always pull the latest credentials without a pod restart.

## Key files

```
aws-rds-eks-patterns/
├── helm/
│   └── pgbouncer-sidecar/
│       ├── Chart.yaml
│       ├── values.yaml           # pool_mode, max_client_conn, etc.
│       └── templates/
│           ├── configmap.yaml    # pgbouncer.ini
│           └── deployment-patch.yaml
├── terraform/
│   ├── rds-proxy.tf              # RDS Proxy + IRSA
│   ├── secrets-rotation.tf       # Secrets Manager + Lambda rotator
│   └── security-groups.tf        # Least-privilege SG rules
└── runbooks/
    ├── 01-connection-pool-exhaustion.md
    ├── 02-aurora-failover.md
    └── 03-credential-rotation.md
```

## Runbook: Aurora failover

When Aurora fails over (primary → replica), your connections drop. Mitigation:

```python
# Use exponential backoff in your app
from tenacity import retry, stop_after_attempt, wait_exponential

@retry(stop=stop_after_attempt(5), wait=wait_exponential(multiplier=1, min=1, max=10))
def get_db_connection():
    return psycopg2.connect(dsn=os.environ["DATABASE_URL"])
```

Aurora failover typically completes in 20–30s. With retry logic + PgBouncer, apps survive without errors.

## License

MIT — by [Goutham Annem](https://linkedin.com/in/goutham-annem)
