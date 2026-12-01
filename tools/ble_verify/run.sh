#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="/tmp/kgateway_ble_verify"
swiftc -O -framework CoreBluetooth -framework CryptoKit -framework Security \
  -import-objc-header /dev/null \
  "$DIR/main.swift" -o "$OUT" 2>/tmp/kgateway_ble_verify_compile.log || {
  # CommonCrypto needs bridging; compile via temporary module
  cat > /tmp/kgateway_bridge.h <<'EOF'
#import <CommonCrypto/CommonCrypto.h>
EOF
  swiftc -O -framework CoreBluetooth -framework CryptoKit -framework Security \
    -import-objc-header /tmp/kgateway_bridge.h \
    "$DIR/main.swift" -o "$OUT"
}
echo "Running BLE verify..."
"$OUT" "$@"
