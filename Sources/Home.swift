import AppKit
import SwiftUI
import ServiceManagement

final class HomeState: ObservableObject {
    @Published var trusted = AXIsProcessTrusted()
    @Published var enabled = true
    @Published var login = SMAppService.mainApp.status == .enabled
    var openAccess = {}, setEnabled: (Bool) -> Void = { _ in }, toggleLogin = {}, play = {}, edit = {}, quit = {}
}

/// 点应用图标时看到的窗口
struct Home: View {
    @ObservedObject var s: HomeState
    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
            if s.trusted {
                Text(s.enabled ? T("把指针停在 Dock 图标上", "Hover any Dock icon") : T("已暂停", "Paused")).font(.system(size: 17, weight: .semibold))
                Text(T("停在图标上 1 秒看表演，按 ⌥ 随时看", "Rest on an icon for a show, or press ⌥")).font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, -12)
                VStack(spacing: 12) {
                    row(T("启用", "Enabled"), Binding(get: { s.enabled }, set: { s.setEnabled($0) }))
                    row(T("登录时打开", "Open at login"), Binding(get: { s.login }, set: { _ in s.toggleLogin() }))
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.5)))
                HStack { Button(T("播放一次", "Play once"), action: s.play); Button(T("编辑介绍词…", "Edit lines…"), action: s.edit); Button(T("退出", "Quit"), action: s.quit) }
                Text(T("关掉窗口后它仍在运行，再次打开「亮相」回到这里", "It keeps running after you close this window. Open Liangxiang again to return.")).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else {
                VStack(spacing: 6) {
                    Text(T("还需要辅助功能权限", "Accessibility access needed")).font(.system(size: 17, weight: .semibold))
                    Text(T("在列表里打开「亮相」，用来识别指针停在哪个图标上。", "Turn on Liangxiang in the list so it can tell which icon you are hovering.")).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Button(T("打开系统设置", "Open System Settings"), action: s.openAccess).buttonStyle(.borderedProminent).controlSize(.large)
                HStack { Button(T("播放一次", "Play once"), action: s.play); Button(T("退出", "Quit"), action: s.quit) }
            }
        }
        .padding(26).frame(width: 320)
    }
    func row(_ t: String, _ b: Binding<Bool>) -> some View {
        HStack { Text(t); Spacer(); Toggle("", isOn: b).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }
}
