import Foundation
import Testing
@testable import HmunmawiStudio
@testable import HmunmawiStudioMedia

/// Runs only from scripts/studio-trial.sh, on a folder the developer names.
@Suite struct StudioTrialTests {
    private static let folder = ProcessInfo.processInfo.environment["HM_STUDIO_FOLDER"]
    private static let helper = ProcessInfo.processInfo.environment["HM_STUDIO_HELPER"]

    @Test(.enabled(if: folder != nil && helper != nil))
    func finishesTheNamedShort() async throws {
        let result = try await FinishingHelper.shared.finish(folder: URL(fileURLWithPath: Self.folder!), helper: URL(fileURLWithPath: Self.helper!))
        #expect(result.workSeconds <= 60)
        #expect(result.peakMemoryMB <= 1_024)
        #expect(result.truePeak.map { $0 <= Finisher.peakLimit } ?? true)
    }
}
