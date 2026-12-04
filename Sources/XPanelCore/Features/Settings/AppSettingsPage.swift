import Foundation
import SwiftUI

struct AppSettingsPage: View {
    @Environment(ThemeStore.self) var theme
    var onRelaunch: () -> Void = {}
    @State private var language = AppLanguage.selected
    @AppStorage(ControlSocket.enabledKey) private var controlEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L("common.settings"), subtitle: L("settings.subtitle"))
                .frame(maxWidth: 820, alignment: .leading)
            DSScroll {
                VStack(alignment: .leading, spacing: Space.gap) {
                    SettingsCard(title: L("settings.theme.title"), subtitle: L("settings.theme.subtitle")) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 18)], spacing: 18) {
                            ForEach(AppTheme.all) { t in
                                ThemeCard(t: t, selected: theme.current.id == t.id)
                                    .pressable(t.name, id: "theme:\(t.id)", selected: theme.current.id == t.id) {
                                        withAnimation(.easeOut(duration: 0.2)) { theme.current = t }
                                    }
                            }
                        }
                    }
                    SettingsCard(title: L("settings.language.title"), subtitle: L("settings.language.subtitle")) {
                        VStack(alignment: .leading, spacing: 12) {
                            Segmented(selection: $language, options: AppLanguage.allCases.map { ($0, languageTitle($0)) })
                                .onChange(of: language) { AppLanguage.selected = language }
                            if language != AppLanguage.atLaunch {
                                HStack(spacing: 12) {
                                    Text("settings.language.restartHint")
                                        .font(Typo.caption).foregroundStyle(theme.current.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 12)
                                    Button("settings.language.restart", action: onRelaunch)
                                }
                            }
                        }
                    }
                    SettingsCard(title: L("settings.lock.title"), subtitle: L("settings.lock.subtitle")) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("settings.lock.toggle").font(Typo.label).foregroundStyle(theme.current.ink)
                                Text("settings.lock.hint")
                                    .font(Typo.caption).foregroundStyle(theme.current.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 12)
                            Toggle("", isOn: Bindable(theme).requireUnlock).labelsHidden().accessibilityLabel(Text("settings.lock.toggle"))
                        }
                    }
                    controlCard
                }
                .padding(.horizontal, Space.page).padding(.bottom, Space.page)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var controlCard: some View {
        SettingsCard(title: L("settings.control.title"), subtitle: L("settings.control.subtitle")) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("settings.control.toggle").font(Typo.label).foregroundStyle(theme.current.ink)
                    Text("settings.control.hint")
                        .font(Typo.caption).foregroundStyle(theme.current.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle("", isOn: $controlEnabled).labelsHidden().accessibilityLabel(Text("settings.control.toggle"))
            }
            if controlEnabled {
                Field(L("settings.control.socket"), hint: L("settings.control.socket.hint")) {
                    CopyField(text: ControlSocket.defaultPath)
                }
            }
        }
    }

    /// Названия языков — на самих языках, чтобы их можно было найти при любом интерфейсе
    private func languageTitle(_ l: AppLanguage) -> String {
        switch l {
        case .system: return L("settings.language.system")
        case .en: return L("settings.language.en")
        case .ru: return L("settings.language.ru")
        }
    }
}

struct ThemeCard: View {
    @Environment(ThemeStore.self) var theme
    let t: AppTheme
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(t.accent.opacity(0.9)).frame(width: 30, height: 6)
                        Capsule().fill(t.muted.opacity(0.5)).frame(width: 24, height: 5)
                        Capsule().fill(t.muted.opacity(0.5)).frame(width: 28, height: 5)
                        Spacer()
                    }
                    .padding(8)
                    .frame(width: 50, alignment: .leading)
                    .frame(maxHeight: .infinity)
                    .background(t.sidebar)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle().trim(from: 0, to: 0.7).stroke(t.accent, lineWidth: 3).frame(width: 16, height: 16)
                                .rotationEffect(.degrees(-90))
                            Capsule().fill(t.ink.opacity(0.7)).frame(width: 30, height: 5)
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(t.surface, in: RoundedRectangle(cornerRadius: 5))
                        RoundedRectangle(cornerRadius: 5).fill(t.surface).frame(height: 18)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(t.canvas)
                }
            }
            .frame(height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? t.accent : theme.current.line, lineWidth: selected ? 2.5 : 1))
            HStack {
                Text(t.name).font(Typo.label).foregroundStyle(theme.current.ink)
                Spacer()
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(t.accent) }
            }
            Text(t.note).font(Typo.caption).foregroundStyle(theme.current.muted).lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}
