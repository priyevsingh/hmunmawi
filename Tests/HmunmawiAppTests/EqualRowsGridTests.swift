import AppKit
import SwiftUI
import Testing
@testable import HmunmawiApp

@MainActor
@Suite struct EqualRowsGridTests {

    // MARK: width sanitizing — the 1.7.10 reopen trap

    @Test func saneWidthTurnsNilNaNAndInfinityIntoAFiniteFallback() {
        #expect(EqualRowsPlanning.saneWidth(nil) == EqualRowsPlanning.fallbackWidth)
        #expect(EqualRowsPlanning.saneWidth(.infinity) == EqualRowsPlanning.fallbackWidth)
        #expect(EqualRowsPlanning.saneWidth(-.infinity) == EqualRowsPlanning.fallbackWidth)
        #expect(EqualRowsPlanning.saneWidth(.nan) == EqualRowsPlanning.fallbackWidth)
        #expect(EqualRowsPlanning.saneWidth(0) == 0)
        #expect(EqualRowsPlanning.saneWidth(-40) == 0)
        #expect(EqualRowsPlanning.saneWidth(800) == 800)
        #expect(EqualRowsPlanning.saneWidth(.greatestFiniteMagnitude) == EqualRowsPlanning.maxWidth)
        #expect(EqualRowsPlanning.saneWidth(nil).isFinite)
    }

    @Test func columnCountNeverTrapsOnDegenerateWidths() {
        let widths: [CGFloat] = [
            0, -1, 1, 200, 400, 800, 814, 1200, 10_000,
            .infinity, -.infinity, .nan, .greatestFiniteMagnitude,
        ]
        for width in widths {
            let cols = EqualRowsPlanning.columnCount(width: width, minWidth: 400, spacing: 14)
            #expect(cols >= 1)
            let cell = EqualRowsPlanning.cellWidth(rowWidth: width, itemCount: 2, spacing: 14)
            #expect(cell.isFinite && cell >= 0)
        }
        // And with a nil/unspecified proposal, after saneWidth.
        let cols = EqualRowsPlanning.columnCount(
            width: EqualRowsPlanning.saneWidth(nil), minWidth: 400, spacing: 14)
        #expect(cols >= 1)
    }

    @Test func columnCountMatchesTheOriginalFitRuleForFiniteWidths() {
        // Int((width + spacing) / (minWidth + spacing)), at least 1.
        #expect(EqualRowsPlanning.columnCount(width: 0, minWidth: 400, spacing: 14) == 1)
        #expect(EqualRowsPlanning.columnCount(width: 200, minWidth: 400, spacing: 14) == 1)
        #expect(EqualRowsPlanning.columnCount(width: 800, minWidth: 400, spacing: 14) == 1)
        #expect(EqualRowsPlanning.columnCount(width: 814, minWidth: 400, spacing: 14) == 2)
        #expect(EqualRowsPlanning.columnCount(width: 1600, minWidth: 400, spacing: 14) == 3)
        #expect(EqualRowsPlanning.columnCount(width: 0, minWidth: 0, spacing: 0) == 1)
        #expect(EqualRowsPlanning.columnCount(width: 500, minWidth: .nan, spacing: .infinity) == 1)
    }

    @Test func cellWidthIsFiniteAndNonNegativeEvenForAShortOrEmptyRow() {
        #expect(EqualRowsPlanning.cellWidth(rowWidth: 828, itemCount: 2, spacing: 14) == 407)
        #expect(EqualRowsPlanning.cellWidth(rowWidth: 400, itemCount: 1, spacing: 14) == 400)
        #expect(EqualRowsPlanning.cellWidth(rowWidth: 0, itemCount: 3, spacing: 14) == 0)
        #expect(EqualRowsPlanning.cellWidth(rowWidth: .infinity, itemCount: 0, spacing: 14).isFinite)
        #expect(EqualRowsPlanning.cellWidth(rowWidth: .nan, itemCount: 4, spacing: 14) >= 0)
    }

    // MARK: row planning

    @Test func emptyGridProducesNoRows() {
        #expect(EqualRowsPlanning.rows(count: 0, fullWidth: [], columns: 2).isEmpty)
        #expect(EqualRowsPlanning.rows(count: 0, fullWidth: [true], columns: 0).isEmpty)
    }

    @Test func aSingleItemIsOneFullRow() {
        #expect(EqualRowsPlanning.rows(count: 1, fullWidth: [false], columns: 2) == [0..<1])
        #expect(EqualRowsPlanning.rows(count: 1, fullWidth: [true], columns: 3) == [0..<1])
        #expect(EqualRowsPlanning.rows(count: 1, fullWidth: [], columns: 2) == [0..<1])
    }

    @Test func mixedFullWidthAndNormalItemsKeepFullWidthItemsOnTheirOwnRow() {
        let rows = EqualRowsPlanning.rows(count: 5, fullWidth: [false, true, false, false, true], columns: 2)
        #expect(rows == [0..<1, 1..<2, 2..<4, 4..<5])
    }

    @Test func allFullWidthItemsEachGetTheirOwnRow() {
        let rows = EqualRowsPlanning.rows(count: 3, fullWidth: [true, true, true], columns: 4)
        #expect(rows == [0..<1, 1..<2, 2..<3])
    }

    @Test func zeroOrNegativeColumnsStillLayOutAsOneColumn() {
        #expect(EqualRowsPlanning.rows(count: 3, fullWidth: [false, false, false], columns: 0) == [0..<1, 1..<2, 2..<3])
        #expect(EqualRowsPlanning.rows(count: 2, fullWidth: [false, false], columns: -3) == [0..<1, 1..<2])
    }

    // MARK: live SwiftUI layout — would have trapped in 1.7.10

    @Test func sizeThatFitsDoesNotTrapOnNilZeroNarrowHugeOrInfiniteWidth() {
        struct Sample: View {
            var body: some View {
                EqualRowsGrid(minWidth: 400, spacing: 14) {
                    Text("One").frame(minHeight: 20)
                    Text("Two").frame(minHeight: 30)
                    Text("Wide table").gridFullWidth().frame(minHeight: 24)
                    Text("Four").frame(minHeight: 16)
                }
            }
        }

        // fittingSize proposes an unconstrained / infinite width — the reopen crash in 1.7.10.
        let unconstrained = NSHostingView(rootView: Sample())
        unconstrained.frame = .zero
        let fitted = unconstrained.fittingSize
        #expect(fitted.width.isFinite && fitted.height.isFinite)
        #expect(fitted.width >= 0 && fitted.height >= 0)

        for width in [CGFloat(0), 1, 200, 800, 1600] {
            let host = NSHostingView(rootView: Sample().frame(width: width))
            host.frame = NSRect(x: 0, y: 0, width: max(width, 1), height: 4000)
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            #expect(size.width.isFinite && size.height.isFinite)
        }

        let empty = NSHostingView(rootView: EqualRowsGrid { EmptyView() })
        empty.frame = .zero
        #expect(empty.fittingSize.width.isFinite)

        let single = NSHostingView(rootView: EqualRowsGrid { Text("only") })
        #expect(single.fittingSize.height.isFinite)

        let allWide = NSHostingView(rootView: EqualRowsGrid {
            Text("A").gridFullWidth()
            Text("B").gridFullWidth()
        })
        #expect(allWide.fittingSize.height.isFinite)

        let huge = NSHostingView(rootView: Sample().frame(width: 10_000))
        huge.frame = NSRect(x: 0, y: 0, width: 10_000, height: 4000)
        huge.layoutSubtreeIfNeeded()
        #expect(huge.fittingSize.width.isFinite)
    }
}
