import ChargerCore
import SwiftUI

/// Smooth, zero-jitter 24-hour battery usage bar chart.
/// Uses a fixed-height inspection header and continuous hover/drag mapping across the full chart width
/// so sliding across bars never shifts layout vertically or flickers in inter-bar gaps.
struct UsageHistoryBarChart: View {
    let buckets: [UsageHistoryBucket]
    let height: CGFloat
    @State private var selectedIndex: Int?

    init(buckets: [UsageHistoryBucket], height: CGFloat = 56) {
        self.buckets = buckets
        self.height = height
    }

    private var activeBucket: UsageHistoryBucket? {
        guard let idx = selectedIndex, buckets.indices.contains(idx) else { return nil }
        return buckets[idx]
    }

    private var loggedBucketCount: Int {
        buckets.filter(\.hasData).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Fixed-height header strip prevents vertical layout jumps while scrubbing.
            headerRow
                .frame(height: 15, alignment: .leading)

            GeometryReader { geo in
                let count = max(1, buckets.count)
                let spacing: CGFloat = 2
                let totalSpacing = CGFloat(max(0, count - 1)) * spacing
                let barWidth = max(2, (geo.size.width - totalSpacing) / CGFloat(count))

                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(Array(buckets.enumerated()), id: \.element.id) { idx, bucket in
                        let isSelected = (selectedIndex == idx)
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(trackColor(for: bucket, isSelected: isSelected))
                                .frame(width: barWidth, height: geo.size.height)

                            if bucket.hasData {
                                let frac = CGFloat(min(100, max(3, bucket.socPercent))) / 100.0
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(barColor(for: bucket, isSelected: isSelected))
                                    .frame(width: barWidth, height: max(2, geo.size.height * frac))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let location):
                        selectedIndex = bucketIndex(forX: location.x, width: geo.size.width)
                    case .ended:
                        selectedIndex = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            selectedIndex = bucketIndex(forX: value.location.x, width: geo.size.width)
                        }
                        .onEnded { _ in
                            selectedIndex = nil
                        }
                )
            }
            .frame(height: height)

            HStack {
                Text("-24h")
                Spacer()
                Text("-12h")
                Spacer()
                Text("Now")
            }
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var headerRow: some View {
        if let bucket = activeBucket {
            HStack(spacing: 5) {
                Text(bucket.timestamp.formatted(date: .omitted, time: .shortened))
                    .foregroundStyle(.primary)
                Text("·")
                    .foregroundStyle(.tertiary)
                if bucket.hasData {
                    Text("\(bucket.socPercent)%")
                        .fontWeight(.semibold)
                        .foregroundStyle(bucket.socPercent <= 20 ? .orange : .green)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(bucket.isOnAC ? "AC Power" : "On Battery")
                        .foregroundStyle(bucket.isOnAC ? .green : .secondary)
                } else {
                    Text("No pmset log data")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .font(.system(.caption2, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
        } else {
            HStack(spacing: 5) {
                if let latest = buckets.last(where: \.hasData) {
                    Text("Now \(latest.socPercent)% · \(latest.isOnAC ? "AC" : "Battery")")
                        .foregroundStyle(.secondary)
                    if loggedBucketCount < buckets.count {
                        Text("· \(loggedBucketCount * 30 / 60)h logged")
                            .foregroundStyle(.tertiary)
                    }
                } else {
                    Text("No 24h pmset history found")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Hover or drag to scrub")
                    .foregroundStyle(.tertiary)
            }
            .font(.system(.caption2, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
        }
    }

    private func bucketIndex(forX x: CGFloat, width: CGFloat) -> Int? {
        guard !buckets.isEmpty, width > 0 else { return nil }
        let clampedX = min(max(0, x), width - 0.001)
        let idx = Int((clampedX / width) * CGFloat(buckets.count))
        return min(buckets.count - 1, max(0, idx))
    }

    private func trackColor(for bucket: UsageHistoryBucket, isSelected: Bool) -> Color {
        if !bucket.hasData {
            return isSelected
                ? Color.accentColor.opacity(0.22)
                : Color(nsColor: .separatorColor).opacity(0.14)
        }
        if bucket.isOnAC {
            return Color.green.opacity(0.18)
        }
        return Color(nsColor: .separatorColor).opacity(0.32)
    }

    private func barColor(for bucket: UsageHistoryBucket, isSelected: Bool) -> Color {
        if isSelected { return .accentColor }
        if bucket.socPercent <= 20 { return .orange }
        return .green
    }
}
