import SwiftUI
import AppKit
import UniformTypeIdentifiers

private let ink = Color(red: 0.055, green: 0.065, blue: 0.085)
private let muted = Color.white.opacity(0.48)
private let accent = Color(red: 0.76, green: 0.85, blue: 1)

struct SpaceWallView: View {
    @ObservedObject var model: AppModel
    @State private var dropTargeted = false

    var body: some View {
        ZStack(alignment: .top) {
            ink
            AmbientBackground().opacity(model.page == .home && model.selected != nil ? 0.35 : 1)
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 44).padding(.top, 45).padding(.bottom, 24)
                    .zIndex(2)
                Group {
                    switch model.page {
                    case .home: home
                    case .library: library
                    case .importVideo: importPage
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                footer
            }
            if dropTargeted {
                RoundedRectangle(cornerRadius: 22).fill(accent.opacity(0.13))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(accent, style: StrokeStyle(lineWidth: 2, dash: [10])))
                    .padding(12).allowsHitTesting(false)
            }
        }
        .preferredColorScheme(.dark)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted, perform: acceptDrop)
        .alert("SpaceWall", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .confirmationDialog("Remove this wallpaper?", isPresented: Binding(get: { model.pendingDeletion != nil }, set: { if !$0 { model.pendingDeletion = nil } }), titleVisibility: .visible) {
            Button("Remove from Library", role: .destructive) {
                if let wallpaper = model.pendingDeletion { Task { await model.delete(wallpaper) } }
                model.pendingDeletion = nil
            }
        } message: { Text("SpaceWall’s copy will be deleted. Your original video will stay where it is.") }
        .sheet(isPresented: $model.showingSettings) { settings }
    }

    private var header: some View {
        HStack(spacing: 18) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.12)))
                    Image(systemName: "sparkle").font(.system(size: 27, weight: .medium))
                }.frame(width: 46, height: 46)
                Text("SpaceWall").font(.system(size: 23, weight: .bold, design: .rounded)).tracking(-0.7)
            }
            Spacer()
            HStack(spacing: 4) {
                navigationTab("Home", page: .home)
                navigationTab("Library", page: .library)
            }
            .padding(5).background(.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.14)))
            Spacer()
            CircleAction(symbol: "plus", label: "Import videos", selected: model.page == .importVideo) { model.page = .importVideo }
            CircleAction(symbol: "slider.horizontal.3", label: "Settings") { model.showingSettings = true }
        }
    }

    private func navigationTab(_ title: String, page: AppPage) -> some View {
        Button { model.page = page } label: {
            Text(title).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(model.page == page ? ink : .white.opacity(0.72))
                .padding(.horizontal, 23).padding(.vertical, 11)
                .background { if model.page == page { Capsule().fill(Color.white.opacity(0.95)) } }
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    @ViewBuilder private var home: some View {
        if let wallpaper = model.selected {
            GeometryReader { viewport in
              ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    hero(wallpaper, height: max(280, min(440, viewport.size.height - 255)))
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Your collection").font(.system(size: 22, weight: .semibold)).tracking(-0.5)
                            Text("A little motion. A space that feels like you.").font(.system(size: 13)).foregroundStyle(muted)
                        }
                        Spacer()
                        Button { model.page = .library } label: {
                            HStack(spacing: 8) { Text("View library"); Image(systemName: "arrow.up.right") }
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                        }.buttonStyle(.plain)
                    }.padding(.horizontal, 44)
                    thumbnailStrip
                }.padding(.bottom, 28)
              }.scrollIndicators(.hidden)
            }
        } else {
            emptyHome
        }
    }

    private func hero(_ wallpaper: Wallpaper, height: CGFloat) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                Thumbnail(url: model.repository.thumbnailURL(for: wallpaper))
                if model.shouldShowLivePreview {
                    VideoPreview(url: model.repository.mediaURL(for: wallpaper), fit: model.document.fit,
                        paused: model.previewPaused, onFailure: {
                            model.previewPaused = true
                            model.errorMessage = "The preview could not play. Check that the saved video is readable."
                        })
                }
                LinearGradient(colors: [.black.opacity(0.02), .black.opacity(0.2), .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 15) {
                        HStack(spacing: 7) {
                            Circle().fill(accent).frame(width: 5, height: 5)
                            Text(model.document.activeID == wallpaper.id ? "ON YOUR DESKTOP" : "YOUR NEXT VIEW")
                                .font(.system(size: 10, weight: .bold)).tracking(2.4)
                        }.foregroundStyle(.white.opacity(0.7))
                        Text(wallpaper.title).font(.system(size: geometry.size.width < 900 ? 34 : 43, weight: .bold))
                            .tracking(-1.3).lineLimit(2).shadow(color: .black.opacity(0.2), radius: 12)
                        HStack(spacing: 12) {
                            Text(wallpaper.formatLabel)
                            Text("·")
                            Text(wallpaper.resolution)
                            Text("·")
                            Text(wallpaper.sizeLabel)
                            Text("·")
                            Text(wallpaper.durationLabel)
                        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                        HStack(spacing: 12) {
                            Button { Task { await model.apply(wallpaper) } } label: {
                                HStack(spacing: 10) {
                                    if model.isApplying { ProgressView().controlSize(.small).tint(ink) }
                                    Text(model.isApplying ? "Applying…" : "Apply wallpaper")
                                    Image(systemName: "arrow.up.right")
                                }
                            }.buttonStyle(PrimaryButton()).disabled(model.isDesktopBusy)
                            if model.document.activeID == wallpaper.id {
                                Button { model.togglePlayback() } label: {
                                    Image(systemName: model.document.manuallyPaused ? "play.fill" : "pause.fill")
                                        .frame(width: 40, height: 40)
                                }.buttonStyle(GlassButton()).help(model.document.manuallyPaused ? "Resume wallpaper" : "Pause wallpaper")
                                stopButton
                                if model.lockScreenEnabled && model.lockScreen.supported {
                                    lockScreenHeroBadge
                                }
                            }
                        }.padding(.top, 5)
                    }
                    Spacer(minLength: 20)
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.slash.fill")
                        Text("SOUND OFF").tracking(1.3)
                    }.font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                }.padding(34)
                VStack {
                    HStack {
                        Spacer()
                        CircleAction(symbol: model.previewPaused ? "play.fill" : "pause.fill", label: "Play or pause preview") { model.previewPaused.toggle() }
                    }
                    Spacer()
                }.padding(22)
            }
            .clipped().clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.09)))
        }
        .frame(height: height).padding(.horizontal, 26)
    }

    private var thumbnailStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 15) {
                ForEach(model.document.wallpapers) { wallpaper in
                    Button { model.select(wallpaper) } label: {
                        ZStack(alignment: .bottomLeading) {
                            Thumbnail(url: model.repository.thumbnailURL(for: wallpaper))
                            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                            Text(wallpaper.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(13)
                        }
                        .frame(width: 192, height: 115).clipped().clipShape(RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(model.selected?.id == wallpaper.id ? 0.85 : 0.1), lineWidth: model.selected?.id == wallpaper.id ? 2 : 1))
                        .padding(2)
                    }.buttonStyle(.plain)
                        .contextMenu { cardMenu(wallpaper) }
                        .accessibilityLabel("Preview \(wallpaper.title)")
                }
                Button { model.page = .importVideo } label: {
                    VStack(spacing: 9) { Image(systemName: "plus").font(.system(size: 22, weight: .light)); Text("Add a video").font(.system(size: 12)) }
                        .foregroundStyle(muted).frame(width: 150, height: 115)
                        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.16), style: StrokeStyle(dash: [5])))
                }.buttonStyle(.plain).padding(2)
            }.padding(.horizontal, 44)
        }.scrollIndicators(.hidden)
    }

    private var emptyHome: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            ZStack {
                Circle().fill(accent.opacity(0.035)).frame(width: 230, height: 230)
                Circle().stroke(accent.opacity(0.08)).frame(width: 230, height: 230)
                Circle().stroke(accent.opacity(0.1)).frame(width: 160, height: 160)
                RoundedRectangle(cornerRadius: 24).fill(LinearGradient(colors: [Color(red: 0.25, green: 0.33, blue: 0.49), ink], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 104, height: 104).rotationEffect(.degrees(-10))
                    .overlay(Image(systemName: "play.rectangle").font(.system(size: 36, weight: .ultraLight)).foregroundStyle(accent))
                    .shadow(color: accent.opacity(0.1), radius: 40)
                Image(systemName: "sparkle").font(.system(size: 18)).foregroundStyle(accent.opacity(0.65)).offset(x: 100, y: -55)
            }.padding(.bottom, 24)
            Text("Make room for a little wonder.").font(.system(size: 35, weight: .semibold)).tracking(-1.1)
            Text("Turn a video you love into a desktop that feels alive.")
                .font(.system(size: 15)).foregroundStyle(muted).padding(.top, 13)
            Button { model.page = .importVideo } label: {
                Label("Import your first video", systemImage: "plus")
            }.buttonStyle(PrimaryButton()).padding(.top, 29)
            Text("YOUR VIDEOS. YOUR SPACE.").font(.system(size: 9, weight: .medium)).tracking(2.6)
                .foregroundStyle(.white.opacity(0.25)).padding(.top, 24)
            Spacer(minLength: 35)
            HStack(spacing: 42) {
                feature("film.stack", "Bring your own videos")
                feature("speaker.slash", "Quiet by design")
                feature("internaldrive", "Always on your Mac")
            }.padding(.bottom, 38)
        }.frame(maxWidth: .infinity)
    }

    private func feature(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 8) { Image(systemName: symbol); Text(title) }
            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.36))
    }

    private var library: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 9) {
                        eyebrow("A SPACE OF YOUR OWN")
                        Text("Your library").font(.system(size: 35, weight: .semibold)).tracking(-1)
                        Text("\(model.document.wallpapers.count) \(model.document.wallpapers.count == 1 ? "wallpaper" : "wallpapers") · Stored on this Mac")
                            .font(.system(size: 13)).foregroundStyle(muted)
                    }
                    Spacer()
                    Button { model.page = .importVideo } label: { Label("Import video", systemImage: "plus") }
                        .buttonStyle(PrimaryButton())
                }.padding(.top, 24)
                if model.document.wallpapers.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "rectangle.stack").font(.system(size: 42, weight: .ultraLight)).foregroundStyle(.white.opacity(0.25))
                        Text("Your collection starts here").font(.system(size: 20, weight: .medium))
                        Text("Import a video and find it here, ready for your desktop.").foregroundStyle(muted)
                        Button("Choose a video") { model.chooseVideos() }.buttonStyle(PrimaryButton()).padding(.top, 8)
                    }.frame(maxWidth: .infinity).padding(.vertical, 115)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 390), spacing: 22)], alignment: .leading, spacing: 26) {
                        ForEach(model.document.wallpapers) { wallpaper in libraryCard(wallpaper) }
                    }
                }
            }.padding(.horizontal, 44).padding(.bottom, 40)
        }.scrollIndicators(.hidden)
    }

    private func libraryCard(_ wallpaper: Wallpaper) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { model.select(wallpaper); model.page = .home } label: {
                ZStack(alignment: .topTrailing) {
                    Thumbnail(url: model.repository.thumbnailURL(for: wallpaper))
                    if model.document.activeID == wallpaper.id {
                        Label("Active", systemImage: "waveform").font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule()).padding(11)
                    }
                }.frame(height: 165).clipped().clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.1)))
            }.buttonStyle(.plain).accessibilityLabel("Preview \(wallpaper.title)")
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(wallpaper.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text("\(wallpaper.resolution) · \(wallpaper.sizeLabel)").font(.system(size: 11)).foregroundStyle(muted)
                }
                Spacer(minLength: 4)
                Menu { cardMenu(wallpaper) } label: {
                    Image(systemName: "ellipsis").frame(width: 25, height: 25)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Wallpaper actions")
            }.padding(.horizontal, 3)
        }.contextMenu { cardMenu(wallpaper) }
        .overlay(alignment: .bottomTrailing) {
            if model.document.activeID == wallpaper.id {
                Button { Task { await model.stopWallpaper() } } label: {
                    Label("Stop", systemImage: "stop.fill").font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(ink, in: Capsule()).overlay(Capsule().stroke(.white.opacity(0.2)))
                }.buttonStyle(.plain).disabled(model.isApplying || model.isStopping).padding(.bottom, 54).padding(.trailing, 12)
                    .help("Stop wallpaper and keep it in your library")
            }
        }
    }

    @ViewBuilder private func cardMenu(_ wallpaper: Wallpaper) -> some View {
        Button("Preview") { model.select(wallpaper); model.page = .home }
        Button("Apply wallpaper") { Task { await model.apply(wallpaper) } }.disabled(model.isDesktopBusy)
        if model.document.activeID == wallpaper.id {
            Button("Stop using this wallpaper") { Task { await model.stopWallpaper() } }
                .disabled(model.isApplying || model.isStopping)
        }
        Divider()
        Button("Remove from library…", role: .destructive) { model.pendingDeletion = wallpaper }.disabled(model.isBusy)
    }

    private var importPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 10) {
                    eyebrow("MADE PERSONAL")
                    Text("Bring your own view.").font(.system(size: 35, weight: .semibold)).tracking(-1)
                    Text("A favorite moment. A cinematic loop. Something entirely you.")
                        .font(.system(size: 14)).foregroundStyle(muted)
                }.padding(.top, 24)
                VStack(spacing: 18) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.04)).frame(width: 74, height: 74)
                        Image(systemName: "arrow.down.to.line.compact").font(.system(size: 28, weight: .light)).foregroundStyle(accent)
                    }
                    Text(model.isImporting ? "Making space for your video…" : "Drop your videos here")
                        .font(.system(size: 22, weight: .medium)).tracking(-0.5)
                    Text(model.importProgress ?? "Or choose a file from your Mac to get started.")
                        .font(.system(size: 13)).foregroundStyle(muted).lineLimit(2)
                    if model.isImporting {
                        ProgressView().controlSize(.small).padding(.vertical, 10)
                    } else {
                        Button { model.chooseVideos() } label: { Label("Select videos", systemImage: "plus") }
                            .buttonStyle(PrimaryButton()).disabled(model.isBusy).padding(.top, 4)
                    }
                    Text("MP4  ·  MOV  ·  MKV  ·  AVI  ·  WEBM  + more")
                        .font(.system(size: 10, weight: .medium)).tracking(1).foregroundStyle(.white.opacity(0.3)).padding(.top, 8)
                }.frame(maxWidth: .infinity).frame(minHeight: 330)
                    .background(.white.opacity(0.018), in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [7, 7])))
                HStack(alignment: .top, spacing: 15) {
                    Image(systemName: "internaldrive").font(.system(size: 20, weight: .light)).foregroundStyle(accent.opacity(0.7))
                    VStack(alignment: .leading, spacing: 7) {
                        Text("A personal collection. Always local.").font(.system(size: 13, weight: .medium))
                        Text("SpaceWall saves its own copy, so your originals stay untouched. Your imported videos appear on Home and in your Library.")
                            .font(.system(size: 12)).foregroundStyle(muted).lineSpacing(5)
                    }
                }.padding(.top, 2)
            }.padding(.horizontal, 54).padding(.bottom, 35)
        }.scrollIndicators(.hidden)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle().fill(model.active == nil ? .white.opacity(0.25) : (model.document.manuallyPaused || model.systemSuspended || model.autoPausedByWindow ? .orange.opacity(0.7) : .green.opacity(0.8)))
                .frame(width: 5, height: 5)
            Text(model.importProgress ?? (model.lockScreen.isBusy ? "\(model.wallpaperStatus) · \(model.lockScreen.status)" : model.wallpaperStatus)).lineLimit(1)
            Spacer()
            if model.active != nil {
                stopButton
                Text("·").padding(.horizontal, 6)
            }
            Image(systemName: "speaker.slash").font(.system(size: 10))
            Text("Local. Quiet. Yours.")
        }.font(.system(size: 10)).foregroundStyle(.white.opacity(0.38))
            .padding(.horizontal, 44).padding(.vertical, 15)
            .background(.black.opacity(0.12))
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.055)).frame(height: 1) }
    }

    private var stopButton: some View {
        Button { Task { await model.stopWallpaper() } } label: {
            Label(model.isStopping ? "Restoring…" : "Stop wallpaper", systemImage: "stop.fill")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.95))
                .padding(.horizontal, 15).padding(.vertical, 10)
                .background(.white.opacity(0.1), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.2)))
        }.buttonStyle(.plain).disabled(model.isApplying || model.isStopping)
            .help("Return to your macOS wallpaper. This video stays in your library.")
    }

    @ViewBuilder private var lockScreenHeroBadge: some View {
        if model.lockScreen.isBusy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(.white)
                Text(model.lockScreen.status).lineLimit(1)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18)))
        } else if model.lockScreen.lastError != nil {
            Button { model.showingSettings = true } label: {
                Label("Lock screen needs attention", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange.opacity(0.95))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.orange.opacity(0.35)))
            }.buttonStyle(.plain)
        } else if model.lockScreen.hasInstallation {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 10))
                Text("Lock screen live")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.82))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.white.opacity(0.08), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16)))
        }
    }

    private var settings: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 27) {
            HStack {
                Text("Make yourself at home").font(.system(size: 24, weight: .semibold)).tracking(-0.6)
                Spacer()
                Button { model.showingSettings = false } label: { Image(systemName: "xmark").padding(8) }.buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 14) {
                Text("Wallpaper placement").font(.system(size: 14, weight: .semibold))
                Picker("Placement", selection: Binding(get: { model.document.fit }, set: model.setFit)) {
                    ForEach(WallpaperFit.allCases) { fit in Text(fit.title).tag(fit) }
                }.pickerStyle(.segmented).labelsHidden()
                Text("Fill covers the display with a centered crop. Fit shows the full video with black bars when needed.")
                    .font(.system(size: 12)).foregroundStyle(muted).lineSpacing(4)
            }
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Label("Battery & performance", systemImage: "battery.100percent.bolt").font(.system(size: 14, weight: .semibold))
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Pause when a window is full screen", isOn: Binding(
                        get: { model.pauseOnFullScreen },
                        set: model.setPauseOnFullScreen))
                        .font(.system(size: 13, weight: .medium))
                    Text("Pauses the live desktop wallpaper whenever an app is in full-screen or maximized view, and resumes when you exit.")
                        .font(.system(size: 12)).foregroundStyle(muted).lineSpacing(4)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Pause when any window is on screen", isOn: Binding(
                        get: { model.pauseOnVisibleWindow },
                        set: model.setPauseOnVisibleWindow))
                        .font(.system(size: 13, weight: .medium))
                    Text("Pauses the live desktop wallpaper whenever any app window or tab is open on your screen, and resumes when you return to the desktop.")
                        .font(.system(size: 12)).foregroundStyle(muted).lineSpacing(4)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                Label("One view, every display", systemImage: "display.2").font(.system(size: 13, weight: .medium))
                Text("The same wallpaper plays on every connected display. Playback pauses when your Mac sleeps or locks.")
                    .font(.system(size: 12)).foregroundStyle(muted).lineSpacing(4)
            }
            Button("Show local library folder") { NSWorkspace.shared.open(model.repository.root) }.buttonStyle(.link)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Live lock screen — Experimental", isOn: Binding(
                    get: { model.lockScreenEnabled },
                    set: model.requestLockScreenEnabled))
                    .font(.system(size: 13, weight: .semibold))
                    .disabled(!model.lockScreen.supported || model.isStopping || model.isApplying || model.lockScreen.isBusy)
                Text("Uses your desktop video. MP4/MOV first. Stop and Quit restore the previous video; Pause affects only the desktop. macOS controls lock-screen framing.")
                    .font(.system(size: 12)).foregroundStyle(muted).lineSpacing(4)
                HStack(spacing: 10) {
                    if model.lockScreen.isBusy { ProgressView().controlSize(.small) }
                    Text(model.lockScreen.supported ? model.lockScreen.status : "Requires macOS 26 or later")
                        .font(.system(size: 11)).foregroundStyle(accent.opacity(0.8))
                }
                if let error = model.lockScreen.lastError {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange.opacity(0.9)).lineSpacing(4).textSelection(.enabled)
                }
                HStack(spacing: 16) {
                    Button("Wallpaper settings") { LockScreenRendererRefresher.openWallpaperSettings() }.buttonStyle(.link)
                    Button("Restore previous") { Task { await model.setLockScreenEnabled(false) } }
                        .buttonStyle(.link).disabled(model.isStopping)
                    if model.lockScreen.lastError != nil {
                        Button("Show recovery files") { NSWorkspace.shared.open(model.lockScreen.recoveryDirectory) }.buttonStyle(.link)
                    }
                }.font(.system(size: 11))
            }
            HStack { Text("SpaceWall 1.3.2").foregroundStyle(muted); Spacer() }.font(.system(size: 10))
        }.padding(32)
        }.frame(width: 500, height: 670).background(ink).preferredColorScheme(.dark)
    }

    private func eyebrow(_ title: String) -> some View {
        Text(title).font(.system(size: 9, weight: .semibold)).tracking(2.5).foregroundStyle(accent.opacity(0.55))
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !model.isBusy else { return false }
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        model.page = .importVideo
        Task { @MainActor in
            var urls: [URL] = []
            for provider in matching {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let url = item as? URL { continuation.resume(returning: url) }
                        else if let data = item as? Data { continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil)) }
                        else { continuation.resume(returning: nil) }
                    }
                }
                if let url { urls.append(url) }
            }
            await model.importVideos(urls)
        }
        return true
    }
}

