import SwiftUI

/// Session setup (docs/design/mind/screens/MindSetup.dc.html, screen 39) — type, duration,
/// sound, interval bell, "Record with Apple Watch". Starts from the last-chosen settings for
/// whichever type is initially selected (§3 "Laatst gekozen instellingen per type onthouden").
struct RDMindSetupScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var path: NavigationPath
    @State private var config: MindSessionConfig

    init(initialType: MindSessionType, path: Binding<NavigationPath>) {
        _config = State(initialValue: MindSettingsStore.shared.lastOrDefaultConfig(for: initialType))
        _path = path
    }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                typeSection
                durationCard
                optionsCard
                noticeRow
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.top, RDSpacing.md)
            .padding(.bottom, 120)
        }
        .background(RDColor.background)
        .safeAreaInset(edge: .bottom) {
            startButton
        }
        .navigationTitle("New session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private var typeSection: some View {
        VStack(alignment: .leading, spacing: RDSpacing.sm) {
            Text("Type").font(RDFont.captionBold()).foregroundStyle(RDColor.muted).padding(.leading, RDSpacing.xs)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(MindSessionType.allCases) { type in
                    Button {
                        config = MindSettingsStore.shared.lastOrDefaultConfig(for: type)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(type.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            Text(type.hint).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .padding(.horizontal, 14)
                        .background(RDColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(config.type == type ? RDColor.mind : .clear, lineWidth: 2)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var durationCard: some View {
        RDCard {
            HStack {
                Text("Duration").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Spacer()
                Text(durationHint).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(MindDuration.allCases, id: \.self) { duration in
                    Button { config.duration = duration } label: {
                        Text(duration.label)
                            .font(RDFont.bodyBold())
                            .frame(height: 44)
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(config.duration == duration ? RDColor.onPrimary : RDColor.mutedAlt)
                            .background(config.duration == duration ? RDColor.primary : RDColor.background)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var durationHint: String {
        config.duration == .openEnded ? "Open-ended · stop when you want" : "\(config.duration.rawValue) minutes"
    }

    private var optionsCard: some View {
        RDListCard {
            NavigationLink {
                MindSoundPicker(selection: $config.sound)
            } label: {
                optionRow(title: "Sound", value: config.sound.title)
            }
            RDRowDivider().padding(.leading, RDSpacing.lg)
            NavigationLink {
                MindIntervalBellPicker(selection: $config.intervalBell)
            } label: {
                optionRow(title: "Interval bell", value: config.intervalBell.title)
            }
            RDRowDivider().padding(.leading, RDSpacing.lg)
            Toggle(isOn: $config.recordWithWatch) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record with Apple Watch").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("Heart rate during the session").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            .tint(RDColor.mind)
            .padding(.horizontal, RDSpacing.lg)
            .frame(minHeight: 60)
        }
    }

    private func optionRow(title: String, value: String) -> some View {
        HStack {
            Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Spacer()
            Text(value).font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(RDColor.muted)
        }
        .frame(minHeight: 52)
        .padding(.horizontal, RDSpacing.lg)
    }

    private var noticeRow: some View {
        HStack(alignment: .top, spacing: RDSpacing.sm) {
            Image(systemName: "info.circle").foregroundStyle(RDColor.muted)
            Text("Saved as mindful minutes in Apple Health, so it also counts in Apple's Mindfulness app.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .padding(.horizontal, RDSpacing.xs)
    }

    private var startButton: some View {
        Button {
            MindSettingsStore.shared.saveLastConfig(config)
            path.append(RDMindRoute.session(config))
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                Text(config.duration == .openEnded ? "Start" : "Start · \(config.duration.rawValue) min")
            }
            .font(RDFont.headline())
            .foregroundStyle(RDColor.onPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: RDMetrics.primaryButtonHeight)
            .background(RDColor.primary)
            .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.bottom, RDSpacing.md)
        .background(RDColor.hudPanel).background(.ultraThinMaterial)
    }
}

private struct MindSoundPicker: View {
    @Binding var selection: MindSound
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(MindSound.allCases, id: \.self) { sound in
            Button {
                selection = sound
                dismiss()
            } label: {
                HStack {
                    Text(sound.title).foregroundStyle(RDColor.ink)
                    Spacer()
                    if sound == selection { Image(systemName: "checkmark").foregroundStyle(RDColor.mind) }
                }
            }
        }
        .navigationTitle("Sound")
    }
}

private struct MindIntervalBellPicker: View {
    @Binding var selection: MindIntervalBell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(MindIntervalBell.allCases, id: \.self) { bell in
            Button {
                selection = bell
                dismiss()
            } label: {
                HStack {
                    Text(bell.title).foregroundStyle(RDColor.ink)
                    Spacer()
                    if bell == selection { Image(systemName: "checkmark").foregroundStyle(RDColor.mind) }
                }
            }
        }
        .navigationTitle("Interval bell")
    }
}
