# ios_kgatewaylib

iOS BLE library for configuring **KGateway** devices (Wi-Fi / Ethernet provisioning, MQTT/HTTP parameters, certificates, reboot, OTA URL).

Encrypted LocalSec (AES-128-GCM) is **required**. Legacy plaintext firmware is not supported.

- GitHub: https://github.com/kkmhogen/ios_kgatewaylib
- License: MIT

## Requirements

- Xcode 15+
- iOS 15.0+
- CocoaPods

## Installation (local pod)

```text
ios_kgatewaylib/
  kgatewaylib/   # library
  Example/       # demo
```

In your app `Podfile`:

```ruby
platform :ios, '15.0'
use_frameworks!

target 'YourApp' do
  pod 'kgatewaylib', :path => '../ios_kgatewaylib'
end
```

Then run `pod install` and open the generated `.xcworkspace`.

Or clone this repository and run the Example:

```bash
cd Example
pod install
open kgatewaylib.xcworkspace
```

## Permissions

Add to your app `Info.plist`:

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>This app needs Bluetooth to scan and configure nearby KGateway devices.</string>
```

## Main classes

| Class | Role |
| --- | --- |
| `KGatewayMgr` | BLE scan / adapter state |
| `KGatewayDevice` | GATT connect, LocalSec auth, JSON config |
| `LocalSecCrypto` / `LocalSecSession` | AES-GCM session (used internally) |

Typical flow:

```text
scan → connectEnhanced → setLocalPassword → authenticate → startConfig(json) → disconnect
```

> On iOS, CoreBluetooth does not expose the BLE MAC address. Use the **Wi-Fi MAC** from the advertisement packet as the stable device id. `KGatewayDevice.uuidString` is the CoreBluetooth peripheral UUID used for the GATT connection.

## Quick start

### 1. Scan

```swift
import kgatewaylib

let mgr = KGatewayMgr.sharedBeaconManager()
mgr.delegate = self
mgr.startScanning(nil, minRssi: -100)   // all gateways, or pass a Wi-Fi MAC filter
// ...
mgr.stopScanning()

func onBeaconDiscovered(_ beacons: [KGatewayDevice]) {
    // beacons[i].name, wifiMac, wifiIpAddress, rssi
}
```

### 2. Connect and authenticate

```swift
let device = beacons[0]
device.setLocalPassword("0000000000000000") // label / user password
device.connectEnhanced(20, delegate: self)

func onConnStateChange(_ device: KGatewayDevice, state: KGConnState, evt: KGConnectionEvent) {
    if state == .connected {
        device.authenticate { ok, _, error in
            if !ok {
                device.disconnect() // wrong password → error 131
                return
            }
            // ready for startConfig(...)
        }
    }
}
```

### 3. Send JSON commands

`startConfig` encrypts the JSON automatically after auth.

**Sequence numbers:** do **not** hard-code `seq` in app JSON. `LocalSecSession` assigns a strictly increasing `seq` for hello, auth, and every subsequent command in the window.

**Provision Wi-Fi**

```json
{
  "msg": "config",
  "reboot": 1,
  "common": { "network_type": 1 },
  "wifi": {
    "type": 0,
    "ssid": "WiFi_2G_Test",
    "password": "741852963",
    "dhcp": 1
  }
}
```

**Provision Ethernet**

```json
{
  "msg": "config",
  "reboot": 1,
  "common": { "network_type": 0 }
}
```

**Read parameters**

```json
{ "msg": "getPara" }
```

MQTT / HTTP / cert / reboot / upgrade examples are in the Example app (`DeviceViewController`).

```swift
device.startConfig(["msg": "getPara"]) { ok, data, error in
    if ok, let data = data,
       let json = try? JSONSerialization.jsonObject(with: data) {
        print(json)
    }
}
```

## Security notes

- Default factory password (when none programmed): `0000000000000000`
- Key derivation: `PBKDF2-HMAC-SHA256(password UTF-8, salt, 10000)` → 16-byte AES key
- Do **not** store only the derived key; salt comes from each `hello` response. Persist the password string (encrypt it in production apps).
- This demo stores the password in plain `UserDefaults` for simplicity.

## Demo app

The `Example` target shows:

1. **Main** – saved device list, periodic BLE presence scan
2. **Add device** – Wi-Fi / Ethernet provisioning for unconfigured gateways (`IP = 0.0.0.0`)
3. **Device configuration** – MQTT / HTTP / certificate / reboot / OTA URL samples
4. For the complete KGateway JSON parameter configuration command set, please contact our sales team

UI language is English.

## Scope (v1)

| Included | Not included |
| --- | --- |
| BLE encrypted config | HTTP / LAN LocalSec |
| Wi-Fi / Ethernet provision | LTE (UI reserved only) |
| MQTT / HTTP / cert / reboot / OTA URL | Batch config, QR scan, password change, EspTouch, Nordic DFU |

## Author

hogen, hogen@kkmcn.com
