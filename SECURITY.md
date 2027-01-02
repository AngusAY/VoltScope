# Security & Hardware Safety Policy

## Read-Only Default Architecture

VoltScope performs all telemetry, USB-PD decoding, battery cell inspection, cable/port analysis, and AppleSMC sensor reads (`TB0T`–`TB2T`, `PDTR`, `PSTR`, `VD0R`, `ID0R`, `BC1V`–`BC3V`, `CH0R`) using **unprivileged read-only IOKit calls**. No root privileges, background daemons, or network access are required for monitoring or diagnostics.

## Opt-In Privileged SMC Helper (`voltscope-smc`)

Hardware charge limiting is **disabled by default** and gated behind explicit user opt-in in **Settings → Charge Limiter**.

1. **Minimal Surface**: `voltscope-smc` is a small, auditable Swift executable supporting only fixed subcommands: `probe`, `status`, `inhibit`, `discharge`, `magsafe-led`, and `reset`.
2. **Exact 80-Byte AppleSMC C-ABI**: All SMC calls use an explicit 80-byte `[UInt8]` buffer validated against `kSMCGetKeyInfo` prior to any write. No arbitrary SMC key writes are permitted.
3. **Runtime Capability Probing**: Because AppleSMC charge-control keys differ across Intel and Apple Silicon Macs and macOS versions (`BCLM`, `CH0B`, `CH0C`, `CH0I`, `CHTE`, `CH0J`, `CHLS`, `CHIE`, `ACLC`), `voltscope-smc probe --json` inspects key existence, data type, byte length, and RW attributes under root before enabling any control. If macOS restricts a key even under root, VoltScope reports it transparently and never fakes success.
4. **Anti-Brick Failsafes**:
   - **Emergency Reset SMC Charging**: `voltscope-smc reset` (or the 1-click button in Overview and Settings) restores all known inhibit/discharge/LED overrides (`CHIE`, `CH0B`, `CH0C`, `CHTE`, `CH0I`, `BCLM`, `ACLC`) to normal macOS defaults.
   - **Restore on Quit**: Optional guard that resets active charge overrides when VoltScope terminates.

## Privacy & Redaction

- Zero telemetry, analytics, or background network calls by default.
- Optional signed in-app update checks via Sparkle (EdDSA-verified, `VoltScope → Check for Updates…` or opt-in daily check in Settings → General, OFF by default) contact GitHub Releases (`github.com` / `api.github.com`) only when manually triggered or enabled.
- All exported Markdown/JSON diagnostic reports enable **Redact Serial Numbers** by default, masking adapter serial numbers, battery serials, and hardware identifiers.
