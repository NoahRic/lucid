import Charts
import SwiftUI

// MARK: - Trends API Models (matches watcher.js `/v1/trends`)

public enum TrendsRange: String, CaseIterable, Identifiable, Sendable {
    case day = "24h"
    case week = "7d"
    case month = "30d"
    case all = "all"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .day: return "24H"
        case .week: return "7D"
        case .month: return "30D"
        case .all: return "All"
        }
    }
}

public struct LucidTrendsResponse: Codable, Sendable {
    public let range: String
    public let generatedAt: String
    public let totalStoredSamples: Int
    public let oldestStoredTs: String?
    public let latestStoredTs: String?
    public let summary: TrendsSummary
    public let energyBreakdown: [TrendsEnergySlice]
    public let timeline: [TrendsPoint]
    public let efficiencyBySoc: [TrendsEfficiencyPoint]?
    public let drives: [TrendsDriveSession]
    public let charges: [TrendsChargeSession]
    public let climateRuns: [TrendsClimateSession]
}

public struct TrendsEfficiencyPoint: Codable, Identifiable, Sendable {
    public var id: String { "\(ts)-\(soc)" }
    public let ts: String
    public let soc: Double
    public let miPerKwh: Double
    public let miles: Double
    public let kwhUsed: Double
    public let extTempF: Double?
}

public struct TrendsSummary: Codable, Sendable {
    public let sampleCount: Int
    public let spanHours: Double
    public let startSoc: Int?
    public let endSoc: Int?
    public let deltaSoc: Double?
    public let milesDriven: Double
    public let drivingKwh: Double
    public let efficiencyMiPerKwh: Double?
    public let chargingAddedKwh: Double
    public let chargingSessionsCount: Int
    public let climateKwh: Double
    public let climateMinutes: Int
    public let idleDrainKwh: Double
    public let idleDrainPctPerDay: Double?
    public let avgExtTempF: Double?
    public let minExtTempF: Double?
    public let maxExtTempF: Double?
}

public struct TrendsEnergySlice: Codable, Identifiable, Sendable {
    public var id: String { category }
    public let category: String
    public let label: String
    public let kwh: Double
    public let pct: Double
}

public struct TrendsPoint: Codable, Identifiable, Sendable {
    public var id: String { ts }
    public let ts: String
    public let soc: Double?
    public let kwhr: Double?
    public let rangeMi: Int?
    public let inTempF: Double?
    public let extTempF: Double?
    public let setTempF: Double?
    public let rateKw: Double?
    public let odometerMi: Double?
    public let minCellTempC: Double?
    public let activity: String

    public var date: Date {
        LucidTrendsClient.parseISO(ts) ?? Date()
    }
}

public struct TrendsDriveSession: Codable, Identifiable, Sendable {
    public var id: String { startTs }
    public let startTs: String
    public let endTs: String
    public let durationMin: Int
    public let miles: Double
    public let kwhUsed: Double
    public let miPerKwh: Double?
    public let startSoc: Int?
    public let endSoc: Int?
    public let avgExtTempF: Double?
}

public struct TrendsChargeCurvePoint: Codable, Sendable {
    public let soc: Double?
    public let kw: Double?
}

public struct TrendsChargeSession: Codable, Identifiable, Sendable {
    public var id: String { startTs }
    public let startTs: String
    public let endTs: String
    public let durationMin: Int
    public let energyType: String
    public let startSoc: Int?
    public let endSoc: Int?
    public let addedKwh: Double
    public let peakKw: Double?
    public let avgKw: Double?
    public let curve: [TrendsChargeCurvePoint]?
}

public struct TrendsClimateSession: Codable, Identifiable, Sendable {
    public var id: String { startTs }
    public let startTs: String
    public let endTs: String
    public let durationMin: Int
    public let startInTempF: Double?
    public let peakInTempF: Double?
    public let endInTempF: Double?
    public let targetTempF: Double?
    public let avgExtTempF: Double?
    public let kwhUsed: Double?
    public let endReason: String?
}

