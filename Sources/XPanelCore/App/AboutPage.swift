import AppKit
import SwiftUI

struct AboutPage: View {
    @EnvironmentObject var theme: ThemeStore
    let updates: AppUpdates

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L("app.about"), subtitle: L("app.about.summary"))
                .frame(maxWidth: 820, alignment: .leading)
            DSScroll {
                Card {
                    HStack(spacing: 16) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable().frame(width: 58, height: 58)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: "XPanel").font(Typo.heading).foregroundStyle(theme.current.ink)
                            if !updates.version.isEmpty {
                                Text("app.about.version \(updates.version)")
                                    .font(Typo.body).foregroundStyle(theme.current.muted)
                            }
                        }
                        Spacer(minLength: 8)
                        if updates.configured {
                            Button(updates.updateAvailable ? L("updates.available") : L("updates.check")) { updates.check() }
                        }
                    }
                }
                .padding(.horizontal, Space.page).padding(.bottom, Space.page)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
