# SCM-4347 - Microservices and API Integration

| Item | Value |
|---|---|
| Assignment number (N) | 4347 |
| Project | Retail: Order / Inventory |
| Service A | OrderService: REST, SOAP (CoreWCF), WebSocket, JWT security |
| Service B | InventoryService: gRPC (owns capacity) |
| Namespace | scm-4347 |
| Images | scm-4347-order-service:TAG, scm-4347-inventory-service:TAG |
| Initial capacities | 4347-R1 = 4367, 4347-R2 = 4372, 4347-R3 = 4377 |
| Business rule | Resource 1 (4347-R1) must retain at least 2 units |

All values are also in `assignment-config.json`. Data is in memory; `POST /api/reset` (admin) restores the initial data.

## Dependency versions

- .NET SDK 10.0.405 (net10.0), Docker 29.10.2, kind v0.33.0, kubectl v1.36.1
- Grpc.AspNetCore 2.64.0, Grpc.Net.Client 2.85.0, Grpc.Tools 2.86.0, Google.Protobuf 3.37.0
- CoreWCF.Http / CoreWCF.Primitives 1.9.2
- Microsoft.AspNetCore.Authentication.JwtBearer 10.0.0, Microsoft.IdentityModel.Tokens / JsonWebTokens 8.25.0
- Swashbuckle.AspNetCore 11.0.1

## Layout

- `src/OrderService`, `src/InventoryService` (+ `Protos/inventory.proto`)
- `tests/` token script, security tests, SOAP requests, WebSocket client
- `k8s/` Deployment and Service manifests
- `deploy.ps1` local CI/CD
@'

## Token generation

```powershell
$env:JWT_SECRET = "<dummy secret, at least 32 chars>"
$token = .\tests\make-token.ps1 -Role admin     # or -Role user
```

## Docker (Task 6a)

Use `127.0.0.1`, not `localhost`, on Windows.

```powershell
docker network create scm-4347-net
docker build -f src/InventoryService/Dockerfile -t scm-4347-inventory-service:1.0.0 .
docker build -f src/OrderService/Dockerfile -t scm-4347-order-service:1.0.0 .
docker run -d --name inventory --network scm-4347-net scm-4347-inventory-service:1.0.0
docker run -d --name order --network scm-4347-net -p 5001:5001 `
  -e INVENTORY_GRPC_URL=http://inventory:5002 -e JWT_SECRET=$env:JWT_SECRET `
  scm-4347-order-service:1.0.0
```

Evidence: `logs/6a-interservice.log` (order succeeds; with inventory stopped the order returns 503).

## Kubernetes (Task 6b)

```powershell
kind create cluster --name scm-4347
kind load docker-image scm-4347-inventory-service:1.0.0 --name scm-4347
kind load docker-image scm-4347-order-service:1.0.0 --name scm-4347
kubectl create namespace scm-4347
kubectl create secret generic jwt-secret -n scm-4347 --from-literal=JWT_SECRET="$env:JWT_SECRET"
kubectl apply -f k8s/
kubectl port-forward -n scm-4347 svc/order 5101:5001 --address 127.0.0.1
```

`enableServiceLinks: false` is required: Kubernetes would otherwise inject `INVENTORY_PORT=tcp://...` and `ORDER_PORT=tcp://...` (from the Service names), which breaks the services' integer port settings.
SOAP and gRPC stay internal (ClusterIP only); test them through port-forward.

Evidence: `logs/6b-k8s.log`, `logs/6b-pod-replacement.log`, `logs/6b-rolling-update.log`.

## CI/CD (Task 6c)

`deploy.ps1` runs from a clean Git commit (manual trigger): it builds both images tagged with the commit,
starts them in throw-away containers and runs `tests/security-tests.ps1`.
Only if all tests pass does it load the images into kind and roll out the Deployments.
Any failure stops the pipeline (exit code 1). The JWT secret is read from the cluster Secret at run time.

```powershell
.\deploy.ps1
```

Evidence: `logs/pipeline-e465bbe.log` (success), `logs/pipeline-FAILURE-demo.log` (deliberate failing test; no deploy happened).

## Sources of external code

NuGet packages listed above and the official Microsoft, gRPC and CoreWCF documentation. Application code is my own work.

## Testing

Run in PowerShell from the repository root, with the containers (or a port-forward) listening on 127.0.0.1:5001.
`JWT_SECRET` must be set in the environment (see token generation above).

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass   # allow local scripts in this session only
New-Item -ItemType Directory -Force logs | Out-Null
.\tests\api-tests.ps1 | Tee-Object logs\api-tests.log                 # REST CRUD, business rule, capacity, unchanged state
.\tests\security-tests.ps1 | Tee-Object logs\security-tests.log       # JWT valid/invalid/missing/expired, 403 for non-admin
.\tests\soap-tests.ps1 | Tee-Object logs\soap-tests.log               # SOAP response reflecting a REST order, SOAP Fault
.\tests\grpc-failure-test.ps1 | Tee-Object logs\grpc-failure.log     # inventory stopped: 503, state unchanged
```

Each script prints one `PASS`/`FAIL` line per check and ends with `Failures: <n>`.

WebSocket notifications (subscribe, then create/update/cancel an order over REST while the client is connected):

```powershell
.\tests\ws-client.ps1 -Url ws://127.0.0.1:5001/ws -Token $token -Seconds 30
```

Captured output is in `logs/websocket-notifications.log`; handshake security results are in `logs/websocket-security.log`.
