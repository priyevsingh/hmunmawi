import Foundation
import HmunmawiProtocol

extension OfficialSalesReport {
    public static func pluginEvent(day: String, totals: [String: SalesMath.Totals], at: Int64) -> PluginEvent {
        let apps = totals.values.sorted { ($0.units, $0.proceedsUSD, $0.name) > ($1.units, $1.proceedsUSD, $1.name) }
            .map { AppLine(name: $0.name, units: $0.units, proceedsUSD: $0.proceedsUSD, salesUSD: $0.salesUSD, countries: $0.countries ?? [:]) }
        return pluginEvent(day: day, apps: apps, at: at)
    }
}