// MARK: - Trends Client (Private Tailscale Hub + Offline Cache)

public enum LucidTrendsClient {
    private static let cacheKeyPrefix = "lucid_gravity_trends_cache_v1_"

    public static func parseISO(_ raw: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: raw)
    }

    public static func loadCached(range: TrendsRange) -> LucidTrendsResponse? {
        guard let data = UserDefaults.standard.data(forKey: cacheKeyPrefix + range.rawValue) else { return nil }
        return try? JSONDecoder().decode(LucidTrendsResponse.self, from: data)
    }

    public static func saveCached(_ response: LucidTrendsResponse, range: TrendsRange) {
        if let data = try? JSONEncoder().encode(response) {
            UserDefaults.standard.set(data, forKey: cacheKeyPrefix + range.rawValue)
        }
    }

    public static func fetch(range: TrendsRange, baseURL: String) async throws -> LucidTrendsResponse {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, let url = URL(string: "\(trimmed)/v1/trends?range=\(range.rawValue)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let decoded = try JSONDecoder().decode(LucidTrendsResponse.self, from: data)
        saveCached(decoded, range: range)
        return decoded
    }

    public static func demoTrends(range: TrendsRange) -> LucidTrendsResponse {
        let now = Date()
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        let points: [TrendsPoint] = (0..<24).map { idx in
            let d = now.addingTimeInterval(Double(idx - 23) * 3600)
            let activity: String
            let soc: Double
            let inTemp: Double
            let kw: Double
            if idx < 6 {
                activity = "charging"
                soc = 52 + Double(idx) * 4.8
                inTemp = 54
                kw = 9.4
            } else if idx == 7 {
                activity = "climate"
                soc = 80
                inTemp = 74.2
                kw = 0
            } else if idx >= 8 && idx <= 10 {
                activity = "driving"
                soc = 80 - Double(idx - 7) * 5.2
                inTemp = 72.0
                kw = 0
            } else if idx >= 17 && idx <= 19 {
                activity = "driving"
                soc = 64 - Double(idx - 16) * 4.5
                inTemp = 71.5
                kw = 0
            } else {
                activity = "idle"
                soc = idx < 17 ? 64.4 : 50.5
                inTemp = idx < 17 ? 63.0 : 58.0
                kw = 0
            }
            return TrendsPoint(
                ts: fmt.string(from: d),
                soc: soc,
                kwhr: soc * 1.18,
                rangeMi: Int(soc * 3.1),
                inTempF: inTemp,
                extTempF: 47.0 + sin(Double(idx) / 4.0) * 6.0,
                setTempF: 72.0,
                rateKw: kw,
                odometerMi: 1200 + Double(max(0, idx - 7)) * 3.5,
                minCellTempC: 11.0,
                activity: activity
            )
        }

        return LucidTrendsResponse(
            range: range.rawValue,
            generatedAt: fmt.string(from: now),
            totalStoredSamples: 420,
            oldestStoredTs: points.first?.ts,
            latestStoredTs: points.last?.ts,
            summary: TrendsSummary(
                sampleCount: points.count,
                spanHours: 23,
                startSoc: 52,
                endSoc: 50,
                deltaSoc: -1.5,
                milesDriven: 78.4,
                drivingKwh: 31.2,
                efficiencyMiPerKwh: 2.51,
                chargingAddedKwh: 33.4,
                chargingSessionsCount: 1,
                climateKwh: 1.4,
                climateMinutes: 32,
                idleDrainKwh: 0.6,
                idleDrainPctPerDay: 0.65,
                avgExtTempF: 49.2,
                minExtTempF: 41.0,
                maxExtTempF: 55.4
            ),
            energyBreakdown: [
                TrendsEnergySlice(category: "driving", label: "Driving", kwh: 31.2, pct: 94.0),
                TrendsEnergySlice(category: "climate", label: "Preconditioning", kwh: 1.4, pct: 4.2),
                TrendsEnergySlice(category: "idle", label: "Idle / Sleep", kwh: 0.6, pct: 1.8),
                TrendsEnergySlice(category: "charging", label: "Charging Added", kwh: 33.4, pct: 100),
            ],
            timeline: points,
            efficiencyBySoc: [
                TrendsEfficiencyPoint(ts: fmt.string(from: now.addingTimeInterval(-15 * 3600)), soc: 78, miPerKwh: 2.35, miles: 6.2, kwhUsed: 2.64, extTempF: 45),
                TrendsEfficiencyPoint(ts: fmt.string(from: now.addingTimeInterval(-14.6 * 3600)), soc: 72, miPerKwh: 2.48, miles: 12.4, kwhUsed: 5.0, extTempF: 46),
                TrendsEfficiencyPoint(ts: fmt.string(from: now.addingTimeInterval(-14.2 * 3600)), soc: 66, miPerKwh: 2.44, miles: 14.0, kwhUsed: 5.74, extTempF: 47),
                TrendsEfficiencyPoint(ts: fmt.string(from: now.addingTimeInterval(-5.8 * 3600)), soc: 61, miPerKwh: 2.65, miles: 11.2, kwhUsed: 4.23, extTempF: 51),
                TrendsEfficiencyPoint(ts: fmt.string(from: now.addingTimeInterval(-5.4 * 3600)), soc: 56, miPerKwh: 2.58, miles: 14.6, kwhUsed: 5.66, extTempF: 52),
                TrendsEfficiencyPoint(ts: fmt.string(from: now.addingTimeInterval(-5.0 * 3600)), soc: 51, miPerKwh: 2.62, miles: 15.4, kwhUsed: 5.88, extTempF: 53),
            ],
            drives: [
                TrendsDriveSession(
                    startTs: fmt.string(from: now.addingTimeInterval(-6 * 3600)),
                    endTs: fmt.string(from: now.addingTimeInterval(-5 * 3600)),
                    durationMin: 48,
                    miles: 41.2,
                    kwhUsed: 15.8,
                    miPerKwh: 2.61,
                    startSoc: 64,
                    endSoc: 50,
                    avgExtTempF: 52.1
                ),
                TrendsDriveSession(
                    startTs: fmt.string(from: now.addingTimeInterval(-15 * 3600)),
                    endTs: fmt.string(from: now.addingTimeInterval(-14 * 3600)),
                    durationMin: 42,
                    miles: 37.2,
                    kwhUsed: 15.4,
                    miPerKwh: 2.42,
                    startSoc: 80,
                    endSoc: 64,
                    avgExtTempF: 45.8
                ),
            ],
            charges: [
                TrendsChargeSession(
                    startTs: fmt.string(from: now.addingTimeInterval(-22 * 3600)),
                    endTs: fmt.string(from: now.addingTimeInterval(-18 * 3600)),
                    durationMin: 215,
                    energyType: "AC",
                    startSoc: 52,
                    endSoc: 80,
                    addedKwh: 33.4,
                    peakKw: 9.6,
                    avgKw: 9.3,
                    curve: nil
                ),
            ],
            climateRuns: [
                TrendsClimateSession(
                    startTs: fmt.string(from: now.addingTimeInterval(-16 * 3600)),
                    endTs: fmt.string(from: now.addingTimeInterval(-15.45 * 3600)),
                    durationMin: 33,
                    startInTempF: 54.0,
                    peakInTempF: 74.8,
                    endInTempF: 74.8,
                    targetTempF: 72.0,
                    avgExtTempF: 44.6,
                    kwhUsed: 1.4,
                    endReason: "TEMP_REACHED"
                ),
            ]
        )
    }
}

