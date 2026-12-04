#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ns=entrega-progresiva
out="${1:-evidencias}"
mkdir -p "$out"
export TERM=dumb NO_COLOR=1
k() { kubectl -n "$ns" "$@"; }
ar() { kubectl argo rollouts -n "$ns" "$@"; }
run() { printf '\n$ %s\n' "$*"; "$@"; }
stage() {
  local label=$1; shift
  ( set -e; printf "%s | %s UTC\n" "$label" "$(date -u +%Y-%m-%dT%H:%M:%S)"; "$@" ) 2>&1 | tee "$out/$label.log"
}
wait_value() {
  local name=$1 path=$2 expected=$3 actual
  for ((attempt=0; attempt<90; attempt++)); do
    actual=$(k get rollout "$name" -o "jsonpath=$path")
    [[ $actual != "$expected" ]] || return 0
    sleep 2
  done
  echo "Esperado $expected en $path, observado $actual" >&2
  ar get rollout "$name" >&2
  return 1
}
wait_version() {
  local service=$1 expected=$2 actual
  for ((attempt=0; attempt<30; attempt++)); do
    actual=$(k exec cliente -- curl -sS --max-time 3 "$service/" 2>/dev/null || true)
    [[ $actual != "$expected" ]] || return 0
    sleep 2
  done
  echo "$service respondió $actual, se esperaba $expected" >&2
  return 1
}
http() {
  run k exec cliente -- curl -sS --max-time 3 -w "HTTP %{http_code}\n" "$1/"
}
distribution() {
  local stable=$1 new=$2 fault=$3 allow_fault=${4:-false}
  printf '\n$ kubectl -n %s exec cliente -- curl (100 solicitudes independientes)\n' "$ns"
  local counts
  counts=$(k exec cliente -- sh -ec '
    stable=0; new=0; fault=0; other=0; i=0
    while [ "$i" -lt 100 ]; do
      response=$(curl -sS --max-time 2 -w ":%{http_code}" http://demo-canary/ 2>/dev/null) || response=error
      response=$(printf "%s" "$response" | tr -d "\r\n")
      case "$response" in
        v1:200) stable=$((stable+1));;
        v2:200) new=$((new+1));;
        v2-fallo:503) fault=$((fault+1));;
        *) other=$((other+1));;
      esac
      i=$((i+1))
    done
    printf "%s %s %s %s\n" "$stable" "$new" "$fault" "$other"
  ')
  local got_stable got_new got_fault got_other
  read -r got_stable got_new got_fault got_other <<< "$counts"
  printf "v1 HTTP 200 = %s | v2 HTTP 200 = %s | v2-fallo HTTP 503 = %s | otros = %s\n" \
    "$got_stable" "$got_new" "$got_fault" "$got_other"
  [[ $got_other -eq 0 ]]
  if [[ $stable == yes ]]; then [[ $got_stable -gt 0 ]]; else [[ $got_stable -eq 0 ]]; fi
  if [[ $new == yes ]]; then [[ $got_new -gt 0 ]]; else [[ $got_new -eq 0 ]]; fi
  if [[ $allow_fault == true ]]; then [[ $got_fault -gt 0 ]]; else [[ $got_fault -eq "$fault" ]]; fi
}
baseline() {
  run kubectl config current-context
  run kubectl get nodes
  run ar version
  run kubectl -n argo-rollouts get deploy argo-rollouts
  run kubectl get crd rollouts.argoproj.io
  run ar status demo-canary --timeout 180s
  run ar get rollout demo-canary
  distribution yes no 0
}
canary_fault() {
  run k apply -k k8s/canary/v2-fallo
  wait_value demo-canary "{.status.currentStepIndex}" 2
  run ar get rollout demo-canary
  distribution yes no 0 true
}
canary_rollback() {
  run ar abort demo-canary
  wait_value demo-canary "{.status.abort}" true
  run ar get rollout demo-canary
  run ar undo demo-canary --to-revision=1
  run ar status demo-canary --timeout 180s
  run ar get rollout demo-canary
  distribution yes no 0
}
canary_stage() {
  local weight=$1 index=$2
  wait_value demo-canary "{.status.currentStepIndex}" "$index"
  run ar get rollout demo-canary
  if [[ $weight -eq 100 ]]; then distribution no yes 0; else distribution yes yes 0; fi
  run ar promote demo-canary
}
canary_complete() {
  run ar status demo-canary --timeout 180s
  run ar get rollout demo-canary
  distribution no yes 0
}
blue_state() {
  run ar get rollout demo-bluegreen
  run k get svc demo-bluegreen-active demo-bluegreen-preview -o wide
  http http://demo-bluegreen-active
  http http://demo-bluegreen-preview
}
blue_preview() {
  run k apply -k k8s/bluegreen/base
  run ar status demo-bluegreen --timeout 180s
  wait_version http://demo-bluegreen-active v1
  run k apply -k k8s/bluegreen/v2
  wait_value demo-bluegreen "{.status.pauseConditions[0].reason}" BlueGreenPause
  wait_version http://demo-bluegreen-preview v2
  wait_version http://demo-bluegreen-active v1
  blue_state
}
blue_promote() {
  run ar promote demo-bluegreen
  run ar status demo-bluegreen --timeout 180s
  wait_version http://demo-bluegreen-active v2
  blue_state
}
blue_fault() {
  run k apply -k k8s/bluegreen/v2-fallo
  wait_value demo-bluegreen "{.status.pauseConditions[0].reason}" BlueGreenPause
  wait_version http://demo-bluegreen-preview v2-fallo
  wait_version http://demo-bluegreen-active v2
  [[ $(k exec cliente -- curl -sS -o /dev/null -w "%{http_code}" http://demo-bluegreen-preview/) == 503 ]]
  blue_state
}
blue_rollback() {
  run ar abort demo-bluegreen
  wait_value demo-bluegreen "{.status.abort}" true
  run ar undo demo-bluegreen --to-revision=2
  run ar status demo-bluegreen --timeout 180s
  wait_version http://demo-bluegreen-active v2
  blue_state
}
kubectl apply -f k8s/namespace.yaml -f k8s/cliente.yaml
k wait pod/cliente --for=condition=Ready --timeout=180s
k apply -k k8s/canary/base
stage 01-entorno-v1 baseline
stage 02-canary-fallo-20 canary_fault
stage 03-canary-rollback canary_rollback
k apply -k k8s/canary/v2
for weight in 20 40 60 80 100; do
  stage "canary-$weight" canary_stage "$weight" "$((weight / 20 * 3 - 1))"
done
stage 04-canary-v2 canary_complete
stage 05-bluegreen-preview blue_preview
stage 06-bluegreen-promocion blue_promote
stage 07-bluegreen-fallo blue_fault
stage 08-bluegreen-rollback blue_rollback