private struct AmbientBackground: View {
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RadialGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.34).opacity(0.55), .clear], center: .init(x: 0.75, y: 0.1), startRadius: 0, endRadius: geometry.size.width * 0.65)
                RadialGradient(colors: [Color(red: 0.22, green: 0.17, blue: 0.23).opacity(0.3), .clear], center: .init(x: 0.15, y: 0.85), startRadius: 0, endRadius: geometry.size.width * 0.5)
            }
        }.allowsHitTesting(false)
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var image: NSImage?
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.3)
                if let image { Image(nsImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped() }
                else { Image(systemName: "film").font(.system(size: 24, weight: .light)).foregroundStyle(.white.opacity(0.2)).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }.task(id: url) { image = NSImage(contentsOf: url) }.accessibilityHidden(true)
    }
}

private struct CircleAction: View {
    let symbol: String
    let label: String
    var selected = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44)
                .foregroundStyle(selected ? ink : .white.opacity(0.85))
                .background { if selected { Circle().fill(.white.opacity(0.95)) } else { Circle().fill(.ultraThinMaterial) } }
                .overlay(Circle().stroke(.white.opacity(0.13)))
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

private struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
            .padding(.horizontal, 22).padding(.vertical, 13)
            .background(.white.opacity(configuration.isPressed ? 0.75 : 0.94), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

private struct GlassButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.white.opacity(0.85))
            .background(.ultraThinMaterial, in: Circle()).overlay(Circle().stroke(.white.opacity(0.15)))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