// MARK: - Native Swift Charts Trends View

struct TrendsView: View {
    @Bindable var viewModel: AppViewModel

    @State private var selectedRange: TrendsRange = .week
    @State private var data: LucidTrendsResponse?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var selectedSocDate: Date?

    private var unit: DistanceUnit { viewModel.prefs.unit }

    var body: some View {
        ZStack {
            LucidTheme.backgroundDeep.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    rangePicker

                    if let err = errorMessage, data == nil {
                        offlineCard(err)
                    } else if let trends = data {
                        if let err = errorMessage {
                            cachedBanner(err)
                        }
                        kpiSummaryGrid(trends.summary)
                        batteryTimelineCard(trends)
                        efficiencyBySocCard(trends)
                        energyBreakdownCard(trends)
                        thermalTrendCard(trends)
                        if !trends.drives.isEmpty {
                            drivesCard(trends.drives)
                        }
                        if !trends.charges.isEmpty {
                            chargesCard(trends.charges)
                        }
                        if !trends.climateRuns.isEmpty {
                            climateRunsCard(trends.climateRuns)
                        }
                        footerMeta(trends)
                    } else if isLoading {
                        ProgressView("Loading trends from iMac hub…")
                            .padding(.vertical, 60)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .refreshable {
                await loadTrends(force: true)
            }
        }
        .navigationTitle("Trends & Energy")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: selectedRange) {
            await loadTrends(force: false)
        }
    }

