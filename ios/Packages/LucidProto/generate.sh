#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROTO_DIR="$(cd "$SCRIPT_DIR/../../../proto" && pwd)"
OUT_DIR="$SCRIPT_DIR/Sources/LucidProto"

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/*.pb.swift "$OUT_DIR"/*.grpc.swift

PATH="/opt/homebrew/bin:$PATH" protoc \
  -I "$PROTO_DIR" \
  --swift_out="$OUT_DIR" \
  --swift_opt=Visibility=Public \
  --grpc-swift-2_out="$OUT_DIR" \
  --grpc-swift-2_opt=Visibility=Public,Client=true,Server=false \
  "$PROTO_DIR"/login_session.proto \
  "$PROTO_DIR"/vehicle_state_service.proto \
  "$PROTO_DIR"/charging_service.proto \
  "$PROTO_DIR"/sentry_service.proto \
  "$PROTO_DIR"/trip_service.proto \
  "$PROTO_DIR"/user_profile_service.proto \
  "$PROTO_DIR"/salesforce_service.proto

echo "Generated LucidProto Swift sources in $OUT_DIR:"
ls -lh "$OUT_DIR"
