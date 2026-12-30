import ChargerCore
import SwiftUI

// MARK: - Plain-Language Click-to-Explain Glossary

public enum GlossaryTerm: String, CaseIterable, Identifiable, Sendable {
    case vbus
    case ibus
    case pdo
    case rdo
    case pps
    case avs
    case epr
    case emarker
    case xid
    case orientation
    case pinLanes
    case dpAltMode
    case cRate
    case ccCv
    case cellImbalance
    case weightedRa
    case raTable
    case qmax
    case unconstrained
    case drp
    case droop
    case assertions
    case darkWake
    case thermalPressure
    case chie
    case aclc
    case heatProtection
    case calibration
    case powerNap
    case hibernate
    case scoreScope
    case chargerEfficiency
    case wasteHeatScope
    case sharedSource
    case cableDropComp
    case capMismatch
    case hardReset
    case shortDetect
    case i2cErr
    case srdoSrdy
    case permanentFailure
    case cellDisconnect
    case upoShutdown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .vbus: return "VBUS (Adapter Bus Voltage)"
        case .ibus: return "IBUS (Adapter Input Current)"
        case .pdo: return "PDO / APDO (Power Data Objects)"
        case .rdo: return "RDO (Request Data Object)"
        case .pps: return "SPR PPS (Programmable Power Supply)"
        case .avs: return "SPR / EPR AVS (Adjustable Voltage Supply)"
        case .epr: return "USB-PD 3.1 EPR (Extended Power Range)"
        case .emarker: return "Cable eMarker Chip (SOP')"
        case .xid: return "USB-IF XID Certification ID"
        case .orientation: return "CC1 / CC2 Plug Orientation"
        case .pinLanes: return "USB-C Pin & High-Speed Lanes"
        case .dpAltMode: return "DisplayPort Alternate Mode"
        case .cRate: return "Charging C-Rate"
        case .ccCv: return "CC / CV Charging Curve"
        case .cellImbalance: return "Cell Imbalance (ΔmV)"
        case .weightedRa: return "WeightedRa (Internal Resistance)"
        case .raTable: return "Ra00–Ra14 Impedance Curve"
        case .qmax: return "Qmax (Chemical Full Capacity)"
        case .unconstrained: return "Unconstrained Power Flag"
        case .drp: return "DRP (Dual-Role Power)"
        case .droop: return "Voltage Droop & R_eff (Stress Test)"
        case .assertions: return "Power & Sleep Assertions"
        case .darkWake: return "DarkWake (Background Wake)"
        case .thermalPressure: return "Thermal Pressure"
        case .chie: return "AppleSMC CHIE (Adapter Inhibit)"
        case .aclc: return "AppleSMC ACLC (MagSafe 3 LED)"
        case .heatProtection: return "Heat Protection (Auto-Pause)"
        case .calibration: return "Battery Fuel-Gauge Calibration"
        case .powerNap: return "macOS Power Nap"
        case .hibernate: return "Hibernate Mode"
        case .scoreScope: return "Scope of the A–F Charger Grade"
        case .chargerEfficiency: return "Mac DC-DC Stage Efficiency"
        case .wasteHeatScope: return "Session Waste Heat Estimate"
        case .sharedSource: return "Shared Multi-Port Power Source"
        case .cableDropComp: return "Cable-Drop Voltage Compensation"
        case .capMismatch: return "USB-PD Capability Mismatch"
        case .hardReset: return "USB-PD Hard Reset"
        case .shortDetect: return "Port Short-Circuit Detection"
        case .i2cErr: return "Port Controller I2C Bus Error"
        case .srdoSrdy: return "SRDO / SRDY Protocol Rejects"
        case .permanentFailure: return "Battery Permanent Failure (PF)"
        case .cellDisconnect: return "Battery Cell Disconnect Counter"
        case .upoShutdown: return "Shutdown Reason (UPO)"
        }
    }

    public var plainEnglish: String {
        switch self {
        case .vbus: return "The actual DC voltage arriving from your charger at your Mac's power port right now."
        case .ibus: return "The live electric current (in Amps) your Mac is drawing from the charger."
        case .pdo: return "The menu of voltage and current profiles your charger advertises to your Mac over USB-C."
        case .rdo: return "The exact power profile your Mac picked and requested from the charger's PDO menu."
        case .pps: return "A smart USB-PD 3.0 mode that lets phones and tablets fine-tune voltage in tiny 20 mV steps."
        case .avs: return "USB-PD 3.1/3.2 adjustable voltage supply that smoothly matches voltage to cut heat loss."
        case .epr: return "High-voltage USB-C power above 20V (28V, 36V, 48V) allowing 140W–240W charging."
        case .emarker: return "A tiny ID chip built inside 100W/240W and fast USB-C cables that tells your Mac the cable's safe current and data speed."
        case .xid: return "A unique compliance ID assigned by USB-IF to cables and chips that passed official certification testing."
        case .orientation: return "Which side of the reversible USB-C connector is active (CC1 = normal, CC2 = flipped 180°)."
        case .pinLanes: return "The four high-speed wire pairs (TX1/RX1/TX2/RX2) and sideband pins (SBU1/SBU2) carrying USB 3, Thunderbolt, or video."
        case .dpAltMode: return "Routes native DisplayPort monitor video directly over USB-C high-speed lanes alongside power."
        case .cRate: return "Charging speed relative to battery size: 1.0C fills an empty battery in ~1 hour; 0.5C takes ~2 hours."
        case .ccCv: return "Lithium batteries fast-charge at Constant Current (CC) up to ~80%, then slow down at Constant Voltage (CV) to prevent wear."
        case .cellImbalance: return "The voltage gap between the highest and lowest battery cell banks inside your Mac."
        case .weightedRa: return "The battery's internal electrical resistance (in milliohms). Older or worn cells have higher resistance and run hotter."
        case .raTable: return "A 15-point impedance profile measured by the gas gauge across the discharge curve from full to empty."
        case .qmax: return "The battery's true chemical capacity learned by the Texas Instruments gas gauge chip."
        case .unconstrained: return "Means the charger is plugged into a wall outlet with steady power, rather than a limited battery pack."
        case .drp: return "Dual-Role Power means the connected device (like a hub, monitor, or power bank) can both give and receive power."
        case .droop: return "How much charger voltage drops under heavy load, plus the combined resistance (R_eff) of charger + cable."
        case .assertions: return "Requests made by macOS apps to keep your display awake or prevent your Mac from sleeping."
        case .darkWake: return "Brief background wakeups while the lid is closed (for email, Find My, or network sync) that can drain battery overnight."
        case .thermalPressure: return "macOS's assessment of how close your Mac is to thermal throttling CPU, GPU, or charging speed."
        case .chie: return "An AppleSMC hardware switch that disconnects external AC pass-through so the Mac runs on battery while plugged in."
        case .aclc: return "An AppleSMC key controlling the color of the MagSafe 3 magnetic connector LED (auto, green, amber, off)."
        case .heatProtection: return "Automatically pauses battery charging if cells exceed your temperature limit to prevent permanent heat damage."
        case .calibration: return "A full charge/discharge cycle that re-syncs macOS's battery percentage estimate with the physical cell voltages."
        case .powerNap: return "Allows your Mac to periodically wake in sleep to check mail, iCloud, and Time Machine."
        case .hibernate: return "Controls whether sleep keeps RAM powered (mode 3) or writes RAM to SSD and powers off completely (mode 25)."
        case .scoreScope: return "Measures everything macOS can see on the USB-C / DC side: wattage headroom, USB-PD capabilities, negotiation faults, VBUS regulation, and adapter metadata."
        case .chargerEfficiency: return "Efficiency of the Mac's internal DC-DC charging circuit (and Apple's loss estimate), not the wall charger's AC-to-DC efficiency."
        case .wasteHeatScope: return "Energy lost as heat during Mac-side power conversion over this session (uses macOS loss telemetry when available, or an ~8% fallback estimate)."
        case .sharedSource: return "Indicates a multi-port charger that dynamically divides power across ports when more than one device is plugged in."
        case .cableDropComp: return "A smart charger feature that slightly raises output voltage as current rises so the voltage arriving at your Mac stays steady despite cable resistance."
        case .capMismatch: return "Counts times the Mac requested a USB-PD profile that the connected charger could not fully satisfy."
        case .hardReset: return "Counts full USB-PD protocol resets where VBUS briefly drops to 0V and renegotiates from scratch."
        case .shortDetect: return "Hardware safety trigger recording a short-circuit or abnormal impedance event on the USB-C / MagSafe port."
        case .i2cErr: return "Communication error between macOS and the Mac's internal USB-C port controller chip over the I2C bus."
        case .srdoSrdy: return "Rejected Source Request / Source Ready handshakes during USB-PD power negotiation."
        case .permanentFailure: return "A latched safety flag set by the battery management chip if cells suffer severe overvoltage, deep discharge, or thermal damage."
        case .cellDisconnect: return "Counts times the gas gauge detected an internal interruption or open circuit on one of the battery cell banks."
        case .upoShutdown: return "Records whether the Mac previously suffered an Unexpected Power Off (voltage collapse under load from a worn battery)."
        }
    }

    public var whyItMatters: String {
        switch self {
        case .vbus: return "If VBUS sags more than ±5% below the negotiated voltage, weak chargers or thin cables can cause disconnects."
        case .ibus: return "Cables without a 5A eMarker cap current at 3.0A (60W at 20V), slowing down 96W/140W MacBook Pros."
        case .pdo: return "More voltage steps (5/9/15/20V + PPS/EPR) mean the charger works well with phones, tablets, handhelds, and Macs."
        case .rdo: return "Confirms whether your Mac negotiated full speed or fell back to a slower contract due to a cable or hub limit."
        case .pps: return "Reduces charging heat on modern phones (Pixel, Galaxy, newer iPhones) compared to fixed 9V charging."
        case .avs: return "Improves power-adapter efficiency and lowers laptop chassis temperature during fast charging."
        case .epr: return "Required for 140W fast charging on 16-inch MacBook Pros; requires both an EPR charger and a 240W EPR cable."
        case .emarker: return "Without an eMarker chip, USB-PD safety rules lock any USB-C cable to 3A (60W max) regardless of charger wattage."
        case .xid: return "Helps distinguish genuinely certified cables from generic or mislabeled cables."
        case .orientation: return "If a cable charges slower on CC1 vs CC2 (tested via Flip Test), one side of the plug or port pins is worn or dirty."
        case .pinLanes: return "Shows whether your cable actually connects high-speed data/video lanes or is a basic 2.0 charge-only cable."
        case .dpAltMode: return "Explains whether a USB-C cable can drive an external 4K/6K monitor."
        case .cRate: return "Sustained high C-rates (>1C) generate heat; macOS adjusts C-rate dynamically to protect battery lifespan."
        case .ccCv: return "Explains why charging from 80% to 100% is intentionally much slower than 20% to 80% — this is normal, not a broken charger."
        case .cellImbalance: return "Large imbalance causes early shutdowns and lowers usable capacity because charging stops when the highest bank hits max voltage."
        case .weightedRa: return "Rising internal resistance is a deeper aging signal than cycle count alone, explaining sudden percentage drops under load."
        case .raTable: return "Spikes near the end of the curve indicate cell wear when the battery is low."
        case .qmax: return "Compares raw chemical capacity against what macOS exposes, showing how much safety buffer or degradation exists."
        case .unconstrained: return "Some hubs and power banks omit this flag, causing macOS to charge more conservatively."
        case .drp: return "Helps identify multi-port docks or power banks vs dedicated wall bricks."
        case .droop: return "Reveals counterfeit chargers or high-resistance cables that look fine at idle but collapse under real workload."
        case .assertions: return "Stuck assertions (like browser tabs or audio daemons) keep your Mac awake and silently drain the battery."
        case .darkWake: return "Excessive DarkWakes are the #1 cause of unexpected overnight battery drain while sleeping."
        case .thermalPressure: return "Serious or Critical pressure automatically slows charging to keep battery cells below safe thermal limits."
        case .chie: return "Used for opt-in Force Discharge when you want to bring a 100% battery down to 80% without unplugging."
        case .aclc: return "Lets you verify or customize the MagSafe 3 indicator light."
        case .heatProtection: return "Heat above 40°C combined with high charge voltage is the fastest accelerator of lithium-ion capacity loss."
        case .calibration: return "Fixes jumpy battery percentages or a wide gap between macOS SoC and hardware cell SoC."
        case .powerNap: return "Turning Power Nap off on battery noticeably reduces overnight sleep drain."
        case .hibernate: return "Mode 3 (default) wakes instantly; mode 25 uses almost zero sleep battery at the cost of slower wake."
        case .scoreScope: return "No macOS software can test AC electrical isolation, UL/ETL safety compliance, charger brick surface temperature, or oscilloscope ripple (mVpp). Always buy safety-certified bricks."
        case .chargerEfficiency: return "True AC-to-DC wall efficiency requires an external AC power meter; this reading still reveals unusually high DC conversion losses inside the Mac."
        case .wasteHeatScope: return "Helps compare relative heat generated during fast charging vs light top-offs, though brick AC-to-DC heat is separate."
        case .sharedSource: return "Plugging a phone into a second port on a shared brick can cause a brief 1–2s USB-PD renegotiation or lower your Mac's wattage."
        case .cableDropComp: return "Keep VBUS within +5% of nominal while compensating for cable resistance — a strong sign of a quality power supply."
        case .capMismatch: return "Occasional mismatches happen with low-wattage bricks; frequent mismatches with a high-wattage brick point to a bad cable or hub."
        case .hardReset: return "Boot-cumulative since restart. New resets during a live session mean the charger or cable is dropping power or failing handshakes."
        case .shortDetect: return "Any new ShortDetect event warrants inspecting the USB-C port and cable pins immediately for debris, moisture, or damage."
        case .i2cErr: return "Isolated counts after sleep/wake are usually benign; steadily rising counts suggest a noisy hub, cable, or port controller issue."
        case .srdoSrdy: return "Rising rejects mean the charger isn't responding cleanly to USB-PD contract updates."
        case .permanentFailure: return "Any non-zero value means the battery pack has tripped a hardware safety lock and requires service."
        case .cellDisconnect: return "Rising counts indicate a failing battery cell tab or loose internal battery connector."
        case .upoShutdown: return "Non-zero UPO counts alongside high WeightedRa resistance signal the battery can no longer handle peak CPU/GPU bursts."
        }
    }

    public var healthyRange: String {
        switch self {
        case .vbus: return "Within ±5% of negotiated voltage (e.g. 19.0–21.0 V for a 20V contract)."
        case .ibus: return "Up to 3.0A on standard cables; up to 5.0A on eMarked 100W/240W cables."
        case .pdo: return "Ideal Mac charger: 5V, 9V, 15V, 20V (+ 28V EPR for 16\" Pro) + PPS/AVS."
        case .rdo: return "Capability Mismatch = false; operating power ≥ your Mac's fast-charge target."
        case .pps: return "3.3–11V or 3.3–21V at 3A–5A."
        case .avs: return "9–20V (SPR AVS) or 15–28V/48V (EPR AVS)."
        case .epr: return "28V @ 5A (140W) or up to 48V @ 5A (240W)."
        case .emarker: return "5A / 20V (100W) or 5A / 50V (240W) for full-speed MacBook Pro charging."
        case .xid: return "Non-zero XID indicates a registered USB-IF certification ID."
        case .orientation: return "CC1 and CC2 should negotiate identical voltage and wattage."
        case .pinLanes: return "Active TX/RX lanes appear when USB 3, Thunderbolt, or DisplayPort devices are attached."
        case .dpAltMode: return "2 or 4 active lanes depending on simultaneous USB 3 data usage."
        case .cRate: return "0.5C–1.2C during fast CC charge; <0.3C during CV taper above 80%."
        case .ccCv: return "Fast CC below ~78% SoC; smooth CV taper 78%–100%."
        case .cellImbalance: return "≤ 15 mV Balanced · 16–40 mV Mild Spread · > 40 mV Needs Balancing."
        case .weightedRa: return "50–100 mΩ healthy on MacBook Pro; > 150 mΩ indicates aged cells."
        case .raTable: return "Smooth curve across banks; wide spread between banks signals uneven aging."
        case .qmax: return "≥ 80% of Design Capacity is considered healthy by Apple."
        case .unconstrained: return "True for dedicated wall chargers."
        case .drp: return "False for wall chargers; True for docks, monitors, and power banks."
        case .droop: return "≤ 5% voltage droop and R_eff ≤ 450 mΩ for a healthy charger + cable."
        case .assertions: return "0–2 assertions when idle; check long-running PreventUserIdleSystemSleep entries."
        case .darkWake: return "Overnight sleep drain under 0.5–1.0% per hour is healthy."
        case .thermalPressure: return "Nominal or Fair during normal use."
        case .chie: return "0x00 = Normal charging; 0x08 = Adapter inhibited (force discharge)."
        case .aclc: return "0x01 = macOS Auto (default)."
        case .heatProtection: return "Recommended pause threshold: 39–41°C."
        case .calibration: return "Run once every 1–3 months if using an 80% charge limit."
        case .powerNap: return "Off on battery for minimal sleep drain."
        case .hibernate: return "Mode 3 (Safe Sleep) is Apple's default for MacBooks."
        case .scoreScope: return "High A grade + Stress-Verified + reputable UL/ETL/TÜV certified charger = complete confidence."
        case .chargerEfficiency: return "≥ 85–93% is typical for Apple Silicon DC-DC charging stages."
        case .wasteHeatScope: return "Lower waste heat % means cooler charging; check Live Telemetry for raw ChargerEfficiency."
        case .sharedSource: return "False for dedicated single-port bricks; True for multi-port GaN chargers and docks."
        case .cableDropComp: return "VBUS staying steady or rising ≤ +2–3% under load (never exceeding +5%)."
        case .capMismatch: return "0 new mismatches during an active session."
        case .hardReset: return "0 new hard resets during an active session (boot-cumulative history is normal if old devices caused it)."
        case .shortDetect: return "0 (any new count requires checking the cable and port)."
        case .i2cErr: return "0 new errors during normal charging."
        case .srdoSrdy: return "0/0 new rejects during an active session."
        case .permanentFailure: return "0 (Healthy / No safety lock)."
        case .cellDisconnect: return "0 (All cell banks solidly connected)."
        case .upoShutdown: return "0 (No unexpected power-off events)."
        }
    }
}

/// Compact, zero-clutter inline `?` button that explains advanced terms on click.
struct HelpPopoverButton: View {
    let term: GlossaryTerm
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(L10n.tr("Explain %@", term.title))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(term.title)
                    .font(.headline)
                Text(term.plainEnglish)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.tr("Why it matters"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(term.whyItMatters)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.tr("Rule of thumb"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(term.healthyRange)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.green)
                }
            }
            .padding(14)
            .frame(width: 300, alignment: .leading)
        }
    }
}

/// Label paired cleanly with a click-to-explain `?` popover button.
struct ExplainedLabel: View {
    let text: String
    let term: GlossaryTerm
    let font: Font

    init(_ text: String, term: GlossaryTerm, font: Font = .subheadline) {
        self.text = text
        self.term = term
        self.font = font
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(font)
            HelpPopoverButton(term: term)
        }
    }
}