    // MARK: - Controls

    private var rangePicker: some View {
        HStack(spacing: 6) {
            ForEach(TrendsRange.allCases) { r in
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedRange = r
                        selectedSocDate = nil
                    }
                } label: {
                    Text(r.label)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(selectedRange == r ? LucidTheme.primaryButtonInk : LucidTheme.inkSecondary)
                        .background(selectedRange == r ? LucidTheme.goldBright : LucidTheme.surfaceSubtle)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .lucidCard(padding: 4, cornerRadius: 14)
    }

    // MARK: - KPI Summary Grid

    private func kpiSummaryGrid(_ s: TrendsSummary) -> some View {
        let effValue: String = {
            guard let eff = s.efficiencyMiPerKwh else { return "--" }
            if unit == .kilometers {
                let kmPerKwh = eff * 1.60934
                return String(format: "%.2f km/kWh", kmPerKwh)
            }
            return String(format: "%.2f mi/kWh", eff)
        }()
        let distValue: String = {
            if unit == .kilometers {
                return String(format: "%.0f km", s.milesDriven * 1.60934)
            }
            return String(format: "%.1f mi", s.milesDriven)
        }()
        let idleValue: String = {
            guard let pctDay = s.idleDrainPctPerDay else { return "--" }
            return String(format: "%.1f%%/day", pctDay)
        }()

        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
            spacing: 10
        ) {
            kpiTile(
                title: "Efficiency",
                value: effValue,
                subtitle: s.drivingKwh > 0 ? String(format: "%.1f kWh driven", s.drivingKwh) : "Needs a drive",
                symbol: "speedometer",
                tint: LucidTheme.goldBright
            )
            kpiTile(
                title: "Distance",
                value: distValue,
                subtitle: s.avgExtTempF.map { "Avg \(formattedTemp($0))" } ?? "\(s.sampleCount) samples",
                symbol: "road.lanes",
                tint: LucidTheme.inkPrimary
            )
            kpiTile(
                title: "Energy Added",
                value: String(format: "+%.1f kWh", s.chargingAddedKwh),
                subtitle: s.chargingSessionsCount == 1 ? "1 charge session" : "\(s.chargingSessionsCount) sessions",
                symbol: "bolt.fill",
                tint: LucidTheme.sage
            )
            kpiTile(
                title: "Idle Drain",
                value: idleValue,
                subtitle: s.idleDrainKwh > 0 ? String(format: "%.1f kWh parked", s.idleDrainKwh) : "Measuring sleep…",
                symbol: "moon.zzz.fill",
                tint: LucidTheme.cool
            )
        }
    }

