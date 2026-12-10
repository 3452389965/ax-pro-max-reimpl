import Foundation
import AXCore

public enum AXMenuItemKind: Equatable {
    case toggle
    case slider(min: Double, max: Double)
    case segment(options: [String])
    case button
}

public struct AXMenuItem: Equatable {
    public let id: String
    public let title: String
    public let kind: AXMenuItemKind
    public let defaultValue: Double

    public init(id: String, title: String, kind: AXMenuItemKind, defaultValue: Double = 0) {
        self.id = id
        self.title = title
        self.kind = kind
        self.defaultValue = defaultValue
    }

    /// One UserDefaults key per row. Earlier drafts shared a single
    /// `menuSettings` key, which made every slider overwrite the others.
    public var storageKey: String { "ax.menu.item." + id }
}

public struct AXMenuSection: Equatable {
    public let title: String
    public let items: [AXMenuItem]
}

public struct AXMenuPage: Equatable {
    public let tab: AXMenuTabDescriptor
    public let sections: [AXMenuSection]
}

/// Seven-page menu model with per-row persistence. Tab titles mirror the
/// original string table; individual rows are this reimplementation's layout.
public final class AXMenuModel {
    public private(set) var pages: [AXMenuPage]
    private let store: AXStore

    public init(store: AXStore = AXStore()) {
        self.store = store
        self.pages = AXMenuModel.makeDefaultPages()
    }

    public func value(for item: AXMenuItem) -> Double {
        guard store.hasValue(forKey: item.storageKey) else {
            return item.defaultValue
        }
        return store.doubleValue(forKey: item.storageKey)
    }

    public func setValue(_ value: Double, for item: AXMenuItem) {
        store.setDouble(value, forKey: item.storageKey)
    }

    public func boolValue(for item: AXMenuItem) -> Bool {
        value(for: item) != 0
    }

    public func setBool(_ on: Bool, for item: AXMenuItem) {
        setValue(on ? 1 : 0, for: item)
    }

    public static func makeDefaultPages() -> [AXMenuPage] {
        let tabs = AXMenuTabDescriptor.defaults
        return [
            AXMenuPage(tab: tabs[0], sections: [
                AXMenuSection(title: "总开关", items: [
                    AXMenuItem(id: "master", title: "启用菜单", kind: .toggle, defaultValue: 1),
                    AXMenuItem(id: "capture", title: "录屏遮挡", kind: .toggle, defaultValue: 1)
                ]),
                AXMenuSection(title: "显示", items: [
                    AXMenuItem(id: "scale", title: "界面缩放", kind: .slider(min: 0.8, max: 1.4), defaultValue: 1.0)
                ]),
                AXMenuSection(title: "悬浮球", items: [
                    AXMenuItem(id: "ball.size", title: "球体直径", kind: .slider(min: 40, max: 80), defaultValue: 54),
                    AXMenuItem(id: "ball.alpha", title: "不透明度", kind: .slider(min: 0.3, max: 1.0), defaultValue: 0.96),
                    AXMenuItem(id: "ball.hint", title: "跨 App 需注入宿主 · 见注入说明", kind: .button)
                ])
            ]),
            AXMenuPage(tab: tabs[1], sections: [
                AXMenuSection(title: "技能", items: [
                    AXMenuItem(id: "skill.enabled", title: "技能提示", kind: .toggle, defaultValue: 1),
                    AXMenuItem(id: "skill.range", title: "提示范围", kind: .slider(min: 0, max: 100), defaultValue: 30)
                ])
            ]),
            AXMenuPage(tab: tabs[2], sections: [
                AXMenuSection(title: "相机", items: [
                    AXMenuItem(id: "camera.fov", title: "视野", kind: .slider(min: 60, max: 120), defaultValue: 90),
                    AXMenuItem(id: "camera.smooth", title: "平滑", kind: .slider(min: 0, max: 1), defaultValue: 0.5)
                ])
            ]),
            AXMenuPage(tab: tabs[3], sections: [
                AXMenuSection(title: "辅助", items: [
                    AXMenuItem(id: "assist.touch", title: "触摸透传", kind: .toggle, defaultValue: 1),
                    AXMenuItem(id: "assist.mode", title: "模式", kind: .segment(options: ["跟随", "固定"]), defaultValue: 0)
                ])
            ]),
            AXMenuPage(tab: tabs[4], sections: [
                AXMenuSection(title: "装备", items: [
                    AXMenuItem(id: "gear.preset", title: "预设", kind: .segment(options: ["A", "B", "C"]), defaultValue: 0),
                    AXMenuItem(id: "gear.apply", title: "应用预设", kind: .button)
                ])
            ]),
            AXMenuPage(tab: tabs[5], sections: [
                AXMenuSection(title: "主题", items: [
                    AXMenuItem(id: "theme.track", title: "主题轨道", kind: .slider(min: 0, max: 3), defaultValue: 0),
                    AXMenuItem(id: "theme.dark", title: "深色", kind: .toggle, defaultValue: 1)
                ])
            ]),
            AXMenuPage(tab: tabs[6], sections: [
                AXMenuSection(title: "信息", items: [
                    AXMenuItem(id: "info.version", title: "版本 1.6.0", kind: .button),
                    AXMenuItem(id: "info.release", title: "更新日志", kind: .button)
                ])
            ])
        ]
    }
}
