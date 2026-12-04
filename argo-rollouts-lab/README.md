# Despliegue progresivo con Argo Rollouts

Práctica individual de Procesos de Software · Johao Gavilanes · Universidad de Las Américas.

El laboratorio usa dos objetos `Rollout` independientes en el namespace `entrega-progresiva`. La versión v1 usa `nginx:1.27.5-alpine` y la v2 usa `nginx:1.28.0-alpine`. La ruta `/healthz` indica que el servidor está disponible. La ruta `/` devuelve la versión y permite detectar una falla funcional HTTP 503 que mantiene la sonda de disponibilidad HTTP 200.

## Preparación

Se necesita un clúster Kubernetes, `kubectl` y el plugin `kubectl-argo-rollouts` v1.9.3. Ejecuta desde la carpeta `argo-rollouts-lab`.

```sh
kubectl create namespace argo-rollouts
kubectl -n argo-rollouts apply -f https://github.com/argoproj/argo-rollouts/releases/download/v1.9.3/install.yaml
kubectl wait --for=condition=Established crd/rollouts.argoproj.io --timeout=120s
kubectl -n argo-rollouts rollout status deployment/argo-rollouts --timeout=180s
kubectl apply -f k8s/namespace.yaml -f k8s/cliente.yaml
kubectl -n entrega-progresiva wait pod/cliente --for=condition=Ready --timeout=180s
```

## Canary

```sh
kubectl apply -k k8s/canary/base
kubectl argo rollouts -n entrega-progresiva status demo-canary --timeout 180s
kubectl apply -k k8s/canary/v2
kubectl argo rollouts -n entrega-progresiva get rollout demo-canary
kubectl -n entrega-progresiva exec cliente -- curl -sS -w "HTTP %{http_code}\n" http://demo-canary/
kubectl argo rollouts -n entrega-progresiva promote demo-canary
```

La actualización aplica pesos de 20, 40, 60, 80 y 100%. En cada peso espera 20 segundos y permanece en una pausa manual indefinida. Revisa el estado y la respuesta HTTP en cada etapa. Ejecuta `promote` una vez por pausa manual. Usa nuevas solicitudes para observar ambas versiones en etapas mixtas. Un Service distribuye conexiones entre los pods listos. Aquí los pesos se representan con la proporción de réplicas y el porcentaje observado varía por muestreo.

Para simular la falla en una instalación inicial de v1, aplica `k8s/canary/v2-fallo` en lugar de `k8s/canary/v2`. En el primer 20% aparece una parte de las respuestas con HTTP 503. Cancela la revisión y restaura la revisión estable.

```sh
kubectl argo rollouts -n entrega-progresiva abort demo-canary
kubectl argo rollouts -n entrega-progresiva undo demo-canary --to-revision=1
kubectl argo rollouts -n entrega-progresiva status demo-canary --timeout 180s
kubectl -n entrega-progresiva exec cliente -- curl -sS -w "HTTP %{http_code}\n" http://demo-canary/
```

La revisión 1 corresponde a v1 en una instalación limpia. En una instalación repetida, consulta `get rollout` y reemplaza ese número por la revisión estable que quieres recuperar.

## Blue-Green

```sh
kubectl apply -k k8s/bluegreen/base
kubectl argo rollouts -n entrega-progresiva status demo-bluegreen --timeout 180s
kubectl apply -k k8s/bluegreen/v2
kubectl argo rollouts -n entrega-progresiva get rollout demo-bluegreen
kubectl -n entrega-progresiva exec cliente -- curl -sS -w "HTTP %{http_code}\n" http://demo-bluegreen-active/
kubectl -n entrega-progresiva exec cliente -- curl -sS -w "HTTP %{http_code}\n" http://demo-bluegreen-preview/
kubectl argo rollouts -n entrega-progresiva promote demo-bluegreen
kubectl argo rollouts -n entrega-progresiva status demo-bluegreen --timeout 180s
```

Antes de promover se espera que el servicio activo sirva v1 y el de vista previa sirva v2. Después de promover, el activo sirve v2. `autoPromotionEnabled: false` exige aprobación para cambiar el selector del servicio activo y `scaleDownDelaySeconds: 30` mantiene temporalmente el ReplicaSet anterior.

Con v2 estable, aplica `k8s/bluegreen/v2-fallo`, espera la pausa y verifica las dos rutas. El servicio de vista previa devuelve HTTP 503 mientras el activo sigue sirviendo v2 con HTTP 200. Ejecuta `abort demo-bluegreen` y `undo demo-bluegreen --to-revision=2` mediante `kubectl argo rollouts -n entrega-progresiva`. La revisión 2 corresponde a la v2 saludable en una instalación limpia.

## Verificación reproducible

`bash scripts/validar.sh evidencias` ejecuta la secuencia completa en un clúster con el controlador instalado y con el namespace de la práctica libre de ejecuciones anteriores. El script llama explícitamente a `promote` después de las comprobaciones programadas. En una operación interactiva, el operador ejecuta ese mismo comando después de revisar las pruebas. GitHub Actions usa un clúster kind efímero y adjunta las salidas de los comandos y sus capturas.

Documentación oficial de [Canary](https://argo-rollouts.readthedocs.io/en/stable/features/canary/), [Blue-Green](https://argo-rollouts.readthedocs.io/en/stable/features/bluegreen/) y [Rollback](https://argo-rollouts.readthedocs.io/en/stable/features/rollback/).