    private func kpiTile(title: String, value: String, subtitle: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LucidTheme.inkSecondary)
            }
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(LucidTheme.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(LucidTheme.inkMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lucidCard(padding: 12, cornerRadius: 16)
    }

    // MARK: - Chart 1: Battery & Activity Timeline

    private func batteryTimelineCard(_ trends: LucidTrendsResponse) -> some View {
        let pts = trends.timeline.filter { $0.soc != nil }
        let selectedPoint: TrendsPoint? = {
            guard let target = selectedSocDate, !pts.isEmpty else { return nil }
            return pts.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Battery & Activity")
                        .font(.headline)
                        .foregroundStyle(LucidTheme.inkPrimary)
                    if let p = selectedPoint, let soc = p.soc {
                        Text("\(Int(floor(soc)))% · \(activityLabel(p.activity)) · \(shortTime(p.date))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(activityColor(p.activity))
                    } else {
                        Text("SoC % color-coded by Charging, Driving, Climate & Idle")
                            .font(.caption)
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                }
                Spacer()
            }

            if pts.count < 2 {
                collectingPlaceholder("Collecting passive samples every 5 min (45s when active). Check back shortly!")
            } else {
                let minSoc = max(0, (pts.compactMap(\.soc).min() ?? 0) - 6)
                let maxSoc = min(100, (pts.compactMap(\.soc).max() ?? 100) + 4)

                Chart {
                    ForEach(pts) { p in
                        if let soc = p.soc {
                            AreaMark(
                                x: .value("Time", p.date),
                                yStart: .value("Base", minSoc),
                                yEnd: .value("SoC", soc)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [LucidTheme.goldBright.opacity(0.24), LucidTheme.goldBright.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.monotone)

                            LineMark(
                                x: .value("Time", p.date),
                                y: .value("SoC", soc)
                            )
                            .foregroundStyle(LucidTheme.goldBright)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.monotone)

                            if p.activity != "idle" {
                                PointMark(
                                    x: .value("Time", p.date),
                                    y: .value("SoC", soc)
                                )
                                .foregroundStyle(activityColor(p.activity))
                                .symbolSize(24)
                            }
                        }
                    }

                    if let p = selectedPoint, let soc = p.soc {
                        RuleMark(x: .value("Selected", p.date))
                            .foregroundStyle(LucidTheme.inkMuted.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        PointMark(x: .value("Selected", p.date), y: .value("SoC", soc))
                            .foregroundStyle(activityColor(p.activity))
                            .symbolSize(55)
                    }
                }
                .chartYScale(domain: minSoc...maxSoc)
                .chartXSelection(value: $selectedSocDate)
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(LucidTheme.borderHairline)
                        AxisValueLabel {
                            if let v = val.as(Double.self) {
                                Text("\(Int(v))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(LucidTheme.inkMuted)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: selectedRange == .day ? .dateTime.hour() : .dateTime.month(.abbreviated).day())
                            .font(.caption2)
                            .foregroundStyle(LucidTheme.inkMuted)
                    }
                }
                .frame(height: 190)

                HStack(spacing: 14) {
                    legendDot("Charging", LucidTheme.sage)
                    legendDot("Driving", LucidTheme.goldBright)
                    legendDot("Climate", LucidTheme.heat)
                    legendDot("Idle", LucidTheme.inkMuted)
                }
                .padding(.top, 2)
            }
        }
        .lucidCard()
    }

    // MARK: - Chart 1B: Battery % vs. Efficiency (mi/kWh)

    private func efficiencyBySocCard(_ trends: LucidTrendsResponse) -> some View {
        let pts = (trends.efficiencyBySoc ?? []).sorted { $0.soc > $1.soc }
        let unitLabel = unit == .kilometers ? "km/kWh" : "mi/kWh"
        let convert: (Double) -> Double = { v in unit == .kilometers ? v * 1.60934 : v }
        let avgEff = trends.summary.efficiencyMiPerKwh.map(convert)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Battery % vs. Efficiency")
                        .font(.headline)
                        .foregroundStyle(LucidTheme.inkPrimary)
                    Text("Driving efficiency (\(unitLabel)) across battery SoC %")
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                }
                Spacer()
                if let avg = avgEff {
                    Text(String(format: "Avg %.2f", avg))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(LucidTheme.goldBright)
                }
            }

            if pts.isEmpty {
                collectingPlaceholder("Take a drive (> 1 mi) to plot efficiency across Battery %.")
            } else {
                let minSoc = max(0, (pts.map(\.soc).min() ?? 0) - 5)
                let maxSoc = min(100, (pts.map(\.soc).max() ?? 100) + 5)
                let effs = pts.map { convert($0.miPerKwh) }
                let minY = max(0, (effs.min() ?? 1.0) - 0.5)
                let maxY = (effs.max() ?? 3.5) + 0.5

                Chart {
                    if let avg = avgEff {
                        RuleMark(y: .value("Avg", avg))
                            .foregroundStyle(LucidTheme.goldBright.opacity(0.45))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    ForEach(pts) { p in
                        let val = convert(p.miPerKwh)
                        LineMark(
                            x: .value("Battery %", p.soc),
                            y: .value(unitLabel, val)
                        )
                        .foregroundStyle(LucidTheme.sage)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.monotone)

                        PointMark(
                            x: .value("Battery %", p.soc),
                            y: .value(unitLabel, val)
                        )
                        .foregroundStyle(LucidTheme.sage)
                        .symbolSize(34)
                    }
                }
                .chartXScale(domain: minSoc...maxSoc, range: .plotDimension(startPadding: 0, endPadding: 0))
                .chartYScale(domain: minY...maxY)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { val in
                        AxisValueLabel {
                            if let v = val.as(Double.self) {
                                Text("\(Int(v.rounded()))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(LucidTheme.inkMuted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(LucidTheme.borderHairline)
                        AxisValueLabel {
                            if let v = val.as(Double.self) {
                                Text(String(format: "%.1f", v))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(LucidTheme.inkMuted)
                            }
                        }
                    }
                }
                .frame(height: 175)
            }
        }
        .lucidCard()
    }

    // MARK: - Chart 2: Energy Breakdown

    private func energyBreakdownCard(_ trends: LucidTrendsResponse) -> some View {
        let consumption = trends.energyBreakdown.filter { $0.category != "charging" }
        let maxKwh = max(1.0, trends.energyBreakdown.map(\.kwh).max() ?? 1.0)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Energy Usage Breakdown")
                    .font(.headline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Spacer()
                let totalOut = consumption.reduce(0) { $0 + $1.kwh }
                Text(String(format: "%.1f kWh used", totalOut))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LucidTheme.inkSecondary)
            }

            VStack(spacing: 10) {
                ForEach(trends.energyBreakdown) { slice in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(activityColor(slice.category))
                                    .frame(width: 8, height: 8)
                                Text(slice.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(LucidTheme.inkPrimary)
                            }
                            Spacer()
                            if slice.category == "charging" {
                                Text(String(format: "+%.2f kWh", slice.kwh))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(LucidTheme.sage)
                            } else {
                                Text(String(format: "%.2f kWh (%.0f%%)", slice.kwh, slice.pct))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(LucidTheme.inkPrimary)
                            }
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(LucidTheme.socBarTrack)
                                Capsule()
                                    .fill(activityColor(slice.category))
                                    .frame(width: max(slice.kwh > 0 ? 6 : 0, geo.size.width * min(1, slice.kwh / maxKwh)))
                            }
                        }
                        .frame(height: 7)
                    }
                }
            }
        }
        .lucidCard()
    }

    // MARK: - Chart 3: Cabin & Exterior Thermal Trend

    private func thermalTrendCard(_ trends: LucidTrendsResponse) -> some View {
        let pts = trends.timeline.filter { $0.inTempF != nil || $0.extTempF != nil }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cabin & Exterior Temperature")
                    .font(.headline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Text("Tracks preconditioning ramps & ambient temperature")
                    .font(.caption)
                    .foregroundStyle(LucidTheme.inkSecondary)
            }

            if pts.count < 2 {
                collectingPlaceholder("Waiting for multiple temperature samples…")
            } else {
                let allTemps = pts.flatMap { [$0.inTempF, $0.extTempF].compactMap { $0 }.map(displayTempValue) }
                let minT = (allTemps.min() ?? 40) - 4
                let maxT = (allTemps.max() ?? 80) + 4

                Chart {
                    ForEach(pts) { p in
                        if let inF = p.inTempF {
                            LineMark(
                                x: .value("Time", p.date),
                                y: .value("Temp", displayTempValue(inF)),
                                series: .value("Series", "Cabin")
                            )
                            .foregroundStyle(LucidTheme.heat)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.monotone)
                        }
                        if let extF = p.extTempF {
                            LineMark(
                                x: .value("Time", p.date),
                                y: .value("Temp", displayTempValue(extF)),
                                series: .value("Series", "Exterior")
                            )
                            .foregroundStyle(LucidTheme.cool)
                            .lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                            .interpolationMethod(.monotone)
                        }
                    }
                }
                .chartYScale(domain: minT...maxT)
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(LucidTheme.borderHairline)
                        AxisValueLabel {
                            if let v = val.as(Double.self) {
                                Text("\(Int(v.rounded()))°")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(LucidTheme.inkMuted)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: selectedRange == .day ? .dateTime.hour() : .dateTime.month(.abbreviated).day())
                            .font(.caption2)
                            .foregroundStyle(LucidTheme.inkMuted)
                    }
                }
                .frame(height: 165)

                HStack(spacing: 14) {
                    legendDot("Cabin", LucidTheme.heat)
                    legendDot("Exterior", LucidTheme.cool)
                }
            }
        }
        .lucidCard()
    }

    // MARK: - Session Cards

    private func drivesCard(_ drives: [TrendsDriveSession]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent Drives")
                .font(.headline)
                .foregroundStyle(LucidTheme.inkPrimary)
            ForEach(Array(drives.prefix(8).enumerated()), id: \.element.id) { idx, d in
                if idx > 0 { Divider() }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        let distStr = unit == .kilometers
                            ? String(format: "%.1f km", d.miles * 1.60934)
                            : String(format: "%.1f mi", d.miles)
                        Text("\(distStr) · \(d.durationMin)m")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LucidTheme.inkPrimary)
                        Text("\(shortDateTime(d.startTs))\(d.avgExtTempF.map { " · \(formattedTemp($0))" } ?? "")")
                            .font(.caption)
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if let eff = d.miPerKwh {
                            let effStr = unit == .kilometers
                                ? String(format: "%.2f km/kWh", eff * 1.60934)
                                : String(format: "%.2f mi/kWh", eff)
                            Text(effStr)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(LucidTheme.goldBright)
                        }
                        Text(String(format: "%.1f kWh", d.kwhUsed))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(LucidTheme.inkMuted)
                    }
                }
            }
        }
        .lucidCard()
    }

    private func chargesCard(_ charges: [TrendsChargeSession]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent Charging Sessions")
                .font(.headline)
                .foregroundStyle(LucidTheme.inkPrimary)
            ForEach(Array(charges.prefix(8).enumerated()), id: \.element.id) { idx, c in
                if idx > 0 { Divider() }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        let socRange: String = {
                            if let a = c.startSoc, let b = c.endSoc { return "\(a)% → \(b)%" }
                            return "Session"
                        }()
                        Text("\(c.energyType) · \(socRange)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LucidTheme.inkPrimary)
                        Text("\(shortDateTime(c.startTs)) · \(c.durationMin)m")
                            .font(.caption)
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "+%.1f kWh", c.addedKwh))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(LucidTheme.sage)
                        if let peak = c.peakKw {
                            Text(String(format: "Peak %.1f kW", peak))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(LucidTheme.inkMuted)
                        }
                    }
                }
            }
        }
        .lucidCard()
    }

    private func climateRunsCard(_ runs: [TrendsClimateSession]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent Preconditioning Runs")
                .font(.headline)
                .foregroundStyle(LucidTheme.inkPrimary)
            ForEach(Array(runs.prefix(8).enumerated()), id: \.element.id) { idx, r in
                if idx > 0 { Divider() }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        let tempPath: String = {
                            if let s = r.startInTempF, let p = r.peakInTempF {
                                return "\(formattedTemp(s)) → \(formattedTemp(p))"
                            }
                            return "Cabin Precondition"
                        }()
                        Text("\(tempPath) · \(r.durationMin)m")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LucidTheme.inkPrimary)
                        let reason = r.endReason.map { VehicleTelemetryRules.formatEnumLabel($0) } ?? ""
                        Text("\(shortDateTime(r.startTs))\(reason.isEmpty ? "" : " · \(reason)")")
                            .font(.caption)
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if let tgt = r.targetTempF {
                            Text("Target \(formattedTemp(tgt))")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(LucidTheme.heat)
                        }
                        if let kwh = r.kwhUsed, kwh > 0 {
                            Text(String(format: "%.1f kWh", kwh))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(LucidTheme.inkMuted)
                        }
                    }
                }
            }
        }
        .lucidCard()
    }

    // MARK: - Helpers

    private func offlineCard(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(LucidTheme.goldBright)
            Text("Trends Hub Unreachable")
                .font(.headline)
                .foregroundStyle(LucidTheme.inkPrimary)
            Text(message)
                .font(.caption)
                .foregroundStyle(LucidTheme.inkSecondary)
                .multilineTextAlignment(.center)
            Text("Ensure Tailscale is connected to reach \(viewModel.prefs.trendsHubURL).")
                .font(.caption2)
                .foregroundStyle(LucidTheme.inkMuted)
                .multilineTextAlignment(.center)
            Button("Retry") {
                Task { await loadTrends(force: true) }
            }
            .buttonStyle(.borderedProminent)
            .tint(LucidTheme.goldBright)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .lucidCard()
    }

    private func cachedBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LucidTheme.amber)
            Text("Showing cached trends · \(message)")
                .font(.caption)
                .foregroundStyle(LucidTheme.inkSecondary)
                .lineLimit(2)
            Spacer()
        }
        .padding(10)
        .background(LucidTheme.amberSoft)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func collectingPlaceholder(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(LucidTheme.inkMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 16)
    }

    private func footerMeta(_ trends: LucidTrendsResponse) -> some View {
        HStack {
            Text("\(trends.summary.sampleCount) samples in window · \(trends.totalStoredSamples) total stored")
            Spacer()
            if let latest = trends.latestStoredTs {
                Text("Updated \(shortTime(LucidTrendsClient.parseISO(latest) ?? Date()))")
            }
        }
        .font(.caption2)
        .foregroundStyle(LucidTheme.inkMuted)
        .padding(.horizontal, 4)
    }

    private func legendDot(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(LucidTheme.inkSecondary)
        }
    }

    private func activityColor(_ activity: String) -> Color {
        switch activity {
        case "charging": return LucidTheme.sage
        case "driving": return LucidTheme.goldBright
        case "climate": return LucidTheme.heat
        default: return LucidTheme.inkMuted
        }
    }

    private func activityLabel(_ activity: String) -> String {
        switch activity {
        case "charging": return "Charging"
        case "driving": return "Driving"
        case "climate": return "Preconditioning"
        default: return "Parked"
        }
    }

    private func displayTempValue(_ f: Double) -> Double {
        unit == .kilometers ? (f - 32.0) * 5.0 / 9.0 : f
    }

    private func formattedTemp(_ f: Double) -> String {
        if unit == .kilometers {
            return String(format: "%.1f°C", (f - 32.0) * 5.0 / 9.0)
        }
        return String(format: "%.0f°F", f)
    }

    private func shortTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df.string(from: date)
    }

    private func shortDateTime(_ raw: String) -> String {
        guard let d = LucidTrendsClient.parseISO(raw) else { return raw }
        let df = DateFormatter()
        df.dateFormat = "MMM d, h:mm a"
        return df.string(from: d)
    }

    private func loadTrends(force: Bool) async {
        if viewModel.isDemoMode {
            data = LucidTrendsClient.demoTrends(range: selectedRange)
            errorMessage = nil
            return
        }
        if !force, let cached = LucidTrendsClient.loadCached(range: selectedRange) {
            data = cached
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await LucidTrendsClient.fetch(
                range: selectedRange,
                baseURL: viewModel.prefs.trendsHubURL
            )
            data = fetched
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
