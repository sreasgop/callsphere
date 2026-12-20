# CallSphere Offline LAN Demo Runbook

Run CallSphere completely offline on a **Poco X6 5G hotspot** (or any Wi-Fi hotspot) with a **MacBook Air M5** serving the app, API, Socket.IO signaling, and local HTTPS on a single port (`8443`).

> **Why HTTPS is mandatory offline:** Mobile Chrome and Safari block microphone, camera, and E2EE Web Crypto (`crypto.subtle`) on plain `http://<LAN-IP>`. Because there is no internet for `cloudflared`, `scripts/start_lan_demo.sh` uses `mkcert` for a trusted local certificate and serves the pre-built `apps/web/dist/` bundle directly from Flask.

> **Offline fonts included:** `Inter` and `JetBrains Mono` `.woff2` files are self-hosted in `apps/web/public/fonts/` so typography renders identically with zero internet requests.

---

## 1. One-Time Prep on MacBook Air M5 (While You Still Have Internet)

```bash
git fetch origin
git checkout demo/offline-lan

# Install mkcert (local trusted CA) and optional terminal QR code printer
brew install mkcert qrencode
mkcert -install

# Install Python & frontend dependencies and build the static bundle
python3 -m venv .venv
.venv/bin/pip install -r server/requirements.txt
npm --prefix apps/web install
npm --prefix apps/web run build

# Ensure .env exists (use SQLite + In-Memory mode at demo time)
cp -n .env.example .env
```

---

## 2. Connect to the Poco X6 5G Hotspot

1. On the **Poco X6 5G**: enable **Portable Hotspot** (you can keep **Mobile Data OFF** for a pure offline test).
   - Tip: set band to **2.4 GHz or 5 GHz** (5 GHz is lower latency for video calls).
2. Connect the **MacBook Air M5** and all demo phones/laptops to the Poco hotspot.
   - On Android/iPhone clients, if prompted *"No internet connection — stay connected?"*, tap **Keep / Stay Connected** (and optionally turn off Mobile Data so phones do not try to leave the LAN).
3. On the MacBook Air, prevent sleep during the demo:
   ```bash
   caffeinate -d
   ```

---

## 3. Install the Local `mkcert` Root CA Once on Each Demo Device

First start the launcher with `--serve-ca` (this temporarily serves **only** the public `rootCA.pem`, never the private key):

```bash
./scripts/start_lan_demo.sh --serve-ca
```

It prints two URLs:
- CA download URL: `http://<MAC_IP>:8081/rootCA.pem`
- App URL: `https://<MAC_IP>:8443`

Install the CA on each demo device (takes ~15 seconds per device):

- **Android (Chrome / Poco / others):**
  1. Open `http://<MAC_IP>:8081/rootCA.pem` to download the file.
  2. Go to **Settings -> Security (or Passwords & Security) -> Encryption & credentials -> Install a certificate -> CA certificate -> Install anyway**, and pick `rootCA.pem`.
  3. Restart Chrome.
- **iPhone / iPad (Safari):**
  1. Open `http://<MAC_IP>:8081/rootCA.pem` in Safari and tap **Allow**.
  2. Go to **Settings -> Profile Downloaded -> Install**.
  3. Go to **Settings -> General -> About -> Certificate Trust Settings** and toggle **Full Trust ON** for `mkcert ...`.
- **Another Laptop (macOS / Windows):**
  - Copy `rootCA.pem` (or download from port `8081`), install into **Keychain Access -> System -> Always Trust** (macOS) or **Trusted Root Certification Authorities** (Windows).

Once every demo device trusts the CA, press `Ctrl+C` and restart **without** `--serve-ca` for the actual demo:

```bash
./scripts/start_lan_demo.sh
```

*(Optional flags: `--ip <IP>` if auto-detection picks the wrong interface, `--port <PORT>` to change `8443`, `--rebuild` after frontend changes.)*

---

## 4. 30-Second Pre-Demo Preflight Checklist

Do this **at least 15 minutes before** presenting:

1. **Hotspot client-to-client check (critical on Xiaomi/HyperOS):**
   - From a phone browser, open `https://<MAC_IP>:8443` and confirm the CallSphere landing page loads with the padlock (no certificate warning).
   - If the page times out, check macOS Firewall (**System Settings -> Network -> Firewall -> Options**) and allow incoming connections for Python.
2. **Create your demo accounts manually** on the exact `https://<MAC_IP>:8443` URL on each device (so each browser stores its E2EE keypair in IndexedDB for that origin). Leave **Email 2FA OFF** (no internet for SMTP).
3. **Make one test call & send one test E2EE message** between two devices on the hotspot:
   - Calls use `ICE_MODE=lan` (`ice_servers: []`, Host-only LAN candidates), so connections should establish almost instantly with zero external STUN/TURN stalls.
   - Verify both audio and video flow both ways.
4. **Check if Poco X6 5G isolates clients:**
   - If the web page loads (`Socket.IO Online`) but video stays black / never connects between two phones, HyperOS AP/client isolation is likely blocking direct peer-to-peer UDP.
   - **Instant Backup Plan:** Host the Wi-Fi network from a second laptop or different phone hotspot, reconnect all devices, and re-run `./scripts/start_lan_demo.sh` (it automatically detects the new IP and regenerates the certificate).
