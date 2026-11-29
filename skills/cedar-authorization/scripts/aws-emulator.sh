#!/usr/bin/env bash
# aws-emulator.sh — run the AWS Emulator (https://github.com/aws/aws-emulator)
# in a container, so Cedar models can be exercised against local Amazon Verified
# Permissions (AVP) and Amazon Cognito APIs without calling AWS.
#
# Usage:
#   aws-emulator.sh start     # build the image if missing, start, wait until healthy
#   aws-emulator.sh stop      # stop and remove the container
#   aws-emulator.sh status    # running? healthy?
#   aws-emulator.sh build     # (re)build the image from assets/aws-emulator/Dockerfile
#   aws-emulator.sh logs      # container logs
#   eval "$(aws-emulator.sh env)"   # point the AWS CLI / SDKs at the emulator
#
# Environment:
#   CONTAINER_CMD   finch or docker (default: whichever is on PATH, finch first)
#   EMULATOR_PORT   host + container port (default 9297)
#   EMULATOR_IMAGE  image name (default aws-emulator)
#   EMULATOR_TELEMETRY=off   passed through to opt out of the emulator's telemetry
#
# The port is published on 127.0.0.1 only. The emulator writes its credentials,
# config, and CA certificate to ~/.aws/emulator/<port>/ (bind-mounted), which is
# what `env` points the AWS CLI at. Nothing here touches your real AWS config.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DOCKERFILE_DIR="$HERE/../assets/aws-emulator"
PORT="${EMULATOR_PORT:-9297}"
IMAGE="${EMULATOR_IMAGE:-aws-emulator}"
NAME="aws-emulator-$PORT"
STATE_DIR="$HOME/.aws/emulator"
PORT_DIR="$STATE_DIR/$PORT"

container_cmd() {
  if [[ -n "${CONTAINER_CMD:-}" ]]; then echo "$CONTAINER_CMD"; return; fi
  if command -v finch >/dev/null 2>&1; then echo finch; return; fi
  if command -v docker >/dev/null 2>&1; then echo docker; return; fi
  echo "ERROR: neither finch nor docker found; install one or set CONTAINER_CMD" >&2
  exit 1
}

healthy() {
  [[ -f "$PORT_DIR/ca.pem" ]] || return 1
  curl -fsS --max-time 2 --cacert "$PORT_DIR/ca.pem" \
    "https://127.0.0.1:$PORT/__admin/health" >/dev/null 2>&1
}

running() { [[ -n "$("$CC" ps -q --filter "name=^${NAME}\$" 2>/dev/null)" ]]; }

build() {
  echo "Building $IMAGE with $CC from $DOCKERFILE_DIR ..." >&2
  "$CC" build -t "$IMAGE" "$DOCKERFILE_DIR"
}

start() {
  if healthy; then echo "aws-emulator already running on https://127.0.0.1:$PORT" >&2; return 0; fi
  if ! "$CC" image inspect "$IMAGE" >/dev/null 2>&1; then build || exit 1; fi
  "$CC" rm -f "$NAME" >/dev/null 2>&1 || true
  mkdir -p "$STATE_DIR"
  local user_args=()
  # Docker on Linux maps the container UID straight onto the bind mount; run as
  # the invoking user so the emulator can write ~/.aws/emulator.
  [[ "$CC" == docker && "$(uname -s)" == Linux ]] && user_args=(--user "$(id -u):$(id -g)")
  local tele_args=()
  [[ -n "${EMULATOR_TELEMETRY:-}" ]] && tele_args=(-e "EMULATOR_TELEMETRY=$EMULATOR_TELEMETRY")
  "$CC" run -d --name "$NAME" --memory=2g --memory-swap=2g \
    -p "127.0.0.1:$PORT:$PORT" \
    ${user_args[@]+"${user_args[@]}"} ${tele_args[@]+"${tele_args[@]}"} \
    -e HOME="$HOME" -v "$STATE_DIR:$STATE_DIR" \
    "$IMAGE" -p "$PORT" >/dev/null || exit 1
  local i
  for i in $(seq 1 60); do
    if healthy; then echo "aws-emulator running on https://127.0.0.1:$PORT (container $NAME)" >&2; return 0; fi
    sleep 1
  done
  echo "ERROR: emulator did not become healthy; last logs:" >&2
  "$CC" logs "$NAME" 2>&1 | tail -20 >&2
  exit 1
}

stop() { "$CC" rm -f "$NAME" >/dev/null 2>&1 && echo "stopped $NAME" >&2 || echo "$NAME not running" >&2; }

env_exports() {
  cat <<EOF
export AWS_ENDPOINT_URL=https://127.0.0.1:$PORT
export AWS_SHARED_CREDENTIALS_FILE=$PORT_DIR/emulator_credentials
export AWS_CONFIG_FILE=$PORT_DIR/config
export AWS_CA_BUNDLE=$PORT_DIR/ca.pem
export AWS_EC2_METADATA_DISABLED=true
export AWS_DISABLE_HOST_PREFIX_INJECTION=true
export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE
EOF
}

case "${1:-}" in
  env)    env_exports ;;
  start)  CC=$(container_cmd); start ;;
  stop)   CC=$(container_cmd); stop ;;
  build)  CC=$(container_cmd); build ;;
  logs)   CC=$(container_cmd); "$CC" logs "$NAME" ;;
  status) CC=$(container_cmd)
          if healthy; then echo "healthy: https://127.0.0.1:$PORT"
          elif running; then echo "container $NAME running but not healthy"; exit 1
          else echo "not running"; exit 1; fi ;;
  *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
