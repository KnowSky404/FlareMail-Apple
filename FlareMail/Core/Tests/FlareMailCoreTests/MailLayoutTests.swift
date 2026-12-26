import Foundation
import Testing
@testable import FlareMailCore

@Test func mailLayoutDefaultsMatchExistingReader() {
    let layout = MailLayout()
    #expect(!layout.compact && layout.sideBySide && layout.width == .automatic)
    #expect(layout.listWidth(available: 760, iPad: true, regular: true, accessibility: false) == 318)
    #expect(layout.listWidth(available: 1000, iPad: true, regular: true, accessibility: false) == 360)
    #expect(layout.listWidth(available: 1500, iPad: true, regular: true, accessibility: false) == 400)
}

@Test func mailLayoutNeverForcesSplitAndReservesReaderSpace() {
    for choice in MailLayout.Width.allCases {
        var layout = MailLayout()
        layout.width = choice
        for width: CGFloat in [759, 760, 840, 1060, 1366] {
            let value = layout.listWidth(available: width, iPad: true, regular: true, accessibility: false)
            if width < 760 {
                #expect(value == nil)
            } else {
                #expect((318...480).contains(value ?? 0))
                #expect(width - (value ?? width) - 1 >= 400)
            }
            #expect(layout.listWidth(available: width, iPad: false, regular: true, accessibility: false) == nil)
            #expect(layout.listWidth(available: width, iPad: true, regular: false, accessibility: false) == nil)
            #expect(layout.listWidth(available: width, iPad: true, regular: true, accessibility: true) == nil)
        }
        layout.sideBySide = false
        #expect(layout.listWidth(available: 1366, iPad: true, regular: true, accessibility: false) == nil)
        #expect(layout.width == choice)
    }
}

@Test func mailLayoutDensityAndWidthAreIndependent() {
    var layout = MailLayout()
    layout.compact = true
    layout.width = .wide
    #expect(layout.listWidth(available: 1366, iPad: true, regular: true, accessibility: false) == 480)
    #expect(layout.listWidth(available: 760, iPad: true, regular: true, accessibility: false) == 359)
    layout.width = .narrow
    #expect(layout.listWidth(available: 1366, iPad: true, regular: true, accessibility: false) == 318)
    #expect(layout.compact)
}
