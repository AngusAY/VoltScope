# VoltScope

**VoltScope** is a native macOS precision bench instrument for inspecting USB-PD / MagSafe 3 chargers, cables, port controllers, battery cells, AppleSMC sensors, and system power diagnostics — with an opt-in Active Hardware Charge Limiter.

- **Website**: [voltscope.angusay.org](https://voltscope.angusay.org)
- **Downloads**: [GitHub Releases](https://github.com/AngusAY/VoltScope/releases) (Universal Apple Silicon & Intel, macOS 14+)

## Highlights

- **100% Read-Only by Default**: Full charger telemetry, 32-bit USB-PD 3.0/3.1/3.2 (SPR/EPR/PPS/AVS) PDO & RDO decoding, 3-bank battery cell forensics (`CellVoltage`, `Qmax`, `WeightedRa`, `Ra00`–`Ra14`), `AppleSMC` sensors (`TB0T`/`TB1T`/`TB2T`, `PDTR`, `PSTR`, `VD0R`, `ID0R`, `BC1V`–`BC3V`), and `IOPM` power assertions run with **zero `sudo`** and **zero background network traffic** by default.
- **Built-In Update Checker**: Manual **VoltScope → Check for Updates…** (plus an opt-in daily check toggle in Settings → General, OFF by default) queries GitHub Releases directly with zero third-party telemetry.
- **Transparent 0–100 (S–F) Charger Quality Rubric**:
  - **Power Headroom for This Mac (35 pts)**: Max negotiated wattage vs your Mac model's fast-charge target (customizable in Settings).
  - **USB-PD Capability & Modernity (25 pts)**: Voltage ladder (5/9/15/20V + 28V+ EPR bonus), programmable supply (SPR PPS / SPR AVS / EPR AVS), PD spec revision, dedicated wall power (`Unconstrained Power`).
  - **Protocol & Negotiation Integrity (15 pts)**: Zero capability mismatches, hard resets, short detects, overcurrent events, SRDO/SRDY rejects, or ILIM/slow-charge backoffs.
  - **Live Electrical Quality & Stability (15 pts)**: VBUS regulation/sag vs PDO nominal voltage (±5% USB-PD tolerance), `ChargerEfficiency` / `AdapterEfficiencyLoss`, zero mid-session resets or thermal limits, plus Stress Test results.
  - **Identity & Transparency (10 pts)**: Valid USB-PD metadata (Manufacturer, Name/Model, VID/PID, Serial/AdapterID, port authentication, dedicated vs shared port).
- **Charging Intelligence**: Active bottleneck explainer, CC/CV phase & C-rate profiler, 50/80/100% ETA & drain-while-plugged detector, session Wh / waste-heat / electricity-cost integrator, 30s Load & Voltage-Sag Stress Test, Cable A/B & USB-C Flip Test wizards, and Device Compatibility Matrix.
- **Opt-In Active Hardware Charge Limiter**: Behind Settings → Charge Limiter, backed by the auditable `voltscope-smc` helper with runtime SMC key probing, Sailing Mode hysteresis, Force Discharge (`CHIE`), MagSafe 3 LED control (`ACLC`), and 1-click **Emergency Reset SMC Charging**.
- **Graceful Cross-Mac Degradation**: Supports Apple Silicon (M1–M4+) and Intel Macs; unavailable IORegistry nodes or SMC keys render cleanly as *"Not reported by this Mac"* instead of fake zeros.

## Install

Download the latest universal `.dmg` or `.zip` from [voltscope.angusay.org](https://voltscope.angusay.org) or [GitHub Releases](https://github.com/AngusAY/VoltScope/releases), then drag **VoltScope.app** to `/Applications`.

> **First-launch note (ad-hoc signed builds)**: Pre-built releases are currently ad-hoc signed without an Apple Developer ID certificate. If macOS Gatekeeper blocks the first launch, either Right-Click → **Open** or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/VoltScope.app
> ```

## Build & Run

Requires macOS 14+ and Swift 6+.

```bash
# Run unit tests + live read-only IOKit/SMC smoke tests
swift test

# Build release app bundle (dist/VoltScope.app) with embedded CLI & SMC helpers
./scripts/build-app.sh

# Build universal release + DMG/ZIP/SHA-256 artifacts
./scripts/build-app.sh --universal --version 1.0.0 --package

# Verify code signature
codesign --verify --deep --strict dist/VoltScope.app

# Launch app
open dist/VoltScope.app
```

## CLI Usage

```bash
# Human-readable summary (default-ON serial redaction with --redact)
./dist/VoltScope.app/Contents/Helpers/voltscope-cli --summary

# Structured JSON snapshot (for Raycast, SketchyBar, scripts)
./dist/VoltScope.app/Contents/Helpers/voltscope-cli --json --redact

# Decoded USB-PD PDO/APDO & active RDO table
./dist/VoltScope.app/Contents/Helpers/voltscope-cli --pdos

# Battery cell bank & SMC thermal forensics
./dist/VoltScope.app/Contents/Helpers/voltscope-cli --battery

# Read-only SMC status (no sudo required)
./dist/VoltScope.app/Contents/Helpers/voltscope-smc status --json
```

## Known macOS Hardware Limits

- macOS does not expose raw non-PD proprietary charging handshakes (Qualcomm QC, VOOC/SuperVOOC, UFCS) or raw SOP' eMarker vendor strings beyond what `AppleTCController` / `IOPortTransportStateCC` reports.
- Some SMC charge-control keys (`CHTE`, `CH0B`, `CH0C`, `CH0I`, `CHWA`, `BCLM`) vary by Mac model and macOS release (e.g., on macOS 27.3.1 / `Mac14,9`, `CH0J`/`CHLS` are privileged-gated while `CHIE` and `ACLC` are RW). VoltScope dynamically probes key capabilities before enabling hardware controls.
- Privacy: VoltScope makes **zero network requests by default**. Optional update checks query only `api.github.com` when triggered manually or opted into in Settings. Diagnostic exports redact serial numbers and hardware UUIDs by default.

## License

MIT — see [LICENSE](LICENSE).
